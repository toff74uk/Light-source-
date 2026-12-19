#if targetEnvironment(simulator)
import UIKit

/// Opt-in integration check with the bundled 12-second H.264 + AAC clip.
/// This entry point is absent on phones. No network, provider or real library.
@MainActor enum SimulatorPlayback {
    static func start(in window: UIWindow) {
        let folder = FileManager.default.temporaryDirectory
        @MainActor func record(_ text: String, file: String) {
            try? text.write(to: folder.appendingPathComponent(file), atomically: true, encoding: .utf8)
        }
        let session = PlaybackSession.shared
        let movie = Demo.catalogue(.MOVIE)[0]
        let player = PlayerViewController(item: movie, provider: nil, restart: true)
        window.rootViewController = player
        Task { @MainActor in
            @MainActor func wait(_ condition: @MainActor () -> Bool) async -> Bool {
                for _ in 0..<160 {
                    if condition() { return true }
                    try? await Task.sleep(nanoseconds: 125_000_000)
                }
                return false
            }
            @MainActor func fail(_ message: String) { record(message, file: "failed") }
            // Wait for simctl to finish each capture. Under load it can take
            // longer than the demo clip to return the first framebuffer.
            @MainActor func captured(_ name: String) async -> Bool {
                try? await Task.sleep(nanoseconds: 400_000_000)
                record(name, file: name)
                let marker = folder.appendingPathComponent(name + ".captured")
                for _ in 0..<300 {
                    if FileManager.default.fileExists(atPath: marker.path) { return true }
                    try? await Task.sleep(nanoseconds: 125_000_000)
                }
                fail("No screenshot confirmation for " + name)
                return false
            }
            guard await wait({ session.started && session.apple?.hasPicture == true && session.positionMs > 500 }) else {
                fail("Bundled video did not start with Apple.")
                return
            }
            session.pause()
            if #available(iOS 16, *), window.bounds.width > window.bounds.height {
                window.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
            }
            guard await wait({ player.view.bounds.height > player.view.bounds.width }) else {
                fail("Player could not rotate to portrait."); return
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
            let position = session.positionMs
            guard await captured("movie") else { return }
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
            guard await captured("music") else { return }
            session.stopPreview()

            // Exercise the actual menu and draft editor on the same fresh simulator.
            let main = MainViewController()
            let nav = LandscapeNavigationController(rootViewController: main)
            nav.setNavigationBarHidden(true, animated: false)
            window.rootViewController = nav
            @MainActor func find(_ id: String, in view: UIView) -> UIControl? {
                if view.accessibilityIdentifier == id, let button = view as? UIControl { return button }
                for child in view.subviews {
                    if let button = find(id, in: child) { return button }
                }
                return nil
            }
            if #available(iOS 16, *) {
                window.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape))
            }
            guard await wait({ main.view.window != nil && main.view.bounds.width > main.view.bounds.height }),
                  let settings = find("Settings", in: main.view) else { fail("Settings missing."); return }
            settings.sendActions(for: .touchUpInside)
            main.view.layoutIfNeeded()
            try? await Task.sleep(nanoseconds: 500_000_000)
            main.view.layoutIfNeeded()
            let destinations = MediaSetting.allCases.compactMap { find("settings-" + $0.rawValue, in: main.view) }
            guard destinations.count == 10, let appearance = destinations.first,
                  destinations.allSatisfy({ $0.bounds.width > 44 && $0.bounds.height > 44 }) else {
                fail("Settings tiles did not fit."); return
            }
            guard await captured("settings") else { return }
            appearance.sendActions(for: .touchUpInside)
            guard await wait({ nav.topViewController is AppearanceViewController }),
                  let editor = nav.topViewController,
                  let reset = find("appearance-reset", in: editor.view),
                  let cancel = find("appearance-cancel", in: editor.view) else {
                fail("Cannot open Appearance."); return
            }
            let before = Prefs.named("appearance").all()
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard await captured("appearance") else { return }
            reset.sendActions(for: .touchUpInside)
            cancel.sendActions(for: .touchUpInside)
            guard nav.topViewController === main, before == Prefs.named("appearance").all() else {
                fail("Cancelling a preview changed the saved appearance."); return
            }
            record("Apple video, paused switch, VLC playback, next track, Settings and Cancel passed.", file: "passed")
        }
    }
}
#endif
