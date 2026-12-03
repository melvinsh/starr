import Foundation

/// One download together with the cached metadata used to present it.
///
/// A download can outlive its library entry, so `item` is optional.
public struct DownloadEntry: Sendable, Hashable, Identifiable {
  public let item: MediaItem?
  public let snapshot: DownloadSnapshot

  public var id: String { snapshot.itemId }

  public init(item: MediaItem?, snapshot: DownloadSnapshot) {
    self.item = item
    self.snapshot = snapshot
  }
}

/// Downloads for one show, one album, one movie, or a single entry that has no parent.
public struct DownloadGroup: Sendable, Hashable, Identifiable {
  public enum Kind: String, Sendable, Hashable, CaseIterable {
    case series
    case album
    case movie
    case other
  }

  public let id: String
  public let kind: Kind
  /// The show or album this group belongs to, when the library still has it.
  public let parent: MediaItem?
  public let title: String
  public let subtitle: String?
  public let entries: [DownloadEntry]

  public var itemCount: Int { entries.count }

  public var completedCount: Int {
    entries.count { $0.snapshot.state == .completed }
  }

  public var activeCount: Int {
    entries.count { $0.snapshot.state == .queued || $0.snapshot.state == .downloading }
  }

  public var pausedCount: Int {
    entries.count { $0.snapshot.state == .paused }
  }

  public var failedCount: Int {
    entries.count { $0.snapshot.state == .failed }
  }

  public var isComplete: Bool {
    !entries.isEmpty && completedCount == entries.count
  }

  public var hasFailure: Bool {
    failedCount > 0
  }

  /// Bytes already on disk, including partial downloads.
  public var bytesDownloaded: Int64 {
    entries.reduce(0) { $0 + max(0, $1.snapshot.bytesDownloaded) }
  }

  /// Expected size, falling back to the bytes already downloaded when the server did not report one.
  public var totalBytes: Int64 {
    entries.reduce(0) { $0 + max($1.snapshot.totalBytes, $1.snapshot.bytesDownloaded) }
  }

  public var progress: Double {
    guard totalBytes > 0 else { return isComplete ? 1 : 0 }
    return min(1, Double(bytesDownloaded) / Double(totalBytes))
  }

  public init(
    id: String,
    kind: Kind,
    parent: MediaItem?,
    title: String,
    subtitle: String?,
    entries: [DownloadEntry]
  ) {
    self.id = id
    self.kind = kind
    self.parent = parent
    self.title = title
    self.subtitle = subtitle
    self.entries = entries
  }
}

// MARK: - Grouping

public enum DownloadGrouping {
  /// Groups episodes by show and tracks by album, leaves movies and orphaned
  /// downloads on their own, and filters by a library search query.
  public static func groups(
    downloads: [DownloadSnapshot],
    items: [String: MediaItem],
    searchText: String = ""
  ) -> [DownloadGroup] {
    var builders: [String: Builder] = [:]

    for snapshot in downloads {
      let item = items[snapshot.itemId]
      let identity = identity(for: item, snapshot: snapshot, items: items)
      var builder = builders[identity.id] ?? Builder(identity: identity)
      builder.entries.append(DownloadEntry(item: item, snapshot: snapshot))
      builders[identity.id] = builder
    }

    let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    return builders.values
      .map { $0.makeGroup() }
      .filter { matches($0, query: query) }
      .sorted(by: ordered)
  }

  // MARK: Identity

  private struct Identity {
    let id: String
    let kind: DownloadGroup.Kind
    let parent: MediaItem?
    let title: String
    let subtitle: String?
  }

  private struct Builder {
    let identity: Identity
    var entries: [DownloadEntry] = []

    func makeGroup() -> DownloadGroup {
      var entries = entries
      switch identity.kind {
      case .series:
        entries.sort(by: episodeOrder)
      case .album:
        entries.sort(by: trackOrder)
      case .movie, .other:
        entries.sort(by: alphabeticalOrder)
      }
      return DownloadGroup(
        id: identity.id,
        kind: identity.kind,
        parent: identity.parent,
        title: identity.title,
        subtitle: identity.subtitle,
        entries: entries
      )
    }
  }

  private static func identity(
    for item: MediaItem?,
    snapshot: DownloadSnapshot,
    items: [String: MediaItem]
  ) -> Identity {
    guard let item else {
      return Identity(
        id: "other:\(snapshot.itemId)",
        kind: .other,
        parent: nil,
        title: snapshot.itemId,
        subtitle: nil
      )
    }

    switch item.type {
    case .episode:
      if let seriesId = item.seriesId {
        let parent = items[seriesId].flatMap { $0.type == .series ? $0 : nil }
        return Identity(
          id: "series:\(seriesId)",
          kind: .series,
          parent: parent,
          title: parent?.name ?? text(item.seriesName) ?? "Unknown Show",
          subtitle: nil
        )
      }
      if let seriesName = text(item.seriesName) {
        return Identity(
          id: "series-name:\(seriesName)",
          kind: .series,
          parent: nil,
          title: seriesName,
          subtitle: nil
        )
      }
      return standalone(item)

    case .audio:
      if let albumId = item.albumId {
        let parent = items[albumId].flatMap { $0.type == .musicAlbum ? $0 : nil }
        return Identity(
          id: "album:\(albumId)",
          kind: .album,
          parent: parent,
          title: parent?.name ?? text(item.album) ?? "Unknown Album",
          subtitle: text(parent?.albumArtist) ?? text(item.albumArtist)
        )
      }
      if let album = text(item.album) {
        return Identity(
          id: "album-name:\(album)",
          kind: .album,
          parent: nil,
          title: album,
          subtitle: text(item.albumArtist)
        )
      }
      return standalone(item)

    case .movie:
      return Identity(
        id: "movie:\(item.id)",
        kind: .movie,
        parent: item,
        title: item.name,
        subtitle: nil
      )

    case .series, .season, .musicAlbum:
      return standalone(item)
    }
  }

  private static func standalone(_ item: MediaItem) -> Identity {
    Identity(id: "other:\(item.id)", kind: .other, parent: nil, title: item.name, subtitle: nil)
  }

  private static func text(_ value: String?) -> String? {
    guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
    return value
  }

  // MARK: Ordering

  private static func ordered(_ first: DownloadGroup, _ second: DownloadGroup) -> Bool {
    let firstRank = rank(first.kind)
    let secondRank = rank(second.kind)
    if firstRank != secondRank { return firstRank < secondRank }
    let comparison = first.title.localizedCaseInsensitiveCompare(second.title)
    if comparison != .orderedSame { return comparison == .orderedAscending }
    return first.id < second.id
  }

  private static func rank(_ kind: DownloadGroup.Kind) -> Int {
    switch kind {
    case .series: return 0
    case .album: return 1
    case .movie: return 2
    case .other: return 3
    }
  }

  private static func episodeOrder(_ first: DownloadEntry, _ second: DownloadEntry) -> Bool {
    let firstSeason = first.item?.parentIndexNumber ?? Int.max
    let secondSeason = second.item?.parentIndexNumber ?? Int.max
    if firstSeason != secondSeason { return firstSeason < secondSeason }
    let firstEpisode = first.item?.indexNumber ?? Int.max
    let secondEpisode = second.item?.indexNumber ?? Int.max
    if firstEpisode != secondEpisode { return firstEpisode < secondEpisode }
    return alphabeticalOrder(first, second)
  }

  private static func trackOrder(_ first: DownloadEntry, _ second: DownloadEntry) -> Bool {
    let firstDisc = first.item?.parentIndexNumber ?? Int.max
    let secondDisc = second.item?.parentIndexNumber ?? Int.max
    if firstDisc != secondDisc { return firstDisc < secondDisc }
    let firstTrack = first.item?.indexNumber ?? Int.max
    let secondTrack = second.item?.indexNumber ?? Int.max
    if firstTrack != secondTrack { return firstTrack < secondTrack }
    return alphabeticalOrder(first, second)
  }

  private static func alphabeticalOrder(_ first: DownloadEntry, _ second: DownloadEntry) -> Bool {
    let firstTitle = first.item?.sortName ?? first.item?.name ?? first.id
    let secondTitle = second.item?.sortName ?? second.item?.name ?? second.id
    let comparison = firstTitle.localizedCaseInsensitiveCompare(secondTitle)
    if comparison != .orderedSame { return comparison == .orderedAscending }
    return first.id < second.id
  }

  // MARK: Search

  private static func matches(_ group: DownloadGroup, query: String) -> Bool {
    guard !query.isEmpty else { return true }
    if group.title.localizedCaseInsensitiveContains(query) { return true }
    if let subtitle = group.subtitle, subtitle.localizedCaseInsensitiveContains(query) { return true }
    return group.entries.contains { entryMatches($0, query: query) }
  }

  private static func entryMatches(_ entry: DownloadEntry, query: String) -> Bool {
    guard let item = entry.item else { return false }
    if item.name.localizedCaseInsensitiveContains(query) { return true }
    if let seriesName = item.seriesName, seriesName.localizedCaseInsensitiveContains(query) {
      return true
    }
    if let album = item.album, album.localizedCaseInsensitiveContains(query) { return true }
    if let artist = item.albumArtist, artist.localizedCaseInsensitiveContains(query) { return true }
    return false
  }
}
