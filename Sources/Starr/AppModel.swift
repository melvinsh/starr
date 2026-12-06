import AetherEngine
import AppKit
import Network
import StarrCore
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
  enum Phase: Equatable {
    case booting
    case loggedOut
    case loggedIn
  }

  @Published private(set) var phase: Phase = .booting
  @Published var isLoggingIn = false
  @Published var loginError: String?
  @Published var isOnline = true
  @Published var pathOnline = true
  @Published var pendingCount = 0
  @Published var library: LibrarySnapshot?
  @Published var selectedItem: MediaItem?
  @Published private(set) var playerVisible = false
  @Published var isSyncing = false
  @Published private(set) var syncedAt: Date?

  let engine: AetherEngine?
  let startupError: String?

  let client = JellyfinClient()
  let sessionStore = SessionStore()
  let imageCache = ImageCache()
  let libraryService = LibraryService()
  let db: StarrDatabase?
  let libraryStore: LibraryStore?
  let downloadManager: DownloadManager?
  private(set) var progressSync: ProgressSync?
  private(set) var playback: PlaybackController?
  private(set) var music: MusicPlayer?

  @Published var downloads: [DownloadSnapshot] = []

  private(set) var session: JellyfinSession?
  private var didBoot = false
  private var observingDownloads = false
  private var outboxBackoffStep = 0
  private var outboxRetryAt: Date?
  private var outboxTimer: Task<Void, Never>?
  private var observers: [NSObjectProtocol] = []
  private var pathMonitor: NWPathMonitor?
  private var spaceKeyMonitor: Any?

  init() {
    var engineError: String?
    do {
      let created = try AetherEngine()
      created.maximumSubtitleOffsetSeconds = 0
      engine = created
    } catch {
      engine = nil
      engineError = error.localizedDescription
    }

    var databaseError: String?
    var database: StarrDatabase?
    var store: LibraryStore?
    do {
      let opened = try StarrDatabase(url: StarrDatabase.defaultURL())
      database = opened
      store = LibraryStore(db: opened)
    } catch {
      databaseError = "Could not open the library database: \(error.localizedDescription)"
    }
    db = database
    libraryStore = store
    downloadManager = database.map { DownloadManager(db: $0, libraryStore: store) }

    let errors = [engineError, databaseError].compactMap { $0 }
    startupError = errors.isEmpty ? nil : errors.joined(separator: "\n")

    let sync = database.flatMap { database in
      store.map { ProgressSync(db: database, store: $0, api: client) }
    }
    progressSync = sync

    if let engine, let store, let sync {
      playback = PlaybackController(
        engine: engine,
        api: client,
        libraryStore: store,
        downloadManager: downloadManager,
        progressSync: sync,
        db: database
      )
    } else {
      playback = nil
    }
    music = engine.map { MusicPlayer(engine: $0, downloadManager: downloadManager) }

    wirePlayback()
    installSpaceKeyMonitor()
  }

  private func wirePlayback() {
    playback?.onProgressChanged = { [weak self] in
      guard let self else { return }
      Task { await self.loadCachedLibrary() }
    }
    playback?.onClosed = { [weak self] in
      self?.playerVisible = false
    }
    playback?.onNetworkStatus = { [weak self] online in
      self?.isOnline = online
    }
    playback?.onUnauthorized = { [weak self] in
      guard let self else { return }
      Task { await self.handleUnauthorized() }
    }
  }

  var userName: String {
    session?.userName ?? ""
  }

  // MARK: - Lifecycle

  func boot() async {
    guard !didBoot else { return }
    didBoot = true
    startPathMonitor()
    try? await downloadManager?.reconcileInterruptedDownloads()
    startDownloadObservation()
    startOutboxTimer()
    installObservers()

    if let stored = await sessionStore.load() {
      await adopt(stored)
      Task { await refreshLibrary() }
    } else {
      phase = .loggedOut
    }
  }

  func login(
    server: String,
    username: String,
    password: String,
    customHeaders: [String: String] = [:]
  ) async {
    guard !isLoggingIn else { return }
    isLoggingIn = true
    loginError = nil
    defer { isLoggingIn = false }

    do {
      guard let url = Endpoints.normalizeServerURL(server) else {
        throw JellyfinError.invalidURL
      }
      let deviceId = session?.deviceId ?? SessionStore.deviceId()
      let newSession = try await JellyfinClient.authenticate(
        serverURL: url,
        username: username,
        password: password,
        deviceId: deviceId,
        customHeaders: customHeaders
      )
      try await sessionStore.save(newSession)
      try? SessionStore.saveHeaderText(CustomHeaders.format(customHeaders))
      UserDefaults.standard.set(url.absoluteString, forKey: "lastServerURL")
      UserDefaults.standard.set(username, forKey: "lastUsername")
      await adopt(newSession)
      Task { await refreshLibrary() }
    } catch {
      loginError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
  }

  func signOut() async {
    playback?.close()
    await client.clearSession()
    await downloadManager?.configure(session: nil)
    await sessionStore.clear()
    session = nil
    loginError = nil
    selectedItem = nil
    phase = .loggedOut
  }

  /// A 401 from any API call: drop credentials, keep cached data and downloads.
  func handleUnauthorized() async {
    playback?.close()
    await client.clearSession()
    await downloadManager?.configure(session: nil)
    await sessionStore.clear()
    session = nil
    selectedItem = nil
    loginError = "Your Jellyfin session expired; sign in again."
    phase = .loggedOut
  }

  private func adopt(_ newSession: JellyfinSession) async {
    session = newSession
    await client.setSession(newSession)
    await imageCache.configure(
      baseURL: newSession.serverURL,
      token: newSession.token,
      deviceId: newSession.deviceId,
      customHeaders: newSession.customHeaders
    )
    if !newSession.customHeaders.isEmpty {
      try? SessionStore.saveHeaderText(CustomHeaders.format(newSession.customHeaders))
    }
    await downloadManager?.configure(session: newSession)
    phase = .loggedIn
    await loadCachedLibrary()
  }

  // MARK: - Library

  func loadCachedLibrary() async {
    guard let libraryStore else { return }
    library = try? await libraryStore.snapshot()
    pendingCount = (try? await libraryStore.pendingCount()) ?? 0
  }

  func refreshLibrary() async {
    guard let libraryStore, session != nil, !isSyncing else { return }
    isSyncing = true
    defer { isSyncing = false }

    do {
      _ = try await libraryService.syncAll(api: client, store: libraryStore)
      isOnline = true
      syncedAt = Date()
      await loadCachedLibrary()
      await downloadManager?.serverBecameReachable()
      await flushOutbox()
    } catch let error as JellyfinError {
      if case .unauthorized = error {
        await handleUnauthorized()
      } else {
        isOnline = false
      }
    } catch {
      isOnline = false
    }
  }

  func openDetail(_ item: MediaItem) {
    selectedItem = item
  }

  /// Mark a movie or episode finished. It leaves Continue Watching and the outbox tells Jellyfin.
  func markSeen(_ item: MediaItem) {
    guard item.type == .movie || item.type == .episode, !item.userData.played, let libraryStore else { return }
    let position = item.runtimeTicks ?? item.userData.positionTicks
    Task {
      try? await libraryStore.markPlayback(itemId: item.id, positionTicks: position, played: true)
      await loadCachedLibrary()
      await flushOutbox()
    }
  }

  /// Clear played state and the resume point, and tell Jellyfin.
  func markUnseen(_ item: MediaItem) {
    guard item.type == .movie || item.type == .episode, item.userData.played, let libraryStore else { return }
    Task {
      try? await libraryStore.markPlayback(itemId: item.id, positionTicks: 0, played: false)
      await loadCachedLibrary()
      await flushOutbox()
    }
  }

  func closeDetail() {
    selectedItem = nil
    Task { await loadCachedLibrary() }
  }

  // MARK: - Playback

  func play(_ item: MediaItem, resume: Bool = true) {
    guard let playback, let session else { return }
    music?.stop()
    selectedItem = nil
    playback.start(item: item, session: session, resume: resume)
    playerVisible = true
  }

  func playMusic(tracks: [MediaItem], startingAt: Int = 0, shuffled: Bool = false) {
    guard let music, let session, !tracks.isEmpty else { return }
    let start = tracks.indices.contains(startingAt) ? startingAt : 0
    if let current = music.current?.id, tracks[start].id == current, !shuffled {
      music.togglePlayPause()
      return
    }
    music.stop()
    playback?.close()
    playerVisible = false
    music.play(
      tracks: tracks,
      startingAt: start,
      session: session,
      shuffled: shuffled,
      isOnline: { [weak self] in self?.isOnline ?? false }
    )
  }

  /// Start a downloaded row with the right player: tracks join the album queue, video opens the player.
  func playDownload(_ item: MediaItem) {
    guard item.type == .audio else {
      play(item)
      return
    }
    let tracks = item.albumId.flatMap { library?.tracksByAlbum[$0] } ?? [item]
    let index = tracks.firstIndex { $0.id == item.id } ?? 0
    playMusic(tracks: tracks, startingAt: index)
  }

  // MARK: - Global playback key

  /// Space pauses or resumes music from anywhere in the window. The video player owns its own
  /// space key, and text fields keep their keystrokes.
  private func installSpaceKeyMonitor() {
    guard spaceKeyMonitor == nil else { return }
    spaceKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      guard let self else { return event }
      let handled = MainActor.assumeIsolated {
        self.handleSpaceKey(event)
      }
      return handled ? nil : event
    }
  }

  private func handleSpaceKey(_ event: NSEvent) -> Bool {
    guard event.keyCode == 49 else { return false }
    guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
    guard !isTextInputFocused else { return false }
    guard !playerVisible, let music, music.current != nil else { return false }
    if !event.isARepeat {
      music.togglePlayPause()
    }
    return true
  }

  private var isTextInputFocused: Bool {
    guard let responder = NSApp.keyWindow?.firstResponder else { return false }
    if responder is NSTextView { return true }
    if let field = responder as? NSTextField, field.isEditable { return true }
    return false
  }

  // MARK: - Outbox

  func flushOutbox() async {
    guard let progressSync, session != nil, isOnline else { return }
    if let retryAt = outboxRetryAt, Date() < retryAt { return }

    let result = await progressSync.flushIfNeeded()
    switch result {
    case .success:
      outboxBackoffStep = 0
      outboxRetryAt = nil
      await loadCachedLibrary()
    case .unauthorized:
      await handleUnauthorized()
    case .failed:
      let delays: [TimeInterval] = [5, 15, 30, 60]
      let delay = delays[min(outboxBackoffStep, delays.count - 1)]
      outboxBackoffStep += 1
      outboxRetryAt = Date().addingTimeInterval(delay)
    }
  }

  private func startOutboxTimer() {
    guard outboxTimer == nil else { return }
    outboxTimer = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(30))
        guard let self else { return }
        if self.pendingCount > 0 && self.isOnline {
          await self.flushOutbox()
        }
      }
    }
  }

  private func installObservers() {
    guard observers.isEmpty else { return }
    let center = NotificationCenter.default
    observers.append(
      center.addObserver(
        forName: NSApplication.didBecomeActiveNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        Task { @MainActor in
          guard let self, self.pendingCount > 0 else { return }
          await self.flushOutbox()
        }
      }
    )
    observers.append(
      center.addObserver(
        forName: NSApplication.willTerminateNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated {
          self?.playback?.persistForTermination()
        }
      }
    )
  }

  // MARK: - Downloads

  private func startDownloadObservation() {
    guard !observingDownloads, let downloadManager else { return }
    observingDownloads = true
    Task { [weak self] in
      for await snapshots in await downloadManager.updates() {
        guard let self else { return }
        self.downloads = snapshots
      }
    }
  }

  func downloadSnapshot(for itemId: String) -> DownloadSnapshot? {
    downloads.first { $0.itemId == itemId }
  }

  func enqueueDownload(_ item: MediaItem) {
    Task { await downloadManager?.enqueue(item: item) }
  }

  /// A movie, every episode of a show or season, or every track of an album.
  func download(_ item: MediaItem) {
    for piece in downloadables(for: item) {
      enqueueDownload(piece)
    }
  }

  func isFullyDownloaded(_ item: MediaItem) -> Bool {
    let pieces = downloadables(for: item)
    guard !pieces.isEmpty else { return false }
    return pieces.allSatisfy { downloadSnapshot(for: $0.id)?.state == .completed }
  }

  func hasDownload(_ item: MediaItem) -> Bool {
    downloadables(for: item).contains { downloadSnapshot(for: $0.id) != nil }
  }

  /// Delete every offline copy for a movie, episode, show, or album.
  func removeDownload(_ item: MediaItem) {
    for piece in downloadables(for: item) where downloadSnapshot(for: piece.id) != nil {
      deleteDownload(piece.id)
    }
  }

  private func downloadables(for item: MediaItem) -> [MediaItem] {
    switch item.type {
    case .movie, .episode, .audio:
      return [item]
    case .series:
      let seasons = library?.seasonsBySeries[item.id] ?? []
      return seasons.flatMap { library?.episodesBySeason[$0.id] ?? [] }
    case .musicAlbum:
      return library?.tracksByAlbum[item.id] ?? []
    case .season:
      return library?.episodesBySeason[item.id] ?? []
    }
  }

  func pauseDownload(_ itemId: String) {
    Task { await downloadManager?.pause(itemId: itemId) }
  }

  func resumeDownload(_ itemId: String) {
    Task { await downloadManager?.resume(itemId: itemId) }
  }

  func deleteDownload(_ itemId: String) {
    Task { await downloadManager?.delete(itemId: itemId) }
  }

  func pauseDownloads(_ itemIds: [String]) {
    Task {
      for itemId in itemIds {
        await downloadManager?.pause(itemId: itemId)
      }
    }
  }

  func resumeDownloads(_ itemIds: [String]) {
    Task {
      for itemId in itemIds {
        await downloadManager?.resume(itemId: itemId)
      }
    }
  }

  func deleteDownloads(_ itemIds: [String]) {
    Task {
      for itemId in itemIds {
        await downloadManager?.delete(itemId: itemId)
      }
    }
  }

  // MARK: - Reachability

  private func startPathMonitor() {
    guard pathMonitor == nil else { return }
    let monitor = NWPathMonitor()
    monitor.pathUpdateHandler = { [weak self] path in
      Task { @MainActor [weak self] in
        guard let self else { return }
        if path.status == .satisfied {
          self.pathOnline = true
          await self.refreshLibrary()
        } else {
          self.pathOnline = false
          self.isOnline = false
        }
      }
    }
    monitor.start(queue: DispatchQueue(label: "in.melv.starr.path"))
    pathMonitor = monitor
  }
}
