import Foundation

public enum RepeatMode: String, Sendable, Equatable, CaseIterable {
  case off
  case all
  case one
}

/// Album order, an optional shuffle of that order, and repeat. The engine is not involved.
public struct MusicQueue: Sendable, Equatable {
  public private(set) var tracks: [MediaItem]
  public private(set) var index: Int
  public private(set) var shuffled: Bool
  public var repeatMode: RepeatMode
  private var order: [Int]

  public init(
    tracks: [MediaItem],
    startingAt: Int = 0,
    shuffled: Bool = false,
    repeatMode: RepeatMode = .off
  ) {
    self.tracks = tracks
    let start = tracks.indices.contains(startingAt) ? startingAt : 0
    self.index = tracks.isEmpty ? 0 : start
    self.shuffled = shuffled
    self.repeatMode = repeatMode
    self.order = Self.makeOrder(count: tracks.count, start: start, shuffled: shuffled)
  }

  public var current: MediaItem? {
    tracks.indices.contains(index) ? tracks[index] : nil
  }

  /// Tracks in the order they will play, starting with the current one only when shuffled.
  public var playbackOrder: [MediaItem] {
    order.compactMap { tracks.indices.contains($0) ? tracks[$0] : nil }
  }

  /// Advances. Repeat-one stays put. Repeat-off at the end returns nil and leaves the index alone.
  @discardableResult
  public mutating func next() -> MediaItem? {
    guard !tracks.isEmpty, current != nil else { return nil }
    if repeatMode == .one { return current }
    guard let position = order.firstIndex(of: index) else { return nil }
    let following = position + 1
    if following < order.count {
      index = order[following]
      return current
    }
    if repeatMode == .all, let first = order.first {
      index = first
      return current
    }
    return nil
  }

  /// Moves to the previous track. At the start of the queue this returns nil and stays put.
  @discardableResult
  public mutating func previous() -> MediaItem? {
    guard !tracks.isEmpty else { return nil }
    guard let position = order.firstIndex(of: index), position > 0 else { return nil }
    index = order[position - 1]
    return current
  }

  @discardableResult
  public mutating func jump(to trackIndex: Int) -> MediaItem? {
    guard tracks.indices.contains(trackIndex) else { return nil }
    index = trackIndex
    return current
  }

  public mutating func setShuffled(_ enabled: Bool) {
    guard enabled != shuffled else { return }
    shuffled = enabled
    order = Self.makeOrder(count: tracks.count, start: index, shuffled: enabled)
  }

  private static func makeOrder(count: Int, start: Int, shuffled: Bool) -> [Int] {
    guard count > 0 else { return [] }
    var indices = Array(0..<count)
    guard shuffled else { return indices }
    indices.shuffle()
    if let position = indices.firstIndex(of: start) {
      indices.swapAt(0, position)
    }
    return indices
  }
}
