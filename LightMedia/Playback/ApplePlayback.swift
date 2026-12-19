import UIKit
import AVFoundation

/// The layer follows the existing, movable preview/full-screen surface.
private final class PlayerSurface: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
}

final class ApplePlayback {
    let view: UIView
    private let player = AVPlayer()
    private let video: AVPlayerItem
    private var status: NSKeyValueObservation?
    private var events: [NSObjectProtocol] = []
    private var audio: AVMediaSelectionGroup?
    private var captions: AVMediaSelectionGroup?
    private(set) var ready = false
    var onReady: (() -> Void)?
    var onFailure: ((_ accessDenied: Bool) -> Void)?
    var onEnd: (() -> Void)?

    init(url: URL, frame: CGRect) {
        var options: [String: Any] = [:]
        if #available(iOS 16.0, *), !url.isFileURL {
            options[AVURLAssetHTTPUserAgentKey] = "RGTV/2.3"
        }
        video = AVPlayerItem(asset: AVURLAsset(url: url, options: options))
        view = PlayerSurface(frame: frame)
        (view.layer as? AVPlayerLayer)?.player = player
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.backgroundColor = .black
    }

    func prepare() {
        let centre = NotificationCenter.default
        events = [
            centre.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: video, queue: .main) { [weak self] _ in self?.onEnd?() },
            centre.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: video, queue: .main) { [weak self] _ in self?.failed() }
        ]
        status = video.observe(\.status, options: [.initial, .new]) { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self = self, self.status != nil else { return }
                if self.video.status == .failed { self.failed() }
                if self.video.status == .readyToPlay && !self.ready {
                    self.ready = true
                    self.loadTracks(.audible)
                    self.loadTracks(.legible)
                    self.onReady?()
                }
            }
        }
        player.replaceCurrentItem(with: video)
    }

    private func failed() {
        let http = video.errorLog()?.events.last?.errorStatusCode
        onFailure?(http == 401 || http == 403)
    }

    func close() {
        status?.invalidate()
        status = nil
        for event in events { NotificationCenter.default.removeObserver(event) }
        events.removeAll()
        onReady = nil
        onFailure = nil
        onEnd = nil
        player.pause()
        video.cancelPendingSeeks()
        player.replaceCurrentItem(with: nil)
        video.asset.cancelLoading()
        (view.layer as? AVPlayerLayer)?.player = nil
        view.removeFromSuperview()
    }

    var timeMs: Int64 { PlaybackClock.millis(player.currentTime().seconds) }
    var durationMs: Int64 { PlaybackClock.millis(video.duration.seconds) }
    var playing: Bool { player.timeControlStatus == .playing }
    var size: CGSize { video.presentationSize }
    var hasPicture: Bool { (view.layer as? AVPlayerLayer)?.isReadyForDisplay == true || player.isExternalPlaybackActive }
    func play(_ rate: Float) { if ready { player.rate = rate } }
    func pause() { player.pause() }
    func seek(_ ms: Int64) {
        guard ready else { return }
        let tolerance = CMTime(value: 250, timescale: 1_000)
        player.seek(to: CMTime(value: ms, timescale: 1_000), toleranceBefore: tolerance, toleranceAfter: tolerance)
    }

    private func loadTracks(_ kind: AVMediaCharacteristic) {
        video.asset.loadMediaSelectionGroup(for: kind) { [weak self] group, _ in
            DispatchQueue.main.async {
                guard let self = self, self.status != nil, let group = group else { return }
                let prefs = Prefs.named("subtitles")
                if kind == .audible {
                    self.audio = group
                } else {
                    self.captions = group
                    switch prefs.string("mode", "auto") {
                    case "off": self.video.select(nil, in: group); return
                    case "language": break
                    default: return // Respect iOS accessibility and preferred-language settings.
                    }
                }
                let name = prefs.string(kind == .audible ? "audio_language" : "language", "")
                if let match = group.options.first(where: { $0.displayName == name }) {
                    self.video.select(match, in: group)
                }
            }
        }
    }

    private func group(_ subtitles: Bool) -> AVMediaSelectionGroup? { subtitles ? captions : audio }

    func names(subtitles: Bool) -> [String] {
        group(subtitles)?.options.map(\.displayName) ?? []
    }

    func selected(subtitles: Bool) -> Int? {
        guard let group = group(subtitles),
              let chosen = video.currentMediaSelection.selectedMediaOption(in: group) else { return nil }
        return group.options.firstIndex(of: chosen)
    }

    func select(subtitles: Bool, index: Int) {
        guard let group = group(subtitles) else { return }
        let prefs = Prefs.named("subtitles")
        if index == -1 && subtitles {
            prefs.putString("mode", "off")
            video.select(nil, in: group)
        } else if index == -2 {
            if subtitles { prefs.putString("mode", "auto") } else { prefs.remove("audio_language") }
            video.selectMediaOptionAutomatically(in: group)
        } else if group.options.indices.contains(index) {
            let option = group.options[index]
            if subtitles { prefs.putString("mode", "language") }
            prefs.putString(subtitles ? "language" : "audio_language", option.displayName)
            video.select(option, in: group)
        }
    }
}
