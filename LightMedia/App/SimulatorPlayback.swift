#if targetEnvironment(simulator)
import UIKit

/// Opt-in integration check with the bundled 12-second H.264 + AAC clip.
/// This entry point is absent on phones. No network, provider or real library.
@MainActor enum SimulatorPlayback {
    static func start(in window: UIWindow) {
        let folder = FileManager.default.temporaryDirectory
        func record(_ text: String, file: String) {
            try? text.write(to: folder.appendingPathComponent(file), atomically: true, encoding: .utf8)
        }
        let session = PlaybackSession.shared
        let movie = Demo.catalogue(.MOVIE)[0]
        let player = PlayerViewController(item: movie, provider: nil, restart: true)
        window.rootViewController = player
        Task { @MainActor in
            func wait(_ condition: () -> Bool) async -> Bool {
                for _ in 0..<160 {
                    if condition() { return true }
                    try? await Task.sleep(nanoseconds: 125_000_000)
                }
                return false
            }
            func fail(_ message: String) { record(message, file: "failed") }
            guard await wait({ session.started && session.apple?.hasPicture == true && session.positionMs > 500 }) else {
                fail("Bundled video did not start with Apple.")
                return
            }
            session.pause()
            let position = session.positionMs
            record("Apple frame ready", file: "movie")
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            session.selectEngine(.vlc)
            guard !session.wantsPlay, session.player != nil, abs(session.positionMs - position) < 750 else {
                fail("Switching players lost pause or position.")
                return
            }
            session.play()
            guard await wait({ session.started && session.positionMs > position + 500 && session.player != nil }) else {
                fail("The VLC clock did not advance after switching.")
                return
            }
            record("VLC resumed", file: "vlc")
            session.stop()
            guard let clip = Bundle.main.url(forResource: "demo", withExtension: "mp4") else {
                fail("Demo missing.")
                return
            }
            let tracks = ["Opening", "Second take"].enumerated().map { index, title in
                MediaItem(kind: .AUDIO, id: "fixture-\(index)", name: title, category: "Local demo",
                          image: "", plot: "Light Media", ext: "mp4", seriesId: "", sourceURL: clip.absoluteString)
            }
            MusicQueue.shared.start(tracks, at: tracks[0])
            let music = PlayerViewController(item: tracks[0], provider: nil, restart: false)
            window.rootViewController = music
            guard await wait({ session.started && session.durationMs > 2_500 }) else {
                fail("First queue item did not play.")
                return
            }
            session.seek(to: session.durationMs - 1_500)
            guard await wait({ session.same(tracks[1]) && session.started }) else {
                fail("End of track did not advance to the next item.")
                return
            }
            session.pause()
            record("Apple video, paused switch, VLC playback and automatic next track passed.", file: "passed")
        }
    }
}
#endif
