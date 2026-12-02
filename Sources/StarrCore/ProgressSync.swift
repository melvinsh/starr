import Foundation
import GRDB

public enum FlushResult: Sendable, Equatable {
  case success(Int)
  case failed(String)
  case unauthorized
}

/// Flushes locally pending playback positions to Jellyfin.
///
/// Conflict policy: a pending local row always wins over a server snapshot. The server value is
/// merged only after a move is accepted, and only when the row has not advanced while the request
/// was in flight. There is deliberately no timestamp merge.
public actor ProgressSync {
  private let db: StarrDatabase
  private let store: LibraryStore
  private var api: JellyfinAPI?
  private var inFlight: Task<FlushResult, Never>?

  public init(db: StarrDatabase, store: LibraryStore, api: JellyfinAPI? = nil) {
    self.db = db
    self.store = store
    self.api = api
  }

  public func configure(api: JellyfinAPI?) {
    self.api = api
  }

  /// One flush at a time: concurrent callers await the same pass.
  public func flushIfNeeded() async -> FlushResult {
    if let inFlight {
      return await inFlight.value
    }
    let task = Task { await self.flush() }
    inFlight = task
    let result = await task.value
    inFlight = nil
    return result
  }

  public func flush() async -> FlushResult {
    guard let api else { return .failed("Not signed in.") }

    let rows: [PendingUserData]
    do {
      rows = try await store.pendingRows()
    } catch {
      return .failed(error.localizedDescription)
    }
    guard !rows.isEmpty else { return .success(0) }

    var flushed = 0
    for row in rows {
      do {
        let remote = try await api.updateUserData(
          itemId: row.itemId,
          positionTicks: row.positionTicks,
          played: row.played
        )
        try await merge(remote: remote, row: row)
        flushed += 1
      } catch JellyfinError.unauthorized {
        return .unauthorized
      } catch {
        return .failed((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
      }
    }
    return .success(flushed)
  }

  private func merge(remote: UserItemDataDto, row: PendingUserData) async throws {
    let remotePosition = remote.playbackPositionTicks ?? row.positionTicks
    let remotePlayed = remote.played ?? row.played
    try await db.pool.write { database in
      let unchanged = try Int.fetchOne(
        database,
        sql: """
          SELECT COUNT(*) FROM userData
          WHERE itemId = ? AND pending = 1 AND updatedAt = ?
          """,
        arguments: [row.itemId, row.updatedAt]
      ) ?? 0

      if unchanged > 0 {
        try database.execute(
          sql: """
            UPDATE userData SET
              positionTicks = ?, played = ?,
              playCount = COALESCE(?, playCount),
              lastPlayedDate = COALESCE(?, lastPlayedDate),
              isFavorite = COALESCE(?, isFavorite),
              pending = 0, updatedAt = ?
            WHERE itemId = ?
            """,
          arguments: [
            max(0, remotePosition), remotePlayed,
            remote.playCount, remote.lastPlayedDate, remote.isFavorite,
            Date().timeIntervalSince1970, row.itemId,
          ]
        )
      } else {
        // Playback advanced while the request was in flight: keep the newer local position and
        // the pending flag, merge only the non-position fields. The next pass sends it.
        try database.execute(
          sql: """
            UPDATE userData SET
              playCount = COALESCE(?, playCount),
              lastPlayedDate = COALESCE(?, lastPlayedDate),
              isFavorite = COALESCE(?, isFavorite)
            WHERE itemId = ? AND pending = 1
            """,
          arguments: [remote.playCount, remote.lastPlayedDate, remote.isFavorite, row.itemId]
        )
      }
    }
  }
}
