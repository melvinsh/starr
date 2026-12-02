import AetherEngine
import Combine
import Foundation
import StarrCore

@MainActor
final class PlaybackController: ObservableObject {
  let engine: AetherEngine
  let api: JellyfinClient
  let libraryStore: LibraryStore
  let downloadManager: DownloadManager?
  let progressSync: ProgressSync?
  let db: StarrDatabase?

  @Published private(set) var presentedItem: MediaItem?
  @Published var loadError: String?
  @Published private(set) var isLocalPlayback = false

  var onProgressChanged: (@MainActor () -> Void)?
  var onNetworkStatus: (@MainActor (Bool) -> Void)?
  var onUnauthorized: (@MainActor () -> Void)?

  private var playSessionId: String?
  private var reportingTask: Task<Void, Never>?
  private var loadTask: Task<Void, Never>?
  private var durationTicks: Int64 = 0
  private var reportBackoffUntil: Date?
  private var cancellables: Set<AnyCancellable> = []
  private var isPersisting = false

  init(
    engine: AetherEngine,
    api: JellyfinClient,
    libraryStore: LibraryStore,
    downloadManager: DownloadManager?,
    progressSync: ProgressSync?,
    db: StarrDatabase?
  ) {
    self.engine = engine
    self.api = api
    self.libraryStore = libraryStore
    self.downloadManager = downloadManager
    self.progressSync = progressSync
    self.db = db
    observeEngine()
  }

  // MARK: - Start

  func start(item: MediaItem, session: JellyfinSession, resume: Bool) {
    loadTask?.cancel()
    reportingTask?.cancel()
    reportingTask = nil
    engine.stop()

    presentedItem = item
    loadError = nil
    durationTicks = item.runtimeTicks ?? 0
    playSessionId = nil
    reportBackoffUntil = nil
    isLocalPlayback = false

    loadTask = Task { [weak self] in
      guard let self else { return }
      await self.beginLoad(item: item, session: session, resume: resume)
    }
  }

  private func beginLoad(item: MediaItem, session: JellyfinSession, resume: Bool) async {
    let fresh = (try? await libraryStore.item(id: item.id)) ?? item
    if let runtime = fresh.runtimeTicks, runtime > 0 {
      durationTicks = runtime
    }

    let startSeconds = PlaybackRules.startPositionSeconds(
      positionTicks: fresh.userData.positionTicks,
      durationTicks: durationTicks > 0 ? durationTicks : nil,
      played: fresh.userData.played,
      resume: resume
    )
    guard !Task.isCancelled else { return }

    let local = await downloadManager?.localMedia(itemId: item.id)
    let url: URL
    var headers: [String: String] = [:]
    if let local {
      url = local.mediaURL
      isLocalPlayback = true
    } else {
      url = Endpoints.streamURL(
        baseURL: session.serverURL,
        itemId: item.id,
        mediaSourceId: item.mediaSourceId
      )
      headers["Authorization"] = Endpoints.authHeader(session: session)
      isLocalPlayback = false
    }

    let subtitles = await prepareSubtitles(item: fresh, session: session, local: local)
    guard !Task.isCancelled else { return }

    let options = LoadOptions(
      httpHeaders: headers,
      preferredAudioLanguages: [],
      preferredSubtitleLanguages: [],
      externalSubtitles: subtitles
    )

    do {
      try await engine.load(
        url: url,
        startPosition: startSeconds > 0 ? startSeconds : nil,
        options: options
      )
    } catch is CancellationError {
      return
    } catch {
      if Task.isCancelled { return }
      loadError = engine.errorInfo?.message
        ?? (error as? LocalizedError)?.errorDescription
        ?? error.localizedDescription
      return
    }

    guard !Task.isCancelled, presentedItem?.id == item.id else { return }
    playSessionId = UUID().uuidString
    await reportStart(positionTicks: Ticks.FromSeconds(startSeconds))
    startReporting()
  }

  private func prepareSubtitles(
    item: MediaItem,
    session: JellyfinSession,
    local: DownloadedMedia?
  ) async -> [ExternalSubtitleTrack] {
    var tracks: [ExternalSubtitleTrack] = []
    let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    let cacheDirectory = caches.appending(path: "Starr/Subtitles/\(item.id)")
    try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)

    for reference in item.externalSubtitles {
      guard let ext = reference.fileExtension else { continue }
      var url = local?.subtitleURLs[reference.streamIndex]
      if url == nil || !FileManager.default.fileExists(atPath: url!.path) {
        let cached = cacheDirectory.appending(path: "\(reference.streamIndex).\(ext)")
        if !FileManager.default.fileExists(atPath: cached.path) {
          let remote = Endpoints.subtitleURL(
            baseURL: session.serverURL,
            itemId: item.id,
            mediaSourceId: item.mediaSourceId,
            streamIndex: reference.streamIndex,
            format: ext
          )
          var request = URLRequest(url: remote)
          request.timeoutInterval = 15
          request.setValue(Endpoints.authHeader(session: session), forHTTPHeaderField: "Authorization")
          do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
            try data.write(to: cached, options: .atomic)
          } catch {
            continue
          }
        }
        url = cached
      }
      guard let url else { continue }
      tracks.append(
        ExternalSubtitleTrack(
          url: url,
          name: reference.displayTitle,
          language: reference.language,
          httpHeaders: nil,
          formatHint: ext
        )
      )
    }
    return tracks
  }

  // MARK: - Reporting

  private func startReporting() {
    reportingTask = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(10))
        guard !Task.isCancelled, let self else { return }
        await self.reportTick()
      }
    }
  }

  private func reportTick() async {
    guard let item = presentedItem else { return }
    switch engine.state {
    case .idle, .error:
      return
    default:
      break
    }

    let ticks = Ticks.FromSeconds(clampedTime())
    let played = playedValue(ticks)
    try? await libraryStore.markPlayback(itemId: item.id, positionTicks: ticks, played: played)
    onProgressChanged?()

    guard let playSessionId else { return }
    if let until = reportBackoffUntil, Date() < until { return }

    let payload = PlaybackProgressPayload(
      itemId: item.id,
      mediaSourceId: item.mediaSourceId,
      playSessionId: playSessionId,
      positionTicks: ticks,
      isPaused: engine.state == .paused
    )
    do {
      try await api.reportProgress(payload)
      reportBackoffUntil = nil
      onNetworkStatus?(true)
    } catch {
      reportBackoffUntil = Date().addingTimeInterval(30)
      if case JellyfinError.unauthorized = error {
        onUnauthorized?()
      } else {
        onNetworkStatus?(false)
      }
    }
  }

  private func reportStart(positionTicks: Int64) async {
    guard let item = presentedItem, let playSessionId else { return }
    let payload = PlaybackStartPayload(
      itemId: item.id,
      mediaSourceId: item.mediaSourceId,
      playSessionId: playSessionId,
      positionTicks: positionTicks
    )
    do {
      try await api.reportStart(payload)
      onNetworkStatus?(true)
    } catch {
      if case JellyfinError.unauthorized = error {
        onUnauthorized?()
      } else {
        reportBackoffUntil = Date().addingTimeInterval(30)
        onNetworkStatus?(false)
      }
    }
  }

  /// Persist the current position locally, tell the server, then let the outbox run.
  private func persistAndReport() async {
    guard let item = presentedItem, !isPersisting else { return }
    switch engine.state {
    case .idle, .error, .loading:
      return
    default:
      break
    }

    isPersisting = true
    defer { isPersisting = false }

    let ticks = Ticks.FromSeconds(clampedTime())
    let played = playedValue(ticks)
    try? await libraryStore.markPlayback(itemId: item.id, positionTicks: ticks, played: played)
    onProgressChanged?()

    if let playSessionId {
      let payload = PlaybackStopPayload(
        itemId: item.id,
        mediaSourceId: item.mediaSourceId,
        playSessionId: playSessionId,
        positionTicks: ticks
      )
      do {
        try await api.reportStop(payload)
      } catch {
        if case JellyfinError.unauthorized = error {
          onUnauthorized?()
        }
      }
    }

    _ = await progressSync?.flushIfNeeded()
  }

  // MARK: - Close / terminate

  func close() {
    loadTask?.cancel()
    loadTask = nil
    reportingTask?.cancel()
    reportingTask = nil

    let canPersist: Bool
    switch engine.state {
    case .idle, .error: canPersist = false
    default: canPersist = true
    }
    if let item = presentedItem, canPersist {
      let ticks = Ticks.FromSeconds(clampedTime())
      let played = playedValue(ticks)
      let sessionId = playSessionId
      let mediaSourceId = item.mediaSourceId
      let itemId = item.id
      Task { [api, libraryStore, progressSync, weak self] in
        try? await libraryStore.markPlayback(itemId: itemId, positionTicks: ticks, played: played)
        if let sessionId {
          try? await api.reportStop(
            PlaybackStopPayload(
              itemId: itemId,
              mediaSourceId: mediaSourceId,
              playSessionId: sessionId,
              positionTicks: ticks
            )
          )
        }
        _ = await progressSync?.flushIfNeeded()
        await MainActor.run { self?.onProgressChanged?() }
      }
    }

    engine.stop()
    presentedItem = nil
    loadError = nil
    playSessionId = nil
    onProgressChanged?()
  }

  /// Blocking write at termination: the pending row is the recovery guarantee.
  func persistForTermination() {
    guard let item = presentedItem else { return }
    switch engine.state {
    case .idle, .error:
      return
    default:
      break
    }
    let ticks = Ticks.FromSeconds(clampedTime())
    let played = playedValue(ticks)
    try? db?.markPlaybackSync(itemId: item.id, positionTicks: ticks, played: played)

    if let playSessionId {
      let payload = PlaybackStopPayload(
        itemId: item.id,
        mediaSourceId: item.mediaSourceId,
        playSessionId: playSessionId,
        positionTicks: ticks
      )
      Task { try? await api.reportStop(payload) }
    }
  }

  // MARK: - Helpers

  private func clampedTime() -> Double {
    let current = max(0, engine.clock.currentTime)
    if engine.duration > 0 {
      return min(current, engine.duration)
    }
    if durationTicks > 0 {
      return min(current, Ticks.ToSeconds(durationTicks))
    }
    return current
  }

  private func playedValue(_ ticks: Int64) -> Bool {
    if durationTicks > 0 {
      return PlaybackRules.played(positionTicks: ticks, durationTicks: durationTicks)
    }
    if engine.duration > 0 {
      return PlaybackRules.played(
        positionTicks: ticks,
        durationTicks: Ticks.FromSeconds(engine.duration)
      )
    }
    return false
  }

  private func observeEngine() {
    engine.$state
      .removeDuplicates()
      .sink { [weak self] state in
        guard let self else { return }
        switch state {
        case .paused, .ended:
          Task { await self.persistAndReport() }
        case .error(let message):
          if self.presentedItem != nil {
            self.loadError = self.engine.errorInfo?.message ?? message
          }
        default:
          break
        }
      }
      .store(in: &cancellables)

    engine.$isSeeking
      .removeDuplicates()
      .sink { [weak self] seeking in
        guard let self, !seeking, self.presentedItem != nil else { return }
        switch self.engine.state {
        case .playing, .paused:
          Task { await self.persistAndReport() }
        default:
          break
        }
      }
      .store(in: &cancellables)
  }
}
