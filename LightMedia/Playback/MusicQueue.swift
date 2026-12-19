import MediaPlayer
import UIKit

/// Follows the shared player between full screen, preview and the Lock Screen.
final class MusicQueue: NSObject {
    static let shared = MusicQueue()
    private var session: PlaybackSession { .shared }
    private(set) var list: TrackOrder<MediaItem>?
    private var revision = 0
    private var switching = false
    private var scheduled = false

    private override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(changed), name: PlaybackSession.changed, object: nil)
        let commands = MPRemoteCommandCenter.shared()
        commands.previousTrackCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.step(forward: false) }
            return .success
        }
        commands.nextTrackCommand.addTarget { [weak self] _ in
            DispatchQueue.main.async { self?.step(forward: true) }
            return .success
        }
        updateCommands()
    }

    func start(_ tracks: [MediaItem], at item: MediaItem) {
        clear()
        let music = tracks.filter { $0.kind == .AUDIO && !$0.sourceURL.isEmpty }
        guard let i = music.firstIndex(of: item) else { return }
        list = TrackOrder(music, startingAt: i)
        play(i)
    }

    func clear() {
        revision &+= 1
        scheduled = false
        list = nil
        updateCommands()
    }

    func toggleShuffle() { list?.toggleShuffle(); updateCommands() }
    func toggleRepeat() { list?.toggleRepeat(); updateCommands() }

    private func updateCommands() {
        let commands = MPRemoteCommandCenter.shared()
        commands.previousTrackCommand.isEnabled = list != nil
        commands.nextTrackCommand.isEnabled = list?.next != nil
    }

    func step(forward: Bool) {
        guard let queue = list, session.item == queue.current else { return }
        if !forward && (session.positionMs > 3_000 || queue.previous == nil) {
            play(queue.index)
        } else if let row = forward ? queue.next : queue.previous {
            play(row)
        }
    }

    func play(_ row: Int) {
        guard let next = list?.select(row) else { return }
        revision &+= 1
        scheduled = false
        switching = true
        if session.obtain(next, provider: nil, restart: true), !session.wantsPlay { session.play() }
        switching = false
        updateCommands()
    }

    @objc private func changed() {
        guard !switching, let queue = list else { return }
        guard session.item == queue.current else { clear(); return }
        guard session.ended, session.failure == nil, !scheduled, queue.next != nil else { return }
        // Leave the callback before replacing its player. Ignore an old end event if
        // the user has already skipped, stopped, replayed or selected another item.
        scheduled = true
        let ticket = revision
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.revision == ticket else { return }
            self.scheduled = false
            guard self.session.ended, self.session.failure == nil, let next = self.list?.next else { return }
            self.play(next)
        }
    }
}
