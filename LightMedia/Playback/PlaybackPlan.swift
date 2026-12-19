import Foundation

/// An ordered, finite set of attempts. Only the provider can supply the second
/// live URL. A signed link, download or NAS address must never be rewritten.
struct PlaybackPlan {
    enum Mode: String {
        case automatic = "Automatic"
        case apple = "Apple"
        case vlc = "VLC"
    }
    enum Engine: String { case apple = "Apple", vlc = "VLC" }
    struct Route: Equatable {
        let engine: Engine
        let url: URL

        // Never show an arbitrary path, extension, query or network error in the UI.
        var format: String {
            let ext = url.pathExtension.lowercased()
            if ext == "m3u8" { return "HLS" }
            if ext == "ts" { return "MPEG-TS" }
            if PlaybackPlan.native.contains(ext) || PlaybackPlan.other.contains(ext) { return ext.uppercased() }
            return url.isFileURL ? "File" : "Stream"
        }
        var label: String { engine.rawValue + " · " + format }
    }

    // A container is a hint, never a guarantee about its codec or track layout.
    private static let native: Set<String> = ["m3u8", "mp4", "mov", "m4v", "mp3", "m4a", "aac", "wav", "aif", "aiff", "caf", "flac"]
    private static let other: Set<String> = ["mkv", "webm", "ts", "mts", "m2ts", "mpg", "mpeg", "mpd", "avi", "wmv", "flv", "vob", "wma", "opus", "ogg", "oga", "ape", "dts", "ac3", "mka", "dsf", "dff"]
    let primary: URL
    let alternate: URL?
    let loopDemo: Bool

    init(primary: URL, alternateLive: URL? = nil, loopDemo: Bool = false) {
        self.primary = primary
        self.loopDemo = loopDemo
        if let alternate = alternateLive, !loopDemo, Self.canUseApple(primary),
           ["http", "https"].contains(primary.scheme?.lowercased() ?? ""),
           alternate.scheme == primary.scheme, alternate.host == primary.host, alternate.port == primary.port,
           Set([primary.pathExtension.lowercased(), alternate.pathExtension.lowercased()]) == ["m3u8", "ts"] {
            self.alternate = alternate
        } else {
            self.alternate = nil
        }
    }

    private static func canUseApple(_ url: URL) -> Bool {
        url.isFileURL || ["http", "https"].contains(url.scheme?.lowercased() ?? "")
    }

    var modes: [Mode] {
        loopDemo || !Self.canUseApple(primary) ? [.automatic, .vlc] : [.automatic, .apple, .vlc]
    }

    func routes(for mode: Mode) -> [Route] {
        let vlc = Route(engine: .vlc, url: primary)
        guard !loopDemo, Self.canUseApple(primary) else { return [vlc] }
        if mode == .vlc { return [vlc] }
        if mode == .apple {
            // Apple plays the provider's HLS variant instead of a raw transport stream.
            let hls = alternate?.pathExtension.lowercased() == "m3u8" ? alternate : nil
            return [Route(engine: .apple, url: hls ?? primary)]
        }

        var routes = [Route]()
        for url in [primary, alternate].compactMap({ $0 }) {
            let ext = url.pathExtension.lowercased()
            let apple = Route(engine: .apple, url: url)
            if Self.native.contains(ext) { routes.append(apple) }
            routes.append(Route(engine: .vlc, url: url))
            // An unlabelled DLNA resource may still be Apple-compatible.
            if !Self.native.contains(ext) && !Self.other.contains(ext) { routes.append(apple) }
        }
        return routes
    }
}

/// Keep the last useful timestamp across a spinner, an engine change and a failed
/// seek. A player can briefly report zero after a disconnect or while opening.
struct PlaybackClock {
    private(set) var position: Int64 = 0
    private(set) var duration: Int64 = 0
    private(set) var pending: Int64?
    private(set) var lastChange: TimeInterval = 0

    static func millis(_ seconds: Double) -> Int64 {
        guard seconds.isFinite, seconds > 0, seconds < Double(Int64.max) / 1_000 - 1 else { return 0 }
        return Int64(seconds * 1_000)
    }

    mutating func start(at ms: Int64, now: TimeInterval) {
        position = max(0, ms)
        pending = position > 0 ? position : nil
        lastChange = now
    }

    mutating func seek(to ms: Int64, now: TimeInterval) {
        position = max(0, duration > 0 ? min(ms, duration - 1) : ms)
        pending = position
        lastChange = now
    }

    mutating func resetTimeout(now: TimeInterval) { lastChange = now }

    mutating func update(time: Int64, length: Int64, now: TimeInterval) {
        if length > 0 { duration = length }
        if let target = pending {
            if target > 0 && time <= 0 { return }
            // VLC may seek to the nearest keyframe. Allow it to settle before
            // accepting a different timestamp from a non-seekable source.
            if abs(max(0, time) - target) > 2_000 && now - lastChange < 8 { return }
            pending = nil
        }
        guard time > 0, time != position else { return }
        position = time
        lastChange = now
    }

    func stalled(started: Bool, playing: Bool, now: TimeInterval) -> Bool {
        playing && now - lastChange >= (started ? 20 : 15)
    }
}
