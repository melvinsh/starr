import AetherEngine
import Combine
import Foundation
import StarrCore

@MainActor
final class MusicPlayer: ObservableObject {
  let engine: AetherEngine
  let downloadManager: DownloadManager?

  @Published private(set) var queue = MusicQueue(tracks: [])
  @Published private(set) var isLocal = false
  @Published private(set) var unavailableMessage: String?

  private var session: JellyfinSession?
  private var isOnline: () -> Bool = { false }
  private var loadTask: Task<Void, Never>?
  private var loading = false
  private var cancellables: Set<AnyCancellable> = []

  var current: MediaItem? { queue.current }

  init(engine: AetherEngine, downloadManager: DownloadManager?) {
    self.engine = engine
    self.downloadManager = downloadManager
    engine.$state
      .removeDuplicates()
      .sink { [weak self] state in
        guard let self, !self.loading, self.current != nil else { return }
        if case .ended = state {
          self.advanceAutomatically()
        }
      }
      .store(in: &cancellables)
  }

  func play(
    tracks: [MediaItem],
    startingAt: Int,
    session: JellyfinSession,
    shuffled: Bool,
    isOnline: @escaping () -> Bool
  ) {
    self.session = session
    self.isOnline = isOnline
    queue = MusicQueue(tracks: tracks, startingAt: startingAt, shuffled: shuffled)
    loadCurrent()
  }

  func stop() {
    loadTask?.cancel()
    loadTask = nil
    queue = MusicQueue(tracks: [])
    unavailableMessage = nil
    isLocal = false
    loading = true
    engine.stop()
    loading = false
  }

  func togglePlayPause() {
    switch engine.state {
    case .ended, .idle:
      guard current != nil else { return }
      loadCurrent()
    default:
      engine.togglePlayPause()
    }
  }

  func next() {
    var updated = queue
    guard updated.next() != nil else { return }
    queue = updated
    loadCurrent()
  }

  func previous() {
    if engine.clock.currentTime > 3, engine.duration > 0 {
      Task { await engine.seek(to: 0) }
      return
    }
    var updated = queue
    guard updated.previous() != nil else {
      Task { await engine.seek(to: 0) }
      return
    }
    queue = updated
    loadCurrent()
  }

  func jump(to trackIndex: Int) {
    var updated = queue
    guard updated.jump(to: trackIndex) != nil else { return }
    queue = updated
    loadCurrent()
  }

  func toggleShuffle() {
    var updated = queue
    updated.setShuffled(!updated.shuffled)
    queue = updated
  }

  func cycleRepeat() {
    var updated = queue
    switch updated.repeatMode {
    case .off: updated.repeatMode = .all
    case .all: updated.repeatMode = .one
    case .one: updated.repeatMode = .off
    }
    queue = updated
  }

  private func advanceAutomatically() {
    var updated = queue
    if updated.next() != nil {
      queue = updated
      loadCurrent()
    }
  }

  private func loadCurrent() {
    loadTask?.cancel()
    unavailableMessage = nil
    guard let item = queue.current, let session else { return }
    loadTask = Task { [weak self] in
      await self?.performLoad(item: item, session: session)
    }
  }

  private func performLoad(item: MediaItem, session: JellyfinSession) async {
    let local = await downloadManager?.localMedia(itemId: item.id)
    if Task.isCancelled { return }
    if local == nil && !isOnline() {
      unavailableMessage = "This track isn't downloaded."
      isLocal = false
      loading = true
      engine.stop()
      loading = false
      return
    }

    let url: URL
    var headers: [String: String] = [:]
    if let local {
      url = local.mediaURL
      isLocal = true
    } else {
      url = Endpoints.streamURL(
        baseURL: session.serverURL,
        itemId: item.id,
        mediaSourceId: item.mediaSourceId
      )
      headers = Endpoints.mergedHeaders(
        custom: session.customHeaders,
        authorization: Endpoints.authHeader(session: session)
      )
      isLocal = false
    }

    loading = true
    engine.stop()
    do {
      try await engine.load(
        url: url,
        startPosition: nil,
        options: LoadOptions(httpHeaders: headers, audioOnly: true)
      )
    } catch is CancellationError {
      loading = false
      return
    } catch {
      loading = false
      if Task.isCancelled { return }
      unavailableMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
      return
    }
    loading = false
  }
}
