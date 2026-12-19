import Foundation

/// Snapshot of the loaded folder, kept only while its tracks are playing.
/// The original server order makes turning shuffle off predictable.
struct TrackOrder<Track> {
    private let original: [Track]
    private(set) var order: [Int]
    private(set) var index: Int
    private(set) var shuffled = false
    private(set) var repeatAll = false

    init?(_ tracks: [Track], startingAt index: Int) {
        guard tracks.indices.contains(index) else { return nil }
        original = tracks
        order = Array(tracks.indices)
        self.index = index
    }

    var tracks: [Track] { order.map { original[$0] } }
    var current: Track { original[order[index]] }
    var next: Int? { index + 1 < order.count ? index + 1 : (repeatAll ? 0 : nil) }
    var previous: Int? { index > 0 ? index - 1 : (repeatAll ? order.count - 1 : nil) }

    mutating func select(_ row: Int) -> Track? {
        guard order.indices.contains(row) else { return nil }
        index = row
        return current
    }

    mutating func toggleShuffle() {
        let currentIndex = order[index]
        shuffled.toggle()
        order = Array(original.indices)
        if shuffled {
            order.remove(at: currentIndex)
            order.shuffle()
            order.insert(currentIndex, at: 0)
            index = 0
        } else { index = currentIndex }
    }

    mutating func toggleRepeat() { repeatAll.toggle() }
}
