import Foundation
import GRDB

// MARK: - Public types

public enum DownloadState: String, Codable, Sendable, CaseIterable {
  case queued
  case downloading
  case paused
  case completed
  case failed
}

public struct DownloadSnapshot: Sendable, Identifiable, Hashable {
  public var itemId: String
  public var state: DownloadState
  public var bytesDownloaded: Int64
  public var totalBytes: Int64
  public var mediaPath: String?
  public var subtitlePaths: [Int: String]
  public var error: String?
  /// Set for an interrupted or retryable download. A pause the user asked for stays false,
  /// so coming back online does not start it again.
  public var autoResume: Bool
  public var createdAt: Date
  public var updatedAt: Date

  public var id: String { itemId }

  public var progress: Double {
    guard totalBytes > 0 else { return 0 }
    return min(1, Double(bytesDownloaded) / Double(totalBytes))
  }

  public init(
    itemId: String,
    state: DownloadState,
    bytesDownloaded: Int64 = 0,
    totalBytes: Int64 = 0,
    mediaPath: String? = nil,
    subtitlePaths: [Int: String] = [:],
    error: String? = nil,
    autoResume: Bool = false,
    createdAt: Date = Date(),
    updatedAt: Date = Date()
  ) {
    self.itemId = itemId
    self.state = state
    self.bytesDownloaded = bytesDownloaded
    self.totalBytes = totalBytes
    self.mediaPath = mediaPath
    self.subtitlePaths = subtitlePaths
    self.error = error
    self.autoResume = autoResume
    self.createdAt = createdAt
    self.updatedAt = updatedAt
  }
}

public struct DownloadedMedia: Sendable {
  public let mediaURL: URL
  public let subtitleURLs: [Int: URL]

  public init(mediaURL: URL, subtitleURLs: [Int: URL]) {
    self.mediaURL = mediaURL
    self.subtitleURLs = subtitleURLs
  }
}

public struct ContentRange: Equatable, Sendable {
  public let start: Int64
  public let end: Int64
  public let total: Int64?

  public init(start: Int64, end: Int64, total: Int64?) {
    self.start = start
    self.end = end
    self.total = total
  }
}

// MARK: - Manager

public actor DownloadManager {
  private let db: StarrDatabase
  private let libraryStore: LibraryStore?
  private let baseDirectory: URL
  private var session: JellyfinSession?
  private var running: [String: Task<Void, Never>] = [:]
  private var operations: [String: DownloadOperation] = [:]
  private var updateContinuation: AsyncStream<[DownloadSnapshot]>.Continuation?
  private let maxConcurrent = 2
  /// After this many stalled transfers in a row the watchdog is turned off for
  /// the item, so a genuinely slow link is not reconnected forever.
  private let maxStallReconnects = 3
  private let encoder = JSONEncoder()
  private let decoder = JSONDecoder()

  public init(
    db: StarrDatabase,
    libraryStore: LibraryStore?,
    downloadsDirectory: URL = DownloadManager.downloadsDirectory()
  ) {
    self.db = db
    self.libraryStore = libraryStore
    self.baseDirectory = downloadsDirectory
  }

  // MARK: Configuration

  public func configure(session: JellyfinSession?) {
    self.session = session
  }

  public func updates() -> AsyncStream<[DownloadSnapshot]> {
    AsyncStream { continuation in
      self.updateContinuation = continuation
      Task { await self.emit() }
    }
  }

  public func snapshots() async -> [DownloadSnapshot] {
    (try? await loadAll()) ?? []
  }

  /// Rewrite interrupted rows to paused using the bytes actually on disk.
  public func reconcileInterruptedDownloads() async throws {
    let interrupted = try await loadAll().filter { $0.state == .downloading }
    for record in interrupted {
      let existing = mediaFileSize(itemId: record.itemId, container: nil)
      try await save(
        DownloadSnapshot(
          itemId: record.itemId,
          state: .paused,
          bytesDownloaded: existing,
          totalBytes: max(record.totalBytes, existing),
          mediaPath: record.mediaPath,
          subtitlePaths: record.subtitlePaths,
          error: record.error,
          autoResume: true,
          createdAt: record.createdAt
        )
      )
    }
    if !interrupted.isEmpty { await emit() }
  }

  /// Called after a successful sync or a satisfied path event.
  public func serverBecameReachable() async {
    guard session != nil else { return }
    do {
      try await db.pool.write { database in
        try database.execute(
          sql: """
            UPDATE download SET state = 'queued', updatedAt = ?
            WHERE state = 'paused' AND autoResume = 1
            """,
          arguments: [Date().timeIntervalSince1970]
        )
      }
    } catch { return }
    await emit()
    await pump()
  }

  // MARK: Queue

  public func enqueue(item: MediaItem) async {
    guard session != nil else { return }
    if let existing = try? await load(itemId: item.id),
      existing.state == .completed || existing.state == .downloading || existing.state == .queued
    {
      return
    }
    let now = Date()
    let record = DownloadSnapshot(
      itemId: item.id,
      state: .queued,
      bytesDownloaded: existingProgress(itemId: item.id, container: item.container),
      totalBytes: item.sizeBytes ?? 0,
      createdAt: now
    )
    try? await save(record)
    await emit()
    await pump()
  }

  public func pause(itemId: String) async {
    operations[itemId]?.cancel()
    if running[itemId] == nil, var record = try? await load(itemId: itemId) {
      record.state = .paused
      record.autoResume = false
      record.bytesDownloaded = mediaFileSize(itemId: itemId, container: record.mediaPath.map { ($0 as NSString).pathExtension })
      record.updatedAt = Date()
      try? await save(record)
      await emit()
    }
  }

  public func resume(itemId: String) async {
    guard var record = try? await load(itemId: itemId) else { return }
    guard record.state == .paused || record.state == .failed else { return }
    record.state = .queued
    record.error = nil
    record.updatedAt = Date()
    try? await save(record)
    await emit()
    await pump()
  }

  public func cancel(itemId: String) async {
    operations[itemId]?.cancel()
    running[itemId]?.cancel()
    running[itemId] = nil
    operations[itemId] = nil
    try? FileManager.default.removeItem(at: directory(for: itemId))
    try? await deleteRow(itemId: itemId)
    await emit()
  }

  public func delete(itemId: String) async {
    await cancel(itemId: itemId)
  }

  public func localMedia(itemId: String) async -> DownloadedMedia? {
    guard let record = try? await load(itemId: itemId), record.state == .completed else { return nil }
    let mediaURL = record.mediaPath.map { URL(fileURLWithPath: $0) }
      ?? mediaFileURL(itemId: itemId, container: nil)
    guard FileManager.default.fileExists(atPath: mediaURL.path) else { return nil }
    var subtitles: [Int: URL] = [:]
    for (index, path) in record.subtitlePaths {
      let url = URL(fileURLWithPath: path)
      if FileManager.default.fileExists(atPath: url.path) {
        subtitles[index] = url
      }
    }
    return DownloadedMedia(mediaURL: mediaURL, subtitleURLs: subtitles)
  }

  // MARK: Operation lifecycle

  private func pump() async {
    guard session != nil else { return }
    while running.count < maxConcurrent {
      guard let next = try? await nextQueued() else { return }
      guard running[next] == nil else { continue }
      guard let item = await resolveItem(next) else {
        if var record = try? await load(itemId: next) {
          record.state = .failed
          record.error = "Item is no longer in the library."
          try? await save(record)
          await emit()
        }
        continue
      }
      if var record = try? await load(itemId: next) {
        record.state = .downloading
        record.bytesDownloaded = existingProgress(itemId: next, container: item.container)
        record.totalBytes = item.sizeBytes ?? record.totalBytes
        record.updatedAt = Date()
        try? await save(record)
      }
      running[next] = Task { [weak self] in
        await self?.perform(item: item)
      }
      await emit()
    }
  }

  private func perform(item: MediaItem) async {
    defer {
      running[item.id] = nil
      operations[item.id] = nil
    }
    guard let session else { return }

    let directory = directory(for: item.id)
    let mediaURL = mediaFileURL(itemId: item.id, container: item.container)
    do {
      try FileManager.default.createDirectory(
        at: directory.appending(path: "subs"),
        withIntermediateDirectories: true
      )
      if !FileManager.default.fileExists(atPath: mediaURL.path) {
        FileManager.default.createFile(atPath: mediaURL.path, contents: nil)
      }
    } catch {
      await markFailed(item.id, message: "Could not create the download folder.")
      await emit()
      await pump()
      return
    }

    let expectedSize = item.sizeBytes
    if !hasEnoughFreeSpace(for: expectedSize ?? 0) {
      await markFailed(item.id, message: "Not enough free space.")
      await emit()
      await pump()
      return
    }

    var restartFromZero = false
    var stalls = 0
    repeat {
      if restartFromZero {
        try? FileManager.default.removeItem(at: mediaURL)
        FileManager.default.createFile(atPath: mediaURL.path, contents: nil)
      }
      let offset = restartFromZero ? 0 : fileSize(mediaURL)
      if !restartFromZero, let expectedSize, offset == expectedSize {
        await finishCompleted(item: item, session: session, mediaURL: mediaURL)
        await emit()
        await pump()
        return
      }
      let request = Endpoints.downloadRequest(session: session, itemId: item.id, existingBytes: offset)
      let operation = DownloadOperation(
        request: request,
        fileURL: mediaURL,
        startOffset: offset,
        expectedSize: expectedSize,
        watchThroughput: stalls < maxStallReconnects
      ) { [weak self] bytes, total in
        Task { await self?.progress(itemId: item.id, bytes: bytes, total: total) }
      }
      operations[item.id] = operation
      let outcome = await operation.run()
      operations[item.id] = nil

      switch outcome {
      case .rangeIgnored where !restartFromZero:
        restartFromZero = true
        continue
      case .stalled:
        stalls += 1
        continue
      case .completed:
        await finishCompleted(item: item, session: session, mediaURL: mediaURL)
        await emit()
        await pump()
        return
      case .paused(let bytes):
        await markPaused(item.id, bytes: bytes, error: nil, autoResume: false)
        await emit()
        await pump()
        return
      case .rangeIgnored:
        await markFailed(item.id, message: "The server could not resume this download.")
        await emit()
        await pump()
        return
      case .failed(let message, let retryable, let unauthorized):
        if retryable {
          await markPaused(
            item.id,
            bytes: fileSize(mediaURL),
            error: unauthorized ? "Sign in again to finish this download." : message,
            autoResume: true
          )
        } else {
          try? FileManager.default.removeItem(at: mediaURL)
          await markFailed(item.id, message: message)
        }
        await emit()
        await pump()
        return
      }
    } while true
  }

  private func finishCompleted(item: MediaItem, session: JellyfinSession, mediaURL: URL) async {
    let size = fileSize(mediaURL)
    guard Self.validateFileSize(size, expectedFromItem: item.sizeBytes) else {
      try? FileManager.default.removeItem(at: mediaURL)
      await markFailed(item.id, message: "The download was incomplete.")
      return
    }

    var subtitlePaths: [Int: String] = [:]
    let subsDirectory = directory(for: item.id).appending(path: "subs")
    for subtitle in item.externalSubtitles {
      guard let ext = subtitle.fileExtension else { continue }
      let destination = subsDirectory.appending(path: "\(subtitle.streamIndex).\(ext)")
      let request = Endpoints.subtitleRequest(
        session: session,
        itemId: item.id,
        mediaSourceId: item.mediaSourceId,
        streamIndex: subtitle.streamIndex,
        format: ext
      )
      do {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
        try data.write(to: destination, options: .atomic)
        subtitlePaths[subtitle.streamIndex] = destination.path
      } catch {
        print("[Starr] subtitle \(subtitle.streamIndex) failed: \(error.localizedDescription)")
      }
    }

    var record = (try? await load(itemId: item.id)) ?? DownloadSnapshot(itemId: item.id, state: .completed)
    record.state = .completed
    record.bytesDownloaded = size
    record.totalBytes = size
    record.mediaPath = mediaURL.path
    record.subtitlePaths = subtitlePaths
    record.error = nil
    record.updatedAt = Date()
    try? await save(record)
  }

  private func progress(itemId: String, bytes: Int64, total: Int64) async {
    guard var record = try? await load(itemId: itemId) else { return }
    record.bytesDownloaded = bytes
    if total > 0 { record.totalBytes = total }
    record.updatedAt = Date()
    try? await save(record)
    await emit()
  }

  private func markPaused(_ itemId: String, bytes: Int64, error: String?, autoResume: Bool) async {
    guard var record = try? await load(itemId: itemId) else { return }
    record.state = .paused
    record.bytesDownloaded = bytes
    record.error = error
    record.autoResume = autoResume
    record.updatedAt = Date()
    try? await save(record)
  }

  private func markFailed(_ itemId: String, message: String) async {
    guard var record = try? await load(itemId: itemId) else { return }
    record.state = .failed
    record.error = message
    record.updatedAt = Date()
    try? await save(record)
  }

  private func resolveItem(_ itemId: String) async -> MediaItem? {
    guard let libraryStore else { return nil }
    return try? await libraryStore.item(id: itemId)
  }

  // MARK: - Persistence

  private struct StoredDownload: Sendable {
    let itemId: String
    let state: String
    let bytesDownloaded: Int64
    let totalBytes: Int64
    let mediaPath: String?
    let subtitlePathsJSON: String?
    let error: String?
    let autoResume: Bool
    let createdAt: Double
    let updatedAt: Double
  }

  private func loadAll() async throws -> [DownloadSnapshot] {
    let decoder = decoder
    let rows = try await db.pool.read { database in
      try Row.fetchAll(database, sql: """
        SELECT itemId, state, bytesDownloaded, totalBytes, mediaPath, subtitlePathsJSON,
               error, autoResume, createdAt, updatedAt
        FROM download ORDER BY createdAt
        """).map { row in
        StoredDownload(
          itemId: row["itemId"] ?? "",
          state: row["state"] ?? "paused",
          bytesDownloaded: row["bytesDownloaded"] ?? 0,
          totalBytes: row["totalBytes"] ?? 0,
          mediaPath: row["mediaPath"],
          subtitlePathsJSON: row["subtitlePathsJSON"],
          error: row["error"],
          autoResume: row["autoResume"] ?? false,
          createdAt: row["createdAt"] ?? 0,
          updatedAt: row["updatedAt"] ?? 0
        )
      }
    }
    return rows.compactMap { Self.snapshot(from: $0, decoder: decoder) }
  }

  private func load(itemId: String) async throws -> DownloadSnapshot? {
    let decoder = decoder
    let row = try await db.pool.read { database in
      try Row.fetchOne(
        database,
        sql: """
          SELECT itemId, state, bytesDownloaded, totalBytes, mediaPath, subtitlePathsJSON,
                 error, autoResume, createdAt, updatedAt
          FROM download WHERE itemId = ?
          """,
        arguments: [itemId]
      ).map { row in
        StoredDownload(
          itemId: row["itemId"] ?? "",
          state: row["state"] ?? "paused",
          bytesDownloaded: row["bytesDownloaded"] ?? 0,
          totalBytes: row["totalBytes"] ?? 0,
          mediaPath: row["mediaPath"],
          subtitlePathsJSON: row["subtitlePathsJSON"],
          error: row["error"],
          autoResume: row["autoResume"] ?? false,
          createdAt: row["createdAt"] ?? 0,
          updatedAt: row["updatedAt"] ?? 0
        )
      }
    }
    return row.flatMap { Self.snapshot(from: $0, decoder: decoder) }
  }

  private nonisolated static func snapshot(
    from row: StoredDownload,
    decoder: JSONDecoder
  ) -> DownloadSnapshot? {
    guard let state = DownloadState(rawValue: row.state) else { return nil }
    let subtitles: [Int: String]
    if let json = row.subtitlePathsJSON, let data = json.data(using: .utf8) {
      subtitles = (try? decoder.decode([Int: String].self, from: data)) ?? [:]
    } else {
      subtitles = [:]
    }
    return DownloadSnapshot(
      itemId: row.itemId,
      state: state,
      bytesDownloaded: row.bytesDownloaded,
      totalBytes: row.totalBytes,
      mediaPath: row.mediaPath,
      subtitlePaths: subtitles,
      error: row.error,
      autoResume: row.autoResume,
      createdAt: Date(timeIntervalSince1970: row.createdAt),
      updatedAt: Date(timeIntervalSince1970: row.updatedAt)
    )
  }

  func save(_ record: DownloadSnapshot) async throws {
    let encoder = encoder
    let subtitlesJSON = (try? encoder.encode(record.subtitlePaths))
      .flatMap { String(data: $0, encoding: .utf8) }
    try await db.pool.write { database in
      try database.execute(
        sql: """
          INSERT INTO download (
            itemId, state, bytesDownloaded, totalBytes, mediaPath,
            subtitlePathsJSON, error, autoResume, createdAt, updatedAt
          ) VALUES (?,?,?,?,?,?,?,?,?,?)
          ON CONFLICT(itemId) DO UPDATE SET
            state=excluded.state,
            bytesDownloaded=excluded.bytesDownloaded,
            totalBytes=excluded.totalBytes,
            mediaPath=excluded.mediaPath,
            subtitlePathsJSON=excluded.subtitlePathsJSON,
            error=excluded.error,
            autoResume=excluded.autoResume,
            updatedAt=excluded.updatedAt
          """,
        arguments: [
          record.itemId,
          record.state.rawValue,
          record.bytesDownloaded,
          record.totalBytes,
          record.mediaPath,
          subtitlesJSON,
          record.error,
          record.autoResume,
          record.createdAt.timeIntervalSince1970,
          record.updatedAt.timeIntervalSince1970,
        ]
      )
    }
  }

  private func deleteRow(itemId: String) async throws {
    try await db.pool.write { database in
      try database.execute(sql: "DELETE FROM download WHERE itemId = ?", arguments: [itemId])
    }
  }

  private func nextQueued() async throws -> String? {
    try await db.pool.read { database in
      try String.fetchOne(
        database,
        sql: "SELECT itemId FROM download WHERE state = 'queued' ORDER BY createdAt LIMIT 1"
      )
    }
  }

  private func emit() async {
    let snapshots = (try? await loadAll()) ?? []
    updateContinuation?.yield(snapshots)
  }

  // MARK: - Paths

  public nonisolated static func downloadsDirectory() -> URL {
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    return support.appending(path: "Starr/Downloads")
  }

  nonisolated func directory(for itemId: String) -> URL {
    baseDirectory.appending(path: itemId)
  }

  nonisolated func mediaFileURL(itemId: String, container: String?) -> URL {
    directory(for: itemId).appending(path: "media.\(Self.fileExtension(for: container))")
  }

  nonisolated static func fileExtension(for container: String?) -> String {
    guard let container = container?.lowercased(), !container.isEmpty else { return "mp4" }
    let token = container.split(separator: ",").first.map(String.init) ?? container
    switch token {
    case "mp4", "m4v", "mov": return "mp4"
    case "mkv": return "mkv"
    case "webm": return "webm"
    default: return "mp4"
    }
  }

  public nonisolated static func subtitleDestination(
    itemId: String,
    streamIndex: Int,
    fileExtension: String
  ) -> URL {
    downloadsDirectory()
      .appending(path: itemId)
      .appending(path: "subs")
      .appending(path: "\(streamIndex).\(fileExtension)")
  }

  nonisolated func subtitleFileURL(itemId: String, streamIndex: Int, fileExtension: String) -> URL {
    directory(for: itemId)
      .appending(path: "subs")
      .appending(path: "\(streamIndex).\(fileExtension)")
  }

  nonisolated func existingProgress(itemId: String, container: String?) -> Int64 {
    fileSize(mediaFileURL(itemId: itemId, container: container))
  }

  nonisolated func mediaFileSize(itemId: String, container: String?) -> Int64 {
    let url = mediaFileURL(itemId: itemId, container: container)
    if FileManager.default.fileExists(atPath: url.path) {
      return fileSize(url)
    }
    // Fall back to whichever media file exists in the item directory.
    guard
      let files = try? FileManager.default.contentsOfDirectory(
        at: directory(for: itemId),
        includingPropertiesForKeys: nil
      ),
      let media = files.first(where: { $0.lastPathComponent.hasPrefix("media.") })
    else { return 0 }
    return fileSize(media)
  }

  nonisolated func fileSize(_ url: URL) -> Int64 {
    guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
      let size = attributes[.size] as? NSNumber
    else { return 0 }
    return size.int64Value
  }

  nonisolated func hasEnoughFreeSpace(for expectedBytes: Int64) -> Bool {
    let directory = baseDirectory
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    guard
      let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
      let capacity = values.volumeAvailableCapacityForImportantUsage
    else { return true }
    return capacity > expectedBytes + 1_073_741_824
  }

  // MARK: - Validation

  public nonisolated static func validateFileSize(
    _ actual: Int64,
    expectedFromItem: Int64?
  ) -> Bool {
    guard let expected = expectedFromItem, expected > 0 else { return actual > 0 }
    return actual == expected
  }

  public nonisolated static func parseContentRange(_ value: String?) -> ContentRange? {
    guard let value else { return nil }
    let trimmed = value.trimmingCharacters(in: .whitespaces)
    guard trimmed.lowercased().hasPrefix("bytes ") else { return nil }
    let body = trimmed.dropFirst("bytes ".count)
    let parts = body.split(separator: "/", maxSplits: 2, omittingEmptySubsequences: false)
    guard parts.count == 2 else { return nil }
    let rangePart = parts[0].split(separator: "-", maxSplits: 2, omittingEmptySubsequences: false)
    guard rangePart.count == 2, let start = Int64(rangePart[0]), let end = Int64(rangePart[1]) else {
      return nil
    }
    let total = parts[1] == "*" ? nil : Int64(parts[1])
    if parts[1] != "*", total == nil { return nil }
    return ContentRange(start: start, end: end, total: total)
  }
}

// MARK: - Operation

/// Reports a stalled connection when too little data arrives in a window,
/// which is what a wedged TCP stream looks like: alive, but a trickle.
struct ThroughputWatchdog: Sendable {
  let minimumBytesPerSecond: Int64
  let window: TimeInterval
  private var windowStart: Date
  private var windowBytes: Int64

  init(minimumBytesPerSecond: Int64, window: TimeInterval, startedAt: Date = Date()) {
    self.minimumBytesPerSecond = minimumBytesPerSecond
    self.window = window
    self.windowStart = startedAt
    self.windowBytes = 0
  }

  /// `true` when a full window elapsed with an average below the floor.
  mutating func shouldReconnect(received: Int64, now: Date) -> Bool {
    let elapsed = now.timeIntervalSince(windowStart)
    guard elapsed >= window else { return false }
    let bytesInWindow = max(0, received - windowBytes)
    windowBytes = received
    windowStart = now
    return Double(bytesInWindow) / elapsed < Double(minimumBytesPerSecond)
  }
}

final class DownloadOperation: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  enum Outcome: Sendable {
    case completed
    case paused(bytes: Int64)
    case rangeIgnored
    case stalled
    case failed(message: String, retryable: Bool, unauthorized: Bool)
  }

  /// A connection averaging less than this over ``watchdogWindow`` is treated
  /// as stalled; the manager then reconnects with a Range request.
  static let watchdogMinimumBytesPerSecond: Int64 = 1_048_576
  static let watchdogWindow: TimeInterval = 20

  private let request: URLRequest
  private let fileURL: URL
  private let startOffset: Int64
  private let expectedSize: Int64?
  private let watchThroughput: Bool
  private let onProgress: @Sendable (Int64, Int64) -> Void

  private var session: URLSession!
  private let delegateQueue = OperationQueue()
  private let watchdogQueue = DispatchQueue(label: "in.melv.starr.download.watchdog")
  private let lock = NSLock()
  private var continuation: CheckedContinuation<Outcome, Never>?
  private var finished = false
  private var cancelled = false
  private var fileHandle: FileHandle?
  private var received: Int64 = 0
  private var expectedTotal: Int64 = 0
  private var lastProgress = Date.distantPast
  private var throughput: ThroughputWatchdog?
  private var watchdog: DispatchSourceTimer?

  init(
    request: URLRequest,
    fileURL: URL,
    startOffset: Int64,
    expectedSize: Int64?,
    watchThroughput: Bool,
    onProgress: @escaping @Sendable (Int64, Int64) -> Void
  ) {
    self.request = request
    self.fileURL = fileURL
    self.startOffset = startOffset
    self.expectedSize = expectedSize
    self.watchThroughput = watchThroughput
    self.onProgress = onProgress
    super.init()

    delegateQueue.maxConcurrentOperationCount = 1
    delegateQueue.name = "in.melv.starr.download"
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 30
    configuration.timeoutIntervalForResource = 3600
    session = URLSession(configuration: configuration, delegate: self, delegateQueue: delegateQueue)
  }

  deinit {
    watchdog?.cancel()
    session?.invalidateAndCancel()
  }

  func run() async -> Outcome {
    await withCheckedContinuation { continuation in
      lock.lock()
      self.continuation = continuation
      lock.unlock()

      do {
        if !FileManager.default.fileExists(atPath: fileURL.path) {
          FileManager.default.createFile(atPath: fileURL.path, contents: nil)
        }
        let handle = try FileHandle(forWritingTo: fileURL)
        try handle.seekToEnd()
        fileHandle = handle
      } catch {
        finish(.failed(message: "Could not open the download file.", retryable: false, unauthorized: false))
        return
      }
      session.dataTask(with: request).resume()
      startWatchdog()
    }
  }

  func cancel() {
    lock.lock()
    if finished {
      lock.unlock()
      return
    }
    cancelled = true
    let bytes = startOffset + received
    lock.unlock()
    finish(.paused(bytes: bytes))
  }

  private func finish(_ outcome: Outcome) {
    lock.lock()
    if finished {
      lock.unlock()
      return
    }
    finished = true
    let continuation = self.continuation
    self.continuation = nil
    let handle = fileHandle
    fileHandle = nil
    let timer = watchdog
    watchdog = nil
    lock.unlock()

    try? handle?.close()
    timer?.cancel()
    session.invalidateAndCancel()
    continuation?.resume(returning: outcome)
  }

  private func currentBytes() -> Int64 {
    startOffset + received
  }

  // MARK: Throughput watchdog

  private func startWatchdog() {
    guard watchThroughput else { return }
    throughput = ThroughputWatchdog(
      minimumBytesPerSecond: Self.watchdogMinimumBytesPerSecond,
      window: Self.watchdogWindow
    )
    let timer = DispatchSource.makeTimerSource(queue: watchdogQueue)
    timer.schedule(deadline: .now() + Self.watchdogWindow, repeating: 1)
    timer.setEventHandler { [weak self] in self?.checkThroughput() }
    lock.lock()
    if finished {
      lock.unlock()
      timer.cancel()
      return
    }
    watchdog = timer
    lock.unlock()
    timer.resume()
  }

  private func checkThroughput() {
    lock.lock()
    let active = !finished && !cancelled
    let bytes = received
    lock.unlock()
    guard active, let current = throughput else { return }
    var state = current
    let stalled = state.shouldReconnect(received: bytes, now: Date())
    throughput = state
    if stalled {
      finish(.stalled)
    }
  }

  // MARK: URLSessionDataDelegate

  func urlSession(
    _ session: URLSession,
    dataTask: URLSessionDataTask,
    didReceive response: URLResponse,
    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
  ) {
    guard let http = response as? HTTPURLResponse else {
      finish(.failed(message: "Unexpected server response.", retryable: true, unauthorized: false))
      completionHandler(.cancel)
      return
    }

    switch http.statusCode {
    case 200:
      if startOffset > 0 {
        finish(.rangeIgnored)
        completionHandler(.cancel)
        return
      }
      lock.lock()
      expectedTotal = http.expectedContentLength > 0 ? http.expectedContentLength : 0
      lock.unlock()
      completionHandler(.allow)
    case 206:
      guard let range = DownloadManager.parseContentRange(http.value(forHTTPHeaderField: "Content-Range")),
        range.start == startOffset
      else {
        finish(.failed(message: "The server sent an unexpected range.", retryable: true, unauthorized: false))
        completionHandler(.cancel)
        return
      }
      lock.lock()
      if let total = range.total {
        expectedTotal = total
      } else if http.expectedContentLength > 0 {
        expectedTotal = startOffset + http.expectedContentLength
      }
      lock.unlock()
      completionHandler(.allow)
    case 401, 403:
      finish(.failed(message: "Sign in again.", retryable: true, unauthorized: true))
      completionHandler(.cancel)
    case 404:
      finish(.failed(message: "Not found on the server.", retryable: false, unauthorized: false))
      completionHandler(.cancel)
    case 500...599:
      finish(.failed(message: "Server error \(http.statusCode).", retryable: true, unauthorized: false))
      completionHandler(.cancel)
    default:
      finish(.failed(message: "HTTP \(http.statusCode).", retryable: false, unauthorized: false))
      completionHandler(.cancel)
    }
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    lock.lock()
    if cancelled || finished {
      lock.unlock()
      return
    }
    received += Int64(data.count)
    let bytes = currentBytes()
    let shouldReport = Date().timeIntervalSince(lastProgress) >= 1
    if shouldReport { lastProgress = Date() }
    let handle = fileHandle
    let total = expectedTotal
    lock.unlock()

    if let handle {
      try? handle.write(contentsOf: data)
    }
    if shouldReport {
      onProgress(bytes, total)
    }
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    lock.lock()
    let wasCancelled = cancelled
    let totalExpected = expectedTotal
    lock.unlock()

    if wasCancelled {
      finish(.paused(bytes: currentBytes()))
      return
    }

    if let error {
      let retryable = (error as? URLError) != nil
      finish(.failed(message: error.localizedDescription, retryable: retryable, unauthorized: false))
      return
    }

    let size = fileSize()
    if totalExpected > 0, size != totalExpected {
      finish(.failed(message: "The download was incomplete.", retryable: true, unauthorized: false))
      return
    }
    if let expectedSize, expectedSize > 0, size != expectedSize {
      finish(.failed(message: "The download was incomplete.", retryable: true, unauthorized: false))
      return
    }
    finish(.completed)
  }

  private func fileSize() -> Int64 {
    guard let attributes = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
      let size = attributes[.size] as? NSNumber
    else { return 0 }
    return size.int64Value
  }
}
