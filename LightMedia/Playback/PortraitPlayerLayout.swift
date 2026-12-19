import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Frames in the safe area for an upright phone. Keep the same picture area as
/// controls fade. The transport's children are local to its bottom panel.
struct PortraitPlayerLayout {
    let browse, settings, extra, title, route, art, song, artist, live: CGRect
    let transport, previous, play, next, elapsed, slider, duration: CGRect

    init(safe: CGRect, bottomInset: CGFloat, episode: Bool) {
        let left = safe.minX + 12
        let width = max(1, safe.width - 24)
        let gap: CGFloat = 6
        let button = min(100, (width - gap * 2) / 3)
        let gear = min(108, (width - gap * 2) / 3)
        let third = min(episode ? 132 : 95, width - button - gear - 2 * gap)
        let y = safe.minY + 8
        browse = CGRect(x: left, y: y, width: button, height: 46)
        settings = CGRect(x: safe.maxX - 12 - gear, y: y, width: gear, height: 46)
        extra = CGRect(x: settings.minX - gap - third, y: y, width: third, height: 46)
        title = CGRect(x: left + 4, y: browse.maxY + 12, width: width - 8, height: 24)
        route = CGRect(x: title.minX + 12, y: title.maxY + 2, width: title.width - 12, height: 20)

        // One full-width scrub row, then the three large, widely spaced targets.
        let barY = safe.maxY - 138
        transport = CGRect(x: safe.minX, y: barY, width: safe.width, height: 138 + bottomInset)
        let mid = safe.width / 2
        let spacing = min(105, mid - 48)
        play = CGRect(x: mid - 36, y: 58, width: 72, height: 64)
        previous = play.offsetBy(dx: -spacing, dy: 0)
        next = play.offsetBy(dx: spacing, dy: 0)
        elapsed = CGRect(x: 12, y: 8, width: 58, height: 48)
        duration = CGRect(x: safe.width - 70, y: 8, width: 58, height: 48)
        slider = CGRect(x: 80, y: 8, width: safe.width - 160, height: 48)

        let area = barY - route.maxY
        let side = max(1, min(width - 24, area - 116, 358))
        let top = route.maxY + (area - side - 94) / 2
        art = CGRect(x: safe.midX - side / 2, y: top, width: side, height: side)
        song = CGRect(x: left, y: art.maxY + 10, width: width, height: 60)
        artist = CGRect(x: left, y: song.maxY + 2, width: width, height: 22)
        live = CGRect(x: safe.midX - 132, y: safe.maxY - 156, width: 264, height: 128)
    }
}
