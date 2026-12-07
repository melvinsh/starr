import Foundation
import GRDB

public actor LibraryStore {
  private let db: StarrDatabase
  private let encoder = JSONEncoder()
  private let decoder = JSONDecoder()

  public init(db: StarrDatabase) {
    self.db = db
  }

  // MARK: - Library

  /// Replace the cached library. Server snapshots never overwrite a pending local user-data row.
  public func replaceLibrary(items: [MediaItem]) async throws {
    let encoder = encoder
    try await db.pool.write { database in
      let now = Date().timeIntervalSince1970
      for item in items {
        let subtitlesJSON = try String(
          data: encoder.encode(item.externalSubtitles),
          encoding: .utf8
        ) ?? "[]"

        try database.execute(
          sql: """
            INSERT INTO libraryItem (
              id, type, name, sortName, seriesId, seasonId, seriesName, seasonName,
              indexNumber, parentIndexNumber, runtimeTicks, productionYear, overview,
              officialRating, communityRating, dateCreated, imageTag, backdropTag,
              mediaSourceId, container, sizeBytes, externalSubtitlesJSON,
              videoSummary, audioSummary, albumId, album, albumArtist, updatedAt
            ) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
            ON CONFLICT(id) DO UPDATE SET
              type=excluded.type, name=excluded.name, sortName=excluded.sortName,
              seriesId=excluded.seriesId, seasonId=excluded.seasonId,
              seriesName=excluded.seriesName, seasonName=excluded.seasonName,
              indexNumber=excluded.indexNumber, parentIndexNumber=excluded.parentIndexNumber,
              runtimeTicks=excluded.runtimeTicks, productionYear=excluded.productionYear,
              overview=excluded.overview, officialRating=excluded.officialRating,
              communityRating=excluded.communityRating, dateCreated=excluded.dateCreated,
              imageTag=excluded.imageTag, backdropTag=excluded.backdropTag,
              mediaSourceId=excluded.mediaSourceId, container=excluded.container,
              sizeBytes=excluded.sizeBytes, externalSubtitlesJSON=excluded.externalSubtitlesJSON,
              videoSummary=excluded.videoSummary, audioSummary=excluded.audioSummary,
              albumId=excluded.albumId, album=excluded.album, albumArtist=excluded.albumArtist,
              updatedAt=excluded.updatedAt
            """,
          arguments: [
            item.id, item.type.rawValue, item.name, item.sortName,
            item.seriesId, item.seasonId, item.seriesName, item.seasonName,
            item.indexNumber, item.parentIndexNumber, item.runtimeTicks,
            item.productionYear, item.overview, item.officialRating,
            item.communityRating, item.dateCreated, item.imageTag, item.backdropTag,
            item.mediaSourceId, item.container, item.sizeBytes, subtitlesJSON,
            item.videoSummary, item.audioSummary, item.albumId, item.album, item.albumArtist, now,
          ]
        )

        let userData = item.userData
        try database.execute(
          sql: """
            INSERT INTO userData (
              itemId, positionTicks, played, playCount, lastPlayedDate,
              isFavorite, pending, updatedAt
            ) VALUES (?,?,?,?,?,?,0,?)
            ON CONFLICT(itemId) DO UPDATE SET
              positionTicks=excluded.positionTicks,
              played=excluded.played,
              playCount=excluded.playCount,
              lastPlayedDate=excluded.lastPlayedDate,
              isFavorite=excluded.isFavorite,
              updatedAt=excluded.updatedAt
            WHERE userData.pending = 0
            """,
          arguments: [
            item.id,
            userData.positionTicks,
            userData.played,
            userData.playCount,
            userData.lastPlayedDate,
            userData.isFavorite,
            now,
          ]
        )
      }

      // Every row in this snapshot was stamped with `now`; anything else is gone from
      // the server and must leave the cache too. userData and download rows survive.
      try database.execute(
        sql: "DELETE FROM libraryItem WHERE updatedAt <> ?",
        arguments: [now]
      )
    }
  }

  public func snapshot() async throws -> LibrarySnapshot {
    let decoder = decoder
    let rows = try await db.pool.read { database in
      try Row.fetchAll(database, sql: """
        SELECT l.*,
               u.positionTicks AS udPositionTicks,
               u.played AS udPlayed,
               u.playCount AS udPlayCount,
               u.lastPlayedDate AS udLastPlayedDate,
               u.isFavorite AS udIsFavorite,
               COALESCE(u.pending, 0) AS udPending
        FROM libraryItem l
        LEFT JOIN userData u ON u.itemId = l.id
        ORDER BY l.sortName
        """).map(StoredItemRow.init)
    }

    var snapshot = LibrarySnapshot()
    var seasonsBySeries: [String: [MediaItem]] = [:]
    var episodesBySeason: [String: [MediaItem]] = [:]
    var tracksByAlbum: [String: [MediaItem]] = [:]

    for row in rows {
      guard let type = ItemType(rawValue: row.type) else { continue }
      let subtitles: [SubtitleRef]
      if let json = row.externalSubtitlesJSON, let data = json.data(using: .utf8) {
        subtitles = (try? decoder.decode([SubtitleRef].self, from: data)) ?? []
      } else {
        subtitles = []
      }

      let item = MediaItem(
        id: row.id,
        name: row.name,
        type: type,
        sortName: row.sortName ?? row.name,
        seriesId: row.seriesId,
        seasonId: row.seasonId,
        seriesName: row.seriesName,
        seasonName: row.seasonName,
        albumId: row.albumId,
        album: row.album,
        albumArtist: row.albumArtist,
        indexNumber: row.indexNumber,
        parentIndexNumber: row.parentIndexNumber,
        runtimeTicks: row.runtimeTicks,
        productionYear: row.productionYear,
        overview: row.overview,
        officialRating: row.officialRating,
        communityRating: row.communityRating,
        dateCreated: row.dateCreated,
        imageTag: row.imageTag,
        backdropTag: row.backdropTag,
        mediaSourceId: row.mediaSourceId,
        container: row.container,
        sizeBytes: row.sizeBytes,
        externalSubtitles: subtitles,
        videoSummary: row.videoSummary ?? "",
        audioSummary: row.audioSummary ?? "",
        userData: UserDataSnapshot(
          positionTicks: row.udPositionTicks ?? 0,
          played: row.udPlayed ?? false,
          playCount: row.udPlayCount ?? 0,
          lastPlayedDate: row.udLastPlayedDate,
          isFavorite: row.udIsFavorite ?? false
        )
      )

      snapshot.itemsById[item.id] = item
      switch item.type {
      case .movie:
        snapshot.movies.append(item)
      case .series:
        snapshot.series.append(item)
      case .season:
        if let seriesId = item.seriesId {
          seasonsBySeries[seriesId, default: []].append(item)
        }
      case .episode:
        if let seasonId = item.seasonId {
          episodesBySeason[seasonId, default: []].append(item)
        }
      case .audio:
        if let albumId = item.albumId {
          tracksByAlbum[albumId, default: []].append(item)
        }
      case .musicAlbum:
        snapshot.albums.append(item)
      }
    }

    for key in seasonsBySeries.keys {
      seasonsBySeries[key]?.sort {
        ($0.parentIndexNumber ?? 0, $0.indexNumber ?? 0) < ($1.parentIndexNumber ?? 0, $1.indexNumber ?? 0)
      }
    }
    for key in episodesBySeason.keys {
      episodesBySeason[key]?.sort {
        ($0.parentIndexNumber ?? 0, $0.indexNumber ?? 0) < ($1.parentIndexNumber ?? 0, $1.indexNumber ?? 0)
      }
    }

    snapshot.seasonsBySeries = seasonsBySeries
    snapshot.episodesBySeason = episodesBySeason
    snapshot.albums.sort { $0.sortName.localizedCaseInsensitiveCompare($1.sortName) == .orderedAscending }
    for key in tracksByAlbum.keys {
      tracksByAlbum[key]?.sort {
        ($0.parentIndexNumber ?? 0, $0.indexNumber ?? 0, $0.sortName)
          < ($1.parentIndexNumber ?? 0, $1.indexNumber ?? 0, $1.sortName)
      }
    }
    snapshot.tracksByAlbum = tracksByAlbum
    var albumsByArtist: [String: [MediaItem]] = [:]
    for album in snapshot.albums {
      let artist = album.albumArtist?.trimmingCharacters(in: .whitespacesAndNewlines)
      let name = (artist?.isEmpty == false ? artist! : nil) ?? "Unknown artist"
      albumsByArtist[name, default: []].append(album)
    }
    for key in albumsByArtist.keys {
      albumsByArtist[key]?.sort { $0.sortName.localizedCaseInsensitiveCompare($1.sortName) == .orderedAscending }
    }
    snapshot.albumsByArtist = albumsByArtist

    let playable = snapshot.movies + episodesBySeason.values.flatMap { $0 }
    snapshot.continueWatching = Array(
      playable
        .filter { $0.userData.positionTicks > 300_000_000 && !$0.userData.played }
        .sorted { ($0.userData.lastPlayedDate ?? "") > ($1.userData.lastPlayedDate ?? "") }
        .prefix(20)
    )
    snapshot.recent = Array(
      playable
        .sorted { ($0.dateCreated ?? "") > ($1.dateCreated ?? "") }
        .prefix(20)
    )

    return snapshot
  }

  public func item(id: String) async throws -> MediaItem? {
    try await snapshot().itemsById[id]
  }

  // MARK: - Local user data

  /// Persist the live playback position locally and mark it for the outbox.
  public func markPlayback(itemId: String, positionTicks: Int64, played: Bool) async throws {
    let clamped = max(0, positionTicks)
    try await db.pool.write { database in
      try database.execute(
        sql: """
          INSERT INTO userData (
            itemId, positionTicks, played, playCount, lastPlayedDate,
            isFavorite, pending, updatedAt
          ) VALUES (?,?,?,0,NULL,0,1,?)
          ON CONFLICT(itemId) DO UPDATE SET
            positionTicks=excluded.positionTicks,
            played=excluded.played,
            pending=1,
            updatedAt=excluded.updatedAt
          """,
        arguments: [itemId, clamped, played, Date().timeIntervalSince1970]
      )
    }
  }

  public func pendingCount() async throws -> Int {
    try await db.pool.read { database in
      try Int.fetchOne(database, sql: "SELECT COUNT(*) FROM userData WHERE pending = 1") ?? 0
    }
  }

  public func pendingRows() async throws -> [PendingUserData] {
    try await db.pool.read { database in
      try Row.fetchAll(
        database,
        sql: """
          SELECT itemId, positionTicks, played, updatedAt
          FROM userData WHERE pending = 1 ORDER BY updatedAt
          """
      ).map {
        PendingUserData(
          itemId: $0["itemId"],
          positionTicks: $0["positionTicks"],
          played: $0["played"],
          updatedAt: $0["updatedAt"]
        )
      }
    }
  }

  /// Merge a server response without ever clobbering a row that became pending again.
  public func applyRemoteUserData(
    itemId: String,
    positionTicks: Int64,
    played: Bool,
    playCount: Int?,
    lastPlayedDate: String?,
    isFavorite: Bool?
  ) async throws {
    try await db.pool.write { database in
      try database.execute(
        sql: """
          UPDATE userData SET
            positionTicks = ?,
            played = ?,
            playCount = COALESCE(?, playCount),
            lastPlayedDate = COALESCE(?, lastPlayedDate),
            isFavorite = COALESCE(?, isFavorite),
            updatedAt = ?
          WHERE itemId = ? AND pending = 0
          """,
        arguments: [
          max(0, positionTicks), played, playCount, lastPlayedDate, isFavorite,
          Date().timeIntervalSince1970, itemId,
        ]
      )
    }
  }
}

private struct StoredItemRow: Sendable {
  let id: String
  let type: String
  let name: String
  let sortName: String?
  let seriesId: String?
  let seasonId: String?
  let seriesName: String?
  let seasonName: String?
  let indexNumber: Int?
  let parentIndexNumber: Int?
  let runtimeTicks: Int64?
  let productionYear: Int?
  let overview: String?
  let officialRating: String?
  let communityRating: Double?
  let dateCreated: String?
  let imageTag: String?
  let backdropTag: String?
  let mediaSourceId: String?
  let container: String?
  let sizeBytes: Int64?
  let externalSubtitlesJSON: String?
  let videoSummary: String?
  let audioSummary: String?
  let albumId: String?
  let album: String?
  let albumArtist: String?
  let udPositionTicks: Int64?
  let udPlayed: Bool?
  let udPlayCount: Int?
  let udLastPlayedDate: String?
  let udIsFavorite: Bool?

  init(_ row: Row) {
    id = row["id"] ?? ""
    type = row["type"] ?? ""
    name = row["name"] ?? ""
    sortName = row["sortName"]
    seriesId = row["seriesId"]
    seasonId = row["seasonId"]
    seriesName = row["seriesName"]
    seasonName = row["seasonName"]
    indexNumber = row["indexNumber"]
    parentIndexNumber = row["parentIndexNumber"]
    runtimeTicks = row["runtimeTicks"]
    productionYear = row["productionYear"]
    overview = row["overview"]
    officialRating = row["officialRating"]
    communityRating = row["communityRating"]
    dateCreated = row["dateCreated"]
    imageTag = row["imageTag"]
    backdropTag = row["backdropTag"]
    mediaSourceId = row["mediaSourceId"]
    container = row["container"]
    sizeBytes = row["sizeBytes"]
    externalSubtitlesJSON = row["externalSubtitlesJSON"]
    videoSummary = row["videoSummary"]
    audioSummary = row["audioSummary"]
    albumId = row["albumId"]
    album = row["album"]
    albumArtist = row["albumArtist"]
    udPositionTicks = row["udPositionTicks"]
    udPlayed = row["udPlayed"]
    udPlayCount = row["udPlayCount"]
    udLastPlayedDate = row["udLastPlayedDate"]
    udIsFavorite = row["udIsFavorite"]
  }
}

public struct PendingUserData: Sendable {
  public let itemId: String
  public let positionTicks: Int64
  public let played: Bool
  public let updatedAt: Double

  public init(itemId: String, positionTicks: Int64, played: Bool, updatedAt: Double) {
    self.itemId = itemId
    self.positionTicks = positionTicks
    self.played = played
    self.updatedAt = updatedAt
  }
}
