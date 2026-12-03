import Foundation
import GRDB

public final class StarrDatabase: Sendable {
  public let pool: DatabasePool

  public static func defaultURL() -> URL {
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    return support.appending(path: "Starr/starr.sqlite")
  }

  public init(url: URL) throws {
    let directory = url.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    pool = try DatabasePool(path: url.path)
    try Self.migrator.migrate(pool)
  }

  private static var migrator: DatabaseMigrator {
    var migrator = DatabaseMigrator()
    migrator.registerMigration("v1") { db in
      try db.execute(sql: """
        CREATE TABLE libraryItem(
          id TEXT PRIMARY KEY, type TEXT NOT NULL, name TEXT NOT NULL, sortName TEXT,
          seriesId TEXT, seasonId TEXT, seriesName TEXT, seasonName TEXT,
          indexNumber INTEGER, parentIndexNumber INTEGER, runtimeTicks INTEGER,
          productionYear INTEGER, overview TEXT, officialRating TEXT, communityRating REAL,
          dateCreated TEXT, imageTag TEXT, backdropTag TEXT, mediaSourceId TEXT,
          container TEXT, sizeBytes INTEGER, externalSubtitlesJSON TEXT,
          videoSummary TEXT, audioSummary TEXT, updatedAt DOUBLE NOT NULL
        );
        CREATE TABLE userData(
          itemId TEXT PRIMARY KEY, positionTicks INTEGER NOT NULL DEFAULT 0,
          played INTEGER NOT NULL DEFAULT 0, playCount INTEGER NOT NULL DEFAULT 0,
          lastPlayedDate TEXT, isFavorite INTEGER NOT NULL DEFAULT 0,
          pending INTEGER NOT NULL DEFAULT 0, updatedAt DOUBLE NOT NULL
        );
        CREATE TABLE download(
          itemId TEXT PRIMARY KEY, state TEXT NOT NULL,
          bytesDownloaded INTEGER NOT NULL DEFAULT 0, totalBytes INTEGER NOT NULL DEFAULT 0,
          mediaPath TEXT, subtitlePathsJSON TEXT, error TEXT,
          createdAt DOUBLE NOT NULL, updatedAt DOUBLE NOT NULL
        );
        CREATE INDEX idx_library_type ON libraryItem(type);
        CREATE INDEX idx_library_series ON libraryItem(seriesId, seasonId, parentIndexNumber, indexNumber);
        CREATE INDEX idx_library_sort ON libraryItem(sortName);
        CREATE INDEX idx_userdata_pending ON userData(pending);
        """)
    }
    migrator.registerMigration("v2-download-auto-resume") { db in
      try db.execute(sql: "ALTER TABLE download ADD COLUMN autoResume INTEGER NOT NULL DEFAULT 0")
    }
    migrator.registerMigration("v3-music") { db in
      try db.execute(sql: "ALTER TABLE libraryItem ADD COLUMN albumId TEXT")
      try db.execute(sql: "ALTER TABLE libraryItem ADD COLUMN album TEXT")
      try db.execute(sql: "ALTER TABLE libraryItem ADD COLUMN albumArtist TEXT")
    }
    return migrator
  }
}

public struct LibrarySnapshot: Sendable {
  public var movies: [MediaItem] = []
  public var series: [MediaItem] = []
  public var seasonsBySeries: [String: [MediaItem]] = [:]
  public var episodesBySeason: [String: [MediaItem]] = [:]
  public var continueWatching: [MediaItem] = []
  public var recent: [MediaItem] = []
  public var albums: [MediaItem] = []
  public var tracksByAlbum: [String: [MediaItem]] = [:]
  public var albumsByArtist: [String: [MediaItem]] = [:]
  public var itemsById: [String: MediaItem] = [:]

  public var artistNames: [String] {
    albumsByArtist.keys.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
  }

  public init() {}

  public func item(id: String) -> MediaItem? { itemsById[id] }

  public var episodeCount: Int { episodesBySeason.values.reduce(0) { $0 + $1.count } }
  public var seasonCount: Int { seasonsBySeries.values.reduce(0) { $0 + $1.count } }
}

public enum LibraryStoreError: Error, Sendable {
  case missingDatabase
}

extension StarrDatabase {
  /// Blocking write used at app termination, where no async work can be awaited.
  public func markPlaybackSync(itemId: String, positionTicks: Int64, played: Bool) throws {
    let clamped = max(0, positionTicks)
    let now = Date().timeIntervalSince1970
    try pool.write { database in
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
        arguments: [itemId, clamped, played, now]
      )
    }
  }
}
