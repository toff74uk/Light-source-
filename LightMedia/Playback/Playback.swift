import UIKit
import AVFoundation
import QuartzCore
import MobileVLCKit
import MediaPlayer

/// One app-owned video player. Its picture lives in `surface`, which is moved between
/// the preview window and the full-screen player so playback carries on without reloading.
final class PlaybackSession: NSObject, VLCMediaPlayerDelegate {
    static let shared = PlaybackSession()
    static let changed = Notification.Name("LightMediaPlaybackChanged")

    let surface = UIView()
    private(set) var player: VLCMediaPlayer?
    private(set) var item: MediaItem?
    private(set) var failure: String?
    private(set) var ended = false
    var wantsPlay: Bool { playIntent && !backgroundPaused && failure == nil && !ended }
    private(set) var started = false
    var previewStopped = false

    private var canvas: UIView?
    private(set) var apple: ApplePlayback?
    private(set) var mode: PlaybackPlan.Mode = .automatic
    private(set) var recoveryNote: String?
    private var plan: PlaybackPlan?
    private var routes: [PlaybackPlan.Route] = []
    private var attempt = 0
    private var clock = PlaybackClock()
    private var ticker: Timer?
    private var ticks = 0
    private var missingPictureTicks = 0
    private var resumeAfterInterruption = false
    private var audioEvents: [NSObjectProtocol] = []
    private var playIntent = true
    private var playbackRate: Float = 1
    private var backgroundPaused = false
    private var preferenceApplied = false
    private var vlcStarted = false
    private var now: TimeInterval { CACurrentMediaTime() }

    private override init() {
        super.init()
        surface.backgroundColor = .black
        surface.isUserInteractionEnabled = false
        surface.clipsToBounds = true
        let centre = NotificationCenter.default
        centre.addObserver(self, selector: #selector(background), name: UIApplication.didEnterBackgroundNotification, object: nil)
        centre.addObserver(self, selector: #selector(foreground), name: UIApplication.willEnterForegroundNotification, object: nil)
        audioEvents = [
            centre.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                self?.interruption(note)
            },
            centre.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
                let reason = (note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber)?.uintValue
                if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { self?.pause() }
            }
        ]
        let commands = MPRemoteCommandCenter.shared()
        commands.playCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { if self?.item?.kind == .AUDIO { self?.play() } }
            return .success
        }
        commands.pauseCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { if self?.item?.kind == .AUDIO { self?.pause() } }
            return .success
        }
        commands.togglePlayPauseCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async {
                guard let self = self, self.item?.kind == .AUDIO else { return }
                if self.wantsPlay { self.pause() } else { self.play() }
            }
            return .success
        }
    }

    var active: Bool { plan != nil }
    var canRetry: Bool { plan != nil && item != nil }
    var modes: [PlaybackPlan.Mode] { plan?.modes ?? [] }
    var engineLabel: String { routes.indices.contains(attempt) ? routes[attempt].label : "" }

    func same(_ next: MediaItem?) -> Bool {
        guard let item = item, let next = next else { return false }
        return item.id == next.id && item.kind == next.kind
    }

    /// Places the picture inside `host`, behind that host's own controls.
    func attach(to host: UIView) {
        if surface.superview !== host {
            surface.removeFromSuperview()
            host.insertSubview(surface, at: 0)
        }
        surface.frame = host.bounds
        surface.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    }

    @discardableResult
    func obtain(_ next: MediaItem, provider: Provider?, restart: Bool) -> Bool {
        previewStopped = false
        let store = LocalStore.shared
        var address: URL?
        var alternate: URL?
        var loopDemo = false
        if let offline = DownloadManager.shared.localURL(next) {
            address = offline
        } else if !next.downloadID.isEmpty {
            stop()
            item = next
            failure = "This download is missing. Open Downloads and download it again."
            notify()
            return false
        } else if !next.sourceURL.isEmpty {
            address = URL(string: next.sourceURL)
        } else if let provider = provider {
            let format = store.liveFormat
            address = URL(string: provider.streamUrl(next, liveFormat: format))
            if next.kind == .LIVE {
                alternate = URL(string: provider.streamUrl(next, liveFormat: format == "ts" ? "m3u8" : "ts"))
            }
        } else {
            address = Bundle.main.url(forResource: "demo", withExtension: "mp4")
            loopDemo = next.kind == .LIVE
        }
        if active, same(next), plan?.primary == address, failure == nil, !ended {
            // Moving from preview to full-screen must not reopen a recovered stream.
            item = next // A downloaded copy can have different metadata from its NAS row.
            if restart { seek(to: 0) }
            return true
        }
        stop()
        item = next
        guard let url = address, url.scheme != nil else {
            failure = "The media address is invalid. Check the source and try again."
            notify()
            return false
        }
        plan = PlaybackPlan(primary: url, alternateLive: alternate, loopDemo: loopDemo)
        playIntent = true
        playbackRate = 1
        clock.start(at: restart || next.kind == .LIVE ? 0 : store.position(next), now: now)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: next.kind == .AUDIO ? .default : .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        selectEngine(.automatic)
        return failure == nil
    }

    /// A manual choice affects this playback only. Retry always restores automatic recovery.
    func retry() { selectEngine(.automatic) }

    func selectEngine(_ choice: PlaybackPlan.Mode) {
        guard let plan = plan, plan.modes.contains(choice) else { return }
        if ended { clock.start(at: 0, now: now) } else { sample(); save() }
        mode = choice
        routes = plan.routes(for: choice)
        attempt = 0
        recoveryNote = nil
        openAttempt()
    }

    private func openAttempt() {
        guard routes.indices.contains(attempt), let item = item else { return }
        closeEngine()
        failure = nil
        ended = false
        started = false
        preferenceApplied = false
        ticks = 0
        missingPictureTicks = 0
        let offset = item.kind == .LIVE ? 0 : clock.position
        clock.start(at: offset, now: now)
        let route = routes[attempt]
        switch route.engine {
        case .apple:
            let native = ApplePlayback(url: route.url, frame: surface.bounds)
            apple = native
            surface.addSubview(native.view)
            native.onReady = { [weak self, weak native] in
                guard let self = self, let native = native, self.apple === native else { return }
                if let target = self.clock.pending { native.seek(target) }
                if self.wantsPlay { native.play(self.rate) }
                self.notify()
            }
            native.onFailure = { [weak self, weak native] denied in
                guard let self = self, let native = native, self.apple === native else { return }
                self.recover(denied ? "The server denied access. Check your login." : "Apple could not play this stream.",
                             allowNext: !denied)
            }
            native.onEnd = { [weak self, weak native] in
                guard let self = self, let native = native, self.apple === native else { return }
                self.finishPlayback()
            }
            native.prepare()
        case .vlc:
            guard let media = unwrap(VLCMedia(url: route.url)) else {
                recover("VLC could not open this source.")
                return
            }
            if !route.url.isFileURL {
                media.addOption(":http-user-agent=RGTV/2.3")
                media.addOption(":network-caching=1500")
                media.addOption(":http-reconnect")
            }
            if offset > 0 {
                let seconds = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), Double(offset) / 1000)
                media.addOption(":start-time=\(seconds)")
            }
            if plan?.loopDemo == true { media.addOption(":input-repeat=65535") }
            if Prefs.named("subtitles").int("contrast", 0) != 0 {
                media.addOption(":freetype-background-opacity=255")
                media.addOption(":freetype-background-color=0")
            }
            let view = UIView(frame: surface.bounds)
            view.backgroundColor = .black
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            surface.addSubview(view)
            canvas = view
            let created = VLCMediaPlayer()
            created.drawable = view
            created.delegate = self
            created.media = media
            player = created
            if wantsPlay { resumeEngine() }
        }

        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        updateNowPlaying()
        notify()
    }

    private func closeEngine() {
        ticker?.invalidate()
        ticker = nil
        apple?.close()
        apple = nil
        if let old = player {
            player = nil
            old.delegate = nil
            old.pause()
            // Releasing the last VLC reference can wait for its network worker.
            // Silence it immediately, then let that worker drain off the UI thread.
            let oldCanvas = canvas
            DispatchQueue.global(qos: .userInitiated).async {
                old.stop()
                old.drawable = nil
                DispatchQueue.main.async { oldCanvas?.removeFromSuperview() }
            }
        }
        vlcStarted = false
        canvas?.isHidden = true
        canvas = nil
    }

    // MARK: transport

    var positionMs: Int64 {
        if let target = clock.pending { return target }
        let time = rawPosition
        return time > 0 ? time : clock.position
    }
    var durationMs: Int64 {
        let length = rawDuration
        return length > 0 ? length : clock.duration
    }
    private var rawPosition: Int64 {
        let time: VLCTime? = player?.time
        return apple?.timeMs ?? max(0, Int64(time?.intValue ?? 0))
    }
    private var rawDuration: Int64 {
        let length: VLCTime? = player?.media?.length
        return apple?.durationMs ?? max(0, Int64(length?.intValue ?? 0))
    }
    var isPlaying: Bool { apple?.playing ?? player?.isPlaying ?? false }

    private func resumeEngine() {
        guard wantsPlay else { return }
        apple?.play(rate)
        if let player = player {
            player.play()
            vlcStarted = true
        }
    }

    func play() {
        guard active, failure == nil else { return }
        playIntent = true
        resumeAfterInterruption = false
        if ended { selectEngine(mode); return }
        clock.resetTimeout(now: now)
        resumeEngine()
        updateNowPlaying()
        notify()
    }

    func pause() {
        guard active else { return }
        playIntent = false
        resumeAfterInterruption = false
        apple?.pause()
        player?.pause()
        updateNowPlaying()
        notify()
    }

    func seek(to ms: Int64) {
        guard active, item?.kind != .LIVE, !ended, failure == nil else { return }
        sample()
        missingPictureTicks = 0
        clock.seek(to: ms, now: now)
        apple?.seek(clock.position)
        if let player = player {
            if vlcStarted {
                player.time = VLCTime(int: Int32(clamping: clock.position))
            } else {
                // A paused engine change defers VLC playback, including its start time.
                openAttempt()
            }
        }
        updateNowPlaying()
    }

    var rate: Float {
        get { playbackRate }
        set {
            playbackRate = newValue
            if wantsPlay { apple?.play(newValue) }
            if vlcStarted { player?.rate = newValue }
            updateNowPlaying()
        }
    }

    private func sample() {
        guard (vlcStarted || apple?.ready == true), !ended, failure == nil else { return }
        clock.update(time: rawPosition, length: rawDuration, now: now)
    }

    func save() {
        guard let item = item, started, item.kind != .LIVE else { return }
        sample()
        let length = durationMs
        LocalStore.shared.progress(item, position: ended && length > 0 ? length : clock.position, duration: length)
    }

    // MARK: recovery and lifecycle

    func stopPreview() { stop(); previewStopped = true }

    func stop() {
        save()
        closeEngine()
        item = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        plan = nil
        routes.removeAll()
        recoveryNote = nil
        clock = PlaybackClock()
        failure = nil
        ended = false
        started = false
        backgroundPaused = false
        resumeAfterInterruption = false
        notify()
    }

    private func notify() {
        UIApplication.shared.isIdleTimerDisabled = active && wantsPlay
        NotificationCenter.default.post(name: PlaybackSession.changed, object: self)
    }

    private func recover(_ reason: String, allowNext: Bool = true) {
        guard active, failure == nil, !ended else { return }
        sample()
        save()
        if allowNext, routes.indices.contains(attempt + 1) {
            let previous = engineLabel
            attempt += 1
            recoveryNote = "\(previous) → \(engineLabel)"
            openAttempt()
        } else {
            failure = reason + (allowNext ? "\nCheck the source or retry in Automatic." : "")
            closeEngine()
            updateNowPlaying()
            notify()
        }
    }

    private func finishPlayback() {
        guard active, failure == nil, !ended else { return }
        if item?.kind == .LIVE {
            recover("The live stream ended.")
            return
        }
        sample()
        ended = true
        started = true
        ticker?.invalidate()
        ticker = nil
        save()
        updateNowPlaying()
        notify()
    }

    private func tick() {
        guard active, failure == nil, !ended, !backgroundPaused else { return }
        ticks += 1
        sample()
        if !started && rawPosition > 0 && clock.pending == nil {
            started = true
            notify()
        }
        if let player = player, started && !preferenceApplied {
            preferenceApplied = true
            PlaybackOptions.applyPreference(player)
        }
        // A valid container can still have an undecodable video stream while
        // its audio clock advances. Only require a picture for films and episodes.
        if mode == .automatic, let native = apple, started, wantsPlay, native.playing, !native.hasPicture,
           item?.kind == .MOVIE || item?.kind == .EPISODE {
            missingPictureTicks += 1
            if missingPictureTicks >= 8 {
                recover("The video track did not produce a picture.")
                return
            }
        } else {
            missingPictureTicks = 0
        }
        if ticks % 5 == 0 { save(); updateNowPlaying() }
        if clock.stalled(started: started, playing: wantsPlay, now: now) {
            recover(started ? "Playback stopped progressing." : "The source did not start in time.")
        }
    }

    func mediaPlayerStateChanged(_ aNotification: Notification) {
        guard let sender = aNotification.object as? VLCMediaPlayer else { return }
        let state = sender.state
        DispatchQueue.main.async { [weak self, weak sender] in
            guard let self = self, let sender = sender, self.player === sender, !self.ended else { return }
            switch state {
            case .error: self.recover("VLC could not play this stream.")
            case .ended: self.finishPlayback()
            case .playing:
                if !self.wantsPlay { sender.pause() }
                else if abs(self.rate - sender.rate) > 0.01 { sender.rate = self.rate }
                self.notify()
            default: break
            }
        }
    }

    private func interruption(_ note: Notification) {
        guard active, let info = note.userInfo,
              let raw = (info[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue else { return }
        if raw == AVAudioSession.InterruptionType.began.rawValue && playIntent && failure == nil && !ended {
            save()
            pause()
            resumeAfterInterruption = true
        } else if raw == AVAudioSession.InterruptionType.ended.rawValue && resumeAfterInterruption {
            resumeAfterInterruption = false
            let value = (info[AVAudioSessionInterruptionOptionKey] as? NSNumber)?.uintValue ?? 0
            if AVAudioSession.InterruptionOptions(rawValue: value).contains(.shouldResume) {
                try? AVAudioSession.sharedInstance().setActive(true)
                play()
            }
        }
    }

    @objc private func background() {
        save()
        Prefs.flushAll()
        if item?.kind == .AUDIO { updateNowPlaying(); return }
        guard active else { return }
        backgroundPaused = true
        apple?.pause()
        player?.pause()
        notify()
    }

    @objc private func foreground() {
        guard backgroundPaused else { return }
        backgroundPaused = false
        clock.resetTimeout(now: now)
        resumeEngine()
        notify()
    }

    private func updateNowPlaying() {
        guard let item = item, item.kind == .AUDIO else { return }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: item.name,
            MPMediaItemPropertyArtist: item.plot,
            MPMediaItemPropertyPlaybackDuration: Double(durationMs) / 1000,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(positionMs) / 1000,
            MPNowPlayingInfoPropertyPlaybackRate: wantsPlay ? Double(rate) : 0.0
        ]
    }
}

// MARK: - Audio, subtitle and speed choices

/// Source-supplied audio and subtitle tracks.
final class PlaybackOptions {
    private weak var host: UIViewController?
    private let returnFocus: () -> Void
    private var prefs: Prefs { return Prefs.named("subtitles") }
    private var session: PlaybackSession { return PlaybackSession.shared }

    init(host: UIViewController, returnFocus: @escaping () -> Void) {
        self.host = host
        self.returnFocus = returnFocus
    }

    struct Track {
        let index: Int32
        let label: String
    }

    static func tracks(names: [Any]?, indexes: [Any]?) -> [Track] {
        guard let names = names, let indexes = indexes else { return [] }
        var out: [Track] = []
        for (n, raw) in indexes.enumerated() where n < names.count {
            let index = (raw as? NSNumber)?.int32Value ?? -1
            if index < 0 { continue }
            let name = (names[n] as? String) ?? "Track \(n)"
            out.append(Track(index: index, label: name))
        }
        return out
    }

    private static func send(_ player: VLCMediaPlayer, _ selector: String, _ value: NSNumber) {
        let sel = NSSelectorFromString(selector)
        if player.responds(to: sel) { _ = player.perform(sel, with: value) }
    }

    static func applyAppearance(_ player: VLCMediaPlayer) {
        let prefs = Prefs.named("subtitles")
        let sizes = [20, 16, 12, 9]
        let size = max(0, min(3, prefs.int("size", 1)))
        send(player, "setTextRendererFontSize:", NSNumber(value: sizes[size]))
        send(player, "setTextRendererFontColor:", NSNumber(value: prefs.int("contrast", 0) == 2 ? 0xffff00 : 0xffffff))
    }

    /// Runs once per video, when its tracks are known.
    static func applyPreference(_ player: VLCMediaPlayer) {
        let prefs = Prefs.named("subtitles")
        applyAppearance(player)
        let subtitles = tracks(names: player.videoSubTitlesNames, indexes: player.videoSubTitlesIndexes)
        switch prefs.string("mode", "auto") {
        case "off":
            player.currentVideoSubTitleIndex = -1
        case "language":
            let wanted = prefs.string("language", "").lowercased()
            if let match = subtitles.first(where: { !wanted.isEmpty && $0.label.lowercased() == wanted })
                ?? subtitles.first(where: { !wanted.isEmpty && $0.label.lowercased().contains(wanted) }) {
                player.currentVideoSubTitleIndex = match.index
            }
        default:
            let code = Locale.current.languageCode ?? "en"
            let name = (Locale(identifier: "en").localizedString(forLanguageCode: code) ?? "").lowercased()
            if !name.isEmpty, let match = subtitles.first(where: { $0.label.lowercased().contains(name) }) {
                player.currentVideoSubTitleIndex = match.index
            }
        }
        let audio = prefs.string("audio_language", "").lowercased()
        if !audio.isEmpty {
            let available = tracks(names: player.audioTrackNames, indexes: player.audioTrackIndexes)
            if let match = available.first(where: { $0.label.lowercased() == audio }) {
                player.currentAudioTrackIndex = match.index
            }
        }
    }

    func show() {
        guard let host = host, session.active else { return }
        var choices = ["Audio options", "Subtitles", "Playback speed", "Playback engine · " + session.mode.rawValue,
                       "Stream details · " + session.engineLabel]
        if session.player != nil && session.item?.kind != .AUDIO {
            choices += ["Audio sync", "Subtitle sync"]
        }
        Ui.choose(host, title: "Playback settings", items: choices,
                  cancel: "Close", onClose: { [weak self] in self?.settle() }, action: { [weak self] n in
            switch n {
            case 0: self?.showAudio()
            case 1: self?.showSubtitles()
            case 2: self?.showSpeed()
            case 3: self?.showEngine()
            case 4: self?.showDetails()
            case 5: self?.showSync(subtitles: false)
            case 6: self?.showSync(subtitles: true)
            default: break
            }
        })
    }

    private func showEngine() {
        guard let host = host, let current = session.item else { return }
        let modes = session.modes
        let picker = PickerViewController()
        picker.heading = "Playback engine"
        picker.rows = modes.map(\.rawValue)
        picker.selected = modes.firstIndex(of: session.mode)
        picker.buttons = [("Back", { [weak self] in self?.show() })]
        picker.onClose = { [weak self] in self?.settle() }
        picker.onPick = { [weak self] n in
            guard let self = self, self.session.same(current), modes[n] != self.session.mode else { return }
            self.session.selectEngine(modes[n])
        }
        picker.note = modes.contains(.apple)
            ? "Automatic can switch players if playback fails. Choose VLC for sync controls and subtitle styling. Changes apply to this item."
            : "This source uses VLC. Changes apply to this item."
        host.present(picker, animated: true)
    }

    private func showDetails() {
        guard let host = host else { return }
        var lines = ["\(session.mode.rawValue) · \(session.engineLabel)"]
        if let size = session.apple?.size ?? session.player?.videoSize,
           size.width > 0, size.height > 0, size.width < 1_000_000, size.height < 1_000_000 {
            lines.append("\(Int(size.width)) × \(Int(size.height))")
        }
        if let native = session.apple {
            lines.append("\(native.names(subtitles: false).count) audio choices · \(native.names(subtitles: true).count) subtitles")
        } else if let vlc = session.player {
            let audio = Self.tracks(names: vlc.audioTrackNames, indexes: vlc.audioTrackIndexes)
            let captions = Self.tracks(names: vlc.videoSubTitlesNames, indexes: vlc.videoSubTitlesIndexes)
            lines.append("\(audio.count) audio choices · \(captions.count) subtitles")
            lines.append("Audio \(vlc.currentAudioPlaybackDelay / 1000) ms · Subtitles \(vlc.currentVideoSubTitleDelay / 1000) ms")
        }
        if let recovery = session.recoveryNote { lines.append("Recovery · " + recovery) }
        Ui.message(host, title: "Stream details", message: lines.joined(separator: "\n"),
                   ok: "Back") { [weak self] in self?.show() }
    }

    private func showSync(subtitles: Bool) {
        guard let host = host, let vlc = session.player else { return }
        let current = (subtitles ? vlc.currentVideoSubTitleDelay : vlc.currentAudioPlaybackDelay) / 1_000
        let steps = [-500, -100, -50, 0, 50, 100, 500]
        let titles = steps.map { $0 == 0 ? "Reset to 0 ms" : "\($0 > 0 ? "+" : "")\($0) ms" }
        let name = subtitles ? "Subtitle sync" : "Audio sync"
        let picker = PickerViewController()
        picker.heading = "\(name) · \(current) ms"
        picker.rows = titles
        picker.buttons = [("Done", nil)]
        picker.onClose = { [weak self] in self?.settle() }
        picker.onPick = { [weak self, weak vlc] n in
            guard let self = self, let vlc = vlc, self.session.player === vlc else { return }
            let ms = steps[n] == 0 ? 0 : max(-10_000, min(10_000, current + steps[n]))
            if subtitles { vlc.currentVideoSubTitleDelay = ms * 1_000 }
            else { vlc.currentAudioPlaybackDelay = ms * 1_000 }
            self.showSync(subtitles: subtitles)
        }
        picker.note = "Negative moves it earlier, positive moves it later. Adjustments apply to this VLC session."
        host.present(picker, animated: true)
    }

    private func showAppleTracks(_ native: ApplePlayback, subtitles: Bool) {
        guard let host = host else { return }
        let title = subtitles ? "Subtitles" : "Audio options"
        let names = native.names(subtitles: subtitles)
        guard !names.isEmpty else {
            Ui.message(host, title: title,
                       message: "Apple has no alternate tracks to show. Try VLC in Playback engine for other formats.",
                       ok: "Back") { [weak self] in self?.show() }
            return
        }
        let prefix = subtitles ? ["Off", "Automatic · device language"] : ["Automatic · device language"]
        let automatic = subtitles ? prefs.string("mode", "auto") == "auto" : prefs.string("audio_language", "").isEmpty
        let selected = automatic ? prefix.count - 1 : native.selected(subtitles: subtitles).map { $0 + prefix.count } ?? 0
        Ui.choose(host, title: title, items: prefix + names, selected: selected,
                  cancel: "Back", cancelAction: { [weak self] in self?.show() },
                  onClose: { [weak self] in self?.settle() }) { [weak self, weak native] n in
            guard let self = self, let native = native, self.session.apple === native else { return }
            let index = n >= prefix.count ? n - prefix.count : (subtitles && n == 0 ? -1 : -2)
            native.select(subtitles: subtitles, index: index)
        }
    }

    /// Hand control back to the player once the last dialog has gone.
    private func settle() {
        DispatchQueue.main.async { [weak self] in
            guard let self = self, let host = self.host, host.presentedViewController == nil else { return }
            self.returnFocus()
        }
    }

    private func showSpeed() {
        guard let host = host, session.active else { return }
        let speeds: [Float] = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 2]
        var selected = 3
        for (n, s) in speeds.enumerated() where abs(session.rate - s) < 0.01 { selected = n }
        Ui.choose(host, title: "Playback speed",
                  items: ["0.25×", "0.5×", "0.75×", "Normal", "1.25×", "1.5×", "2×"],
                  selected: selected, cancel: "Back", cancelAction: { [weak self] in self?.show() },
                  onClose: { [weak self] in self?.settle() }, action: { [weak self] n in
            self?.session.rate = speeds[n]
        })
    }

    private func showAudio() {
        if let native = session.apple { showAppleTracks(native, subtitles: false); return }
        guard let host = host, let player = session.player else { return }
        let available = PlaybackOptions.tracks(names: player.audioTrackNames, indexes: player.audioTrackIndexes)
        if available.isEmpty {
            Ui.message(host, title: "Audio options",
                       message: "No supported audio tracks are available yet. Start playback, then check again.",
                       ok: "Back") { [weak self] in self?.show() }
            return
        }
        let current = player.currentAudioTrackIndex
        let chosen = available.firstIndex(where: { $0.index == current }) ?? -1
        Ui.choose(host, title: available.count == 1 ? "Audio options · one soundtrack" : "Audio options",
                  items: available.map { $0.label }, selected: chosen, cancel: "Back",
                  cancelAction: { [weak self] in self?.show() },
                  onClose: { [weak self] in self?.settle() }, action: { [weak self, weak player] n in
            guard let self = self, let player = player, self.session.player === player else { return }
            self.prefs.putString("audio_language", available[n].label)
            player.currentAudioTrackIndex = available[n].index
        })
    }

    func showSubtitles() {
        if let native = session.apple { showAppleTracks(native, subtitles: true); return }
        guard let host = host, let player = session.player else { return }
        let available = PlaybackOptions.tracks(names: player.videoSubTitlesNames, indexes: player.videoSubTitlesIndexes)
        let current = player.currentVideoSubTitleIndex
        var selected = prefs.string("mode", "auto") == "off" || current < 0 ? 0 : 1
        if prefs.string("mode", "auto") == "auto" && selected == 0 { selected = 1 }
        if prefs.string("mode", "auto") == "language", let at = available.firstIndex(where: { $0.index == current }) {
            selected = at + 2
        }
        let picker = PickerViewController()
        picker.heading = available.isEmpty ? "Subtitles · no tracks available" : "Subtitles"
        picker.rows = ["Off", "Automatic · device language"] + available.map { $0.label }
        picker.selected = selected
        picker.onPick = { [weak self, weak player] n in
            guard let self = self, let player = player, self.session.player === player else { return }
            self.choose(n, available)
        }
        let openAppearance: () -> Void = { [weak self] in self?.appearance() }
        picker.buttons = [("Text appearance", openAppearance), ("Done", nil)]
        picker.onClose = { [weak self] in self?.settle() }
        host.present(picker, animated: true)
    }

    private func choose(_ choice: Int, _ available: [Track]) {
        guard let player = session.player else { return }
        if choice < 2 {
            prefs.putString("mode", choice == 0 ? "off" : "auto")
            if choice == 0 { player.currentVideoSubTitleIndex = -1 } else { PlaybackOptions.applyPreference(player) }
            return
        }
        let track = available[choice - 2]
        prefs.putString("mode", "language")
        prefs.putString("language", track.label)
        player.currentVideoSubTitleIndex = track.index
    }

    private func appearance() {
        guard let host = host else { return }
        Ui.choose(host, title: "Subtitle appearance",
                  items: ["Text size", "Text contrast", "Reset appearance"], cancel: "Back",
                  cancelAction: { [weak self] in self?.showSubtitles() },
                  onClose: { [weak self] in self?.settle() }, action: { [weak self] n in
            guard let self = self else { return }
            if n == 0 { self.size() } else if n == 1 { self.contrast() } else {
                self.prefs.remove("size"); self.prefs.remove("contrast"); self.applyAppearance()
            }
        })
    }

    private func size() {
        guard let host = host else { return }
        Ui.choose(host, title: "Subtitle text size", items: ["Small", "Standard", "Large", "Extra large"],
                  selected: prefs.int("size", 1), cancel: "Back",
                  cancelAction: { [weak self] in self?.appearance() },
                  onClose: { [weak self] in self?.settle() }, action: { [weak self] n in
            self?.prefs.putInt("size", n); self?.applyAppearance()
        })
    }

    private func contrast() {
        guard let host = host else { return }
        Ui.choose(host, title: "Subtitle text contrast",
                  items: ["White with outline", "White on black", "Yellow on black"],
                  selected: prefs.int("contrast", 0), cancel: "Back",
                  cancelAction: { [weak self] in self?.appearance() },
                  onClose: { [weak self] in self?.settle() }, action: { [weak self] n in
            self?.prefs.putInt("contrast", n); self?.applyAppearance()
            Ui.toast("The background change applies from the next video.")
        })
    }

    private func applyAppearance() {
        if let player = session.player { PlaybackOptions.applyAppearance(player) }
    }
}

// MARK: - Preview window

/// The small picture in the browser header. Owned by the main screen, never by a guide row.
final class LivePreviewView: UIView {
    private let host = UIView()
    private let label = UILabel()
    private let stopButton = LMButton("■ Stop", size: 10)
    private var remembered: MediaItem?
    private var session: PlaybackSession { return PlaybackSession.shared }
    var onChanged: (() -> Void)?
    var onOpen: (() -> Void)?
    var onStopped: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Ui.bg
        clipsToBounds = true
        host.backgroundColor = Ui.bg
        addSubview(host)
        label.text = "Choose a channel"
        label.font = Ui.font(10)
        label.textColor = .white
        label.shadowColor = .black
        label.shadowOffset = CGSize(width: 0, height: 1)
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        stopButton.plain = true
        stopButton.whiteText = true
        stopButton.titleLabel?.shadowColor = .black
        stopButton.titleLabel?.shadowOffset = CGSize(width: 0, height: 1)
        stopButton.contentVerticalAlignment = .bottom
        stopButton.contentEdgeInsets = UIEdgeInsets(top: 0, left: 0, bottom: 5, right: 0)
        stopButton.accessibilityLabel = "Stop preview playback"
        stopButton.isEnabled = false
        stopButton.action = { [weak self] in self?.stopPlayback() }
        addSubview(stopButton)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        NotificationCenter.default.addObserver(self, selector: #selector(sessionChanged),
                                               name: PlaybackSession.changed, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { NotificationCenter.default.removeObserver(self) }

    static func phoneWidth(screenWidth: CGFloat, screenHeight: CGFloat) -> CGFloat {
        let width = max(184, min(240, (screenWidth * 0.30).rounded()))
        // Keep space for the guide on short landscape displays.
        return min(width, max(160, ((screenHeight * 0.48 - 56) * 16 / 9).rounded(.down)))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        host.frame = bounds
        if session.surface.superview === host { session.surface.frame = host.bounds }
        label.frame = CGRect(x: 6, y: bounds.height - 22, width: max(0, bounds.width - 6 - 60), height: 17)
        stopButton.frame = CGRect(x: bounds.width - 56, y: bounds.height - 48, width: 56, height: 48)
    }

    @objc private func tapped() { if session.active { onOpen?() } }

    @objc private func sessionChanged() {
        if let message = session.failure, session.surface.superview === host {
            label.text = message.components(separatedBy: "\n").first
        }
        onChanged?()
    }

    func item() -> MediaItem? {
        if let current = session.item { return current }
        return session.previewStopped ? nil : remembered
    }

    var active: Bool { return session.active && session.failure == nil }
    var canStop: Bool { return session.active }
    func same(_ other: MediaItem) -> Bool { return session.same(other) }

    func select(_ next: MediaItem, _ provider: Provider?) {
        if session.failure != nil && session.same(next) { session.stop() }
        remembered = next
        session.obtain(next, provider: provider, restart: false)
        resume(provider)
    }

    func resume(_ provider: Provider?) {
        if session.previewStopped && !session.active { remembered = nil }
        if !session.active, let item = remembered { session.obtain(item, provider: provider, restart: false) }
        if session.active { session.attach(to: host) }
        let title = session.item?.name ?? ""
        accessibilityLabel = title.isEmpty ? "Preview stopped. Choose a channel." : title + ", open full screen"
        if session.failure == nil { label.text = title.isEmpty ? "Choose a channel" : title }
        stopButton.isEnabled = session.active
        onChanged?()
    }

    func remember(_ next: MediaItem) {
        if !session.active && !session.previewStopped { remembered = next }
    }

    /// Explicit user action: release playback, including audio, and forget the preview selection.
    func stopPlayback() {
        session.stopPreview()
        remembered = nil
        stopButton.isEnabled = false
        label.text = "Preview stopped"
        accessibilityLabel = "Preview stopped. Choose a channel to play."
        onChanged?()
        onStopped?()
    }
}
