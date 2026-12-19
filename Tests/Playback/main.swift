import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

func link(_ file: String) -> URL { URL(string: "https://server.invalid/live/name/secret/\(file)?token=private")! }
let hls = link("42.M3U8"), ts = link("42.ts")
let plan = PlaybackPlan(primary: hls, alternateLive: ts)
precondition(plan.routes(for: .automatic).map(\.engine) == [.apple, .vlc, .vlc])
precondition(plan.routes(for: .automatic).map(\.url) == [hls, hls, ts])
precondition(plan.routes(for: .automatic).first?.label == "Apple · HLS")
precondition(plan.routes(for: .vlc).map(\.url) == [hls])
precondition(plan.routes(for: .apple).map(\.url) == [hls])

let transport = PlaybackPlan(primary: ts, alternateLive: hls)
precondition(transport.routes(for: .automatic).map(\.engine) == [.vlc, .apple, .vlc])
precondition(transport.routes(for: .apple).map(\.url) == [hls])
precondition(PlaybackPlan(primary: ts, alternateLive: URL(string: "https://other.invalid/file.m3u8")).alternate == nil)
precondition(PlaybackPlan(primary: ts, alternateLive: URL(string: "http://server.invalid/file.m3u8")).alternate == nil)
precondition(PlaybackPlan(primary: link("42.mkv"), alternateLive: ts).alternate == nil)
precondition(PlaybackPlan(primary: link("42.mkv")).routes(for: .automatic).map(\.engine) == [.vlc])
precondition(PlaybackPlan(primary: link("42.private")).routes(for: .automatic).map(\.label) == ["VLC · Stream", "Apple · Stream"])
precondition(PlaybackPlan(primary: URL(fileURLWithPath: "/movie.mp4")).routes(for: .automatic).map(\.engine) == [.apple, .vlc])
precondition(PlaybackPlan(primary: URL(fileURLWithPath: "/demo.mp4"), loopDemo: true).routes(for: .automatic).map(\.engine) == [.vlc])
for scheme in ["smb", "ftp"] {
    let direct = PlaybackPlan(primary: URL(string: "\(scheme)://nas.invalid/video.mp4")!)
    precondition(!direct.modes.contains(.apple))
    precondition(direct.routes(for: .automatic).map(\.engine) == [.vlc])
}

var clock = PlaybackClock()
clock.start(at: 45_000, now: 100)
clock.update(time: 1_000, length: 90_000, now: 101)
precondition(clock.position == 45_000 && clock.pending == 45_000)
clock.update(time: 45_500, length: 90_000, now: 102)
precondition(clock.pending == nil && clock.position == 45_500)
clock.update(time: 0, length: 0, now: 103)
precondition(clock.position == 45_500 && clock.duration == 90_000)
precondition(!clock.stalled(started: true, playing: false, now: 800))
precondition(clock.stalled(started: true, playing: true, now: 122))
clock.seek(to: -10, now: 123)
precondition(clock.position == 0 && clock.pending == 0)
clock.seek(to: 100_000, now: 124)
precondition(clock.position == 89_999)
clock.update(time: 55_000, length: 90_000, now: 133)
precondition(clock.position == 55_000 && clock.pending == nil)
clock.start(at: 0, now: 135)
precondition(!clock.stalled(started: false, playing: true, now: 149))
precondition(clock.stalled(started: false, playing: true, now: 150))
precondition(PlaybackClock.millis(.nan) == 0 && PlaybackClock.millis(.infinity) == 0)
precondition(PlaybackClock.millis(30.5) == 30_500)
var opening = PlaybackClock()
opening.start(at: 200_000, now: 0)
opening.update(time: 0, length: 0, now: 10)
precondition(opening.position == 200_000 && opening.pending == 200_000)
opening.resetTimeout(now: 14)
precondition(!opening.stalled(started: false, playing: true, now: 23))
precondition(PlaybackPlan(primary: link("album.FLAC")).routes(for: .automatic).map(\.engine) == [.apple, .vlc])
print("Playback route and recovery tests passed.")

for (width, height, top, base) in [(320, 568, 20, 0), (375, 667, 20, 0), (375, 812, 44, 34),
                                    (390, 844, 47, 34), (393, 852, 59, 34), (440, 956, 62, 34)] {
    let safe = CGRect(x: 0, y: CGFloat(top), width: CGFloat(width), height: CGFloat(height - top - base))
    for episode in [false, true] {
        let layout = PortraitPlayerLayout(safe: safe, bottomInset: CGFloat(base), episode: episode)
        let header = [layout.browse, layout.settings, layout.extra, layout.title, layout.route]
        let transport = [layout.previous, layout.play, layout.next, layout.elapsed, layout.slider, layout.duration]
            .map { $0.offsetBy(dx: layout.transport.minX, dy: layout.transport.minY) }
        for button in [layout.browse, layout.settings, layout.extra, layout.live] + Array(transport.prefix(3)) + [transport[4]] {
            precondition(button.width >= 44 && button.height >= 44)
        }
        for controls in [header + [layout.art, layout.song, layout.artist] + transport, header + [layout.live]] {
            for (i, frame) in controls.enumerated() {
                precondition(safe.contains(frame))
                precondition(!controls.prefix(i).contains { frame.intersects($0) })
            }
        }
    }
}
print("Portrait player control, artwork, live TV and safe area checks passed.")
