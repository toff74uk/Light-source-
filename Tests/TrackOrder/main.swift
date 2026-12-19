import Foundation

precondition(TrackOrder<Int>([], startingAt: 0) == nil)
precondition(TrackOrder([1], startingAt: -1) == nil)
precondition(TrackOrder([1], startingAt: 1) == nil)
var queue = TrackOrder(["Intro","Main","Finale"], startingAt: 1)!
precondition(queue.previous == 0 && queue.next == 2 && queue.current == "Main")
precondition(queue.select(3) == nil && queue.index == 1)
precondition(queue.select(2) == "Finale" && queue.next == nil)
queue.toggleRepeat()
precondition(queue.next == 0)
precondition(queue.select(0) == "Intro" && queue.previous == 2)
queue.toggleRepeat()
for _ in 0..<100 {
    _ = queue.select(1)
    queue.toggleShuffle()
    precondition(queue.index == 0 && queue.current == "Main" && queue.previous == nil)
    precondition(queue.order.sorted() == [0,1,2])
    let last = queue.select(2)
    queue.toggleShuffle()
    precondition(queue.current == last && queue.tracks == ["Intro", "Main", "Finale"])
}
print("Track order tests passed")
