import Testing
@testable import StarrCore

struct MusicQueueTests {
  private func track(_ id: String, number: Int) -> MediaItem {
    MediaItem(id: id, name: id, type: .audio, sortName: id, albumId: "album", indexNumber: number)
  }

  @Test func linearNextAndPrevious() {
    var queue = MusicQueue(tracks: [track("a", number: 1), track("b", number: 2), track("c", number: 3)], startingAt: 1)
    #expect(queue.current?.id == "b")
    #expect(queue.next()?.id == "c")
    #expect(queue.next() == nil)
    #expect(queue.current?.id == "c")
    #expect(queue.previous()?.id == "b")
    #expect(queue.previous()?.id == "a")
    #expect(queue.previous() == nil)
    #expect(queue.current?.id == "a")
  }

  @Test func repeatOneRestartsTheSameTrack() {
    var queue = MusicQueue(tracks: [track("a", number: 1), track("b", number: 2)], repeatMode: .one)
    #expect(queue.next()?.id == "a")
    #expect(queue.current?.id == "a")
  }

  @Test func repeatAllWraps() {
    var queue = MusicQueue(tracks: [track("a", number: 1), track("b", number: 2)], startingAt: 1, repeatMode: .all)
    #expect(queue.next()?.id == "a")
    #expect(queue.current?.id == "a")
  }

  @Test func shuffleKeepsTheStartingTrackFirst() {
    let tracks = (1...6).map { track("t\($0)", number: $0) }
    let queue = MusicQueue(tracks: tracks, startingAt: 3, shuffled: true)
    #expect(queue.current?.id == "t4")
    #expect(queue.playbackOrder.first?.id == "t4")
    #expect(Set(queue.playbackOrder.map(\.id)) == Set(tracks.map(\.id)))
  }
}
