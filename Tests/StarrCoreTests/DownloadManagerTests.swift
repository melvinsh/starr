import Foundation
import Testing
@testable import StarrCore

struct DownloadManagerTests {
  private func makeManager() throws -> (DownloadManager, StarrDatabase, URL) {
    let root = FileManager.default.temporaryDirectory
      .appending(path: "starr-download-test-\(UUID().uuidString)")
    let dbURL = root.appending(path: "test.sqlite")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let db = try StarrDatabase(url: dbURL)
    let manager = DownloadManager(
      db: db,
      libraryStore: nil,
      downloadsDirectory: root.appending(path: "Downloads")
    )
    return (manager, db, root)
  }

  // MARK: - Content-Range

  @Test func parsesContentRange() {
    let range = DownloadManager.parseContentRange("bytes 123-456/1000")
    #expect(range == ContentRange(start: 123, end: 456, total: 1000))

    let open = DownloadManager.parseContentRange("bytes 0-99/*")
    #expect(open == ContentRange(start: 0, end: 99, total: nil))

    #expect(DownloadManager.parseContentRange(nil) == nil)
    #expect(DownloadManager.parseContentRange("items 0-1/2") == nil)
    #expect(DownloadManager.parseContentRange("bytes nope/2") == nil)
    #expect(DownloadManager.parseContentRange("bytes 1-2/unknown") == nil)
  }

  // MARK: - Throughput watchdog

  @Test func watchdogFlagsSlowWindow() {
    let start = Date(timeIntervalSince1970: 1_000)
    var watchdog = ThroughputWatchdog(minimumBytesPerSecond: 1_000_000, window: 20, startedAt: start)

    let early = watchdog.shouldReconnect(received: 19_000_000, now: start.addingTimeInterval(10))
    #expect(!early)

    let slow = watchdog.shouldReconnect(received: 19_000_000, now: start.addingTimeInterval(20))
    #expect(slow)

    let notElapsed = watchdog.shouldReconnect(received: 50_000_000, now: start.addingTimeInterval(30))
    #expect(!notElapsed)

    let healthy = watchdog.shouldReconnect(received: 90_000_000, now: start.addingTimeInterval(40))
    #expect(!healthy)
  }

  // MARK: - Resume from the file on disk

  @Test func resumeUsesOnDiskSize() async throws {
    let (manager, _, root) = try makeManager()
    defer { try? FileManager.default.removeItem(at: root) }

    let mediaURL = manager.mediaFileURL(itemId: "item1", container: "mkv")
    try FileManager.default.createDirectory(
      at: mediaURL.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try Data(count: 1234).write(to: mediaURL)

    #expect(manager.existingProgress(itemId: "item1", container: "mkv") == 1234)
    #expect(manager.mediaFileURL(itemId: "item1", container: "mkv").lastPathComponent == "media.mkv")
    #expect(manager.mediaFileURL(itemId: "item1", container: nil).lastPathComponent == "media.mp4")
    #expect(DownloadManager.fileExtension(for: "mov,mp4,m4a") == "mp4")
    #expect(DownloadManager.fileExtension(for: "webm") == "webm")
    #expect(DownloadManager.fileExtension(for: "something-else") == "mp4")
  }

  @Test func interruptedDownloadBecomesPausedWithDiskBytes() async throws {
    let (manager, _, root) = try makeManager()
    defer { try? FileManager.default.removeItem(at: root) }

    let mediaURL = manager.mediaFileURL(itemId: "item1", container: "mkv")
    try FileManager.default.createDirectory(
      at: mediaURL.deletingLastPathComponent(),
      withIntermediateDirectories: true
    )
    try Data(count: 500).write(to: mediaURL)

    try await manager.save(
      DownloadSnapshot(
        itemId: "item1",
        state: .downloading,
        bytesDownloaded: 0,
        totalBytes: 1000
      )
    )

    try await manager.reconcileInterruptedDownloads()
    let snapshots = await manager.snapshots()
    #expect(snapshots.count == 1)
    #expect(snapshots.first?.state == .paused)
    #expect(snapshots.first?.bytesDownloaded == 500)
    #expect(snapshots.first?.autoResume == true)
  }

  @Test func completedDownloadsSurviveReconciliation() async throws {
    let (manager, _, root) = try makeManager()
    defer { try? FileManager.default.removeItem(at: root) }

    try await manager.save(
      DownloadSnapshot(itemId: "item2", state: .completed, bytesDownloaded: 42, totalBytes: 42)
    )
    try await manager.reconcileInterruptedDownloads()
    let snapshots = await manager.snapshots()
    #expect(snapshots.first?.state == .completed)
    #expect(snapshots.first?.bytesDownloaded == 42)
    #expect(snapshots.first?.autoResume == false)
  }

  @Test func userPauseStaysPausedWhenServerReturns() async throws {
    let (manager, _, root) = try makeManager()
    defer { try? FileManager.default.removeItem(at: root) }

    try await manager.save(
      DownloadSnapshot(itemId: "user", state: .queued, bytesDownloaded: 10, totalBytes: 100, autoResume: true)
    )
    try await manager.save(
      DownloadSnapshot(itemId: "crash", state: .paused, bytesDownloaded: 10, totalBytes: 100, autoResume: true)
    )
    await manager.pause(itemId: "user")
    await manager.configure(
      session: JellyfinSession(
        serverURL: URL(string: "http://127.0.0.1:9")!,
        token: "t",
        userId: "u",
        userName: "n",
        deviceId: "d"
      )
    )
    await manager.serverBecameReachable()

    let snapshots = await manager.snapshots()
    let user = snapshots.first { $0.itemId == "user" }
    let crash = snapshots.first { $0.itemId == "crash" }
    #expect(user?.state == .paused)
    #expect(user?.autoResume == false)
    #expect(crash?.state == .failed)
    #expect(crash?.autoResume == true)
  }

  // MARK: - Validation

  @Test func validatesFinalSize() {
    #expect(DownloadManager.validateFileSize(200, expectedFromItem: 200))
    #expect(!DownloadManager.validateFileSize(199, expectedFromItem: 200))
    #expect(!DownloadManager.validateFileSize(0, expectedFromItem: nil))
    #expect(DownloadManager.validateFileSize(1, expectedFromItem: nil))
    #expect(DownloadManager.validateFileSize(10, expectedFromItem: 0))
  }

  // MARK: - Subtitle paths

  @Test func subtitlePathsUseStreamIndexAndExtension() async throws {
    let (manager, _, root) = try makeManager()
    defer { try? FileManager.default.removeItem(at: root) }

    let srt = manager.subtitleFileURL(itemId: "abc", streamIndex: 0, fileExtension: "srt")
    #expect(srt.lastPathComponent == "0.srt")
    #expect(srt.deletingLastPathComponent().lastPathComponent == "subs")
    #expect(srt.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == "abc")

    let ass = manager.subtitleFileURL(itemId: "abc", streamIndex: 3, fileExtension: "ass")
    #expect(ass.lastPathComponent == "3.ass")
  }
}
