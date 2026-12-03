import AetherEngine
import StarrCore
import SwiftUI

private enum MusicPage: Hashable {
  case library
  case album(String)
  case artist(String)
}

struct MusicView: View {
  @EnvironmentObject private var app: AppModel
  let searchText: String
  @Binding var requestedAlbumId: String?
  @State private var page: MusicPage = .library
  @State private var browseArtists = false

  private var query: String {
    searchText.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  var body: some View {
    Group {
      switch page {
      case .library:
        library
      case .album(let id):
        if let album = app.library?.item(id: id), album.type == .musicAlbum {
          AlbumDetailView(album: album) { page = .library }
        } else {
          library
        }
      case .artist(let name):
        artistAlbums(name)
      }
    }
    .onAppear(perform: consumeAlbumRequest)
    .onChange(of: requestedAlbumId) { _, _ in consumeAlbumRequest() }
    .onChange(of: searchText) { _, _ in
      if !query.isEmpty { page = .library }
    }
  }

  private func consumeAlbumRequest() {
    guard let id = requestedAlbumId else { return }
    requestedAlbumId = nil
    page = .album(id)
  }

  private var library: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        Text("Music")
          .font(.largeTitle.bold())

        if query.isEmpty {
          let recentAlbums = recentlyAdded(app.library?.albums ?? [])
          if !recentAlbums.isEmpty {
            AlbumRow(title: "Recently Added", albums: recentAlbums) { page = .album($0.id) }
          }
        }

        Picker("Browse", selection: $browseArtists) {
          Text("Albums").tag(false)
          Text("Artists").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 220)

        if app.library?.albums.isEmpty != false && matchingTracks.isEmpty {
          ContentUnavailableView(
            query.isEmpty ? "No music yet" : "No matches",
            systemImage: "music.note",
            description: Text(query.isEmpty ? "Sync your library to see albums." : "Try another search.")
          )
          .frame(maxWidth: .infinity, minHeight: 280)
        } else if browseArtists && query.isEmpty {
          artistList(app.library?.artistNames ?? [])
        } else if browseArtists {
          artistList(matchingArtists)
        } else {
          albumGrid(matchingAlbums)
          if !query.isEmpty && !matchingTracks.isEmpty {
            trackResults
          }
        }
      }
      .padding(24)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private var matchingAlbums: [MediaItem] {
    let albums = app.library?.albums ?? []
    guard !query.isEmpty else { return albums }
    return albums.filter { albumMatches($0, query) }
  }

  private var matchingArtists: [String] {
    (app.library?.artistNames ?? []).filter { name in
      name.localizedCaseInsensitiveContains(query)
        || app.library?.albumsByArtist[name]?.contains {
          $0.name.localizedCaseInsensitiveContains(query)
        } == true
    }
  }

  private var matchingTracks: [MediaItem] {
    guard !query.isEmpty, let library = app.library else { return [] }
    return library.tracksByAlbum.values.flatMap { $0 }.filter { track in
      track.name.localizedCaseInsensitiveContains(query)
        || track.album?.localizedCaseInsensitiveContains(query) == true
        || track.albumArtist?.localizedCaseInsensitiveContains(query) == true
    }
  }

  private func albumGrid(_ albums: [MediaItem]) -> some View {
    LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 200), spacing: 18)], alignment: .leading, spacing: 20) {
      ForEach(albums) { album in
        AlbumCard(album: album) { page = .album(album.id) }
      }
    }
  }

  private func artistList(_ names: [String]) -> some View {
    LazyVStack(alignment: .leading, spacing: 0) {
      ForEach(names, id: \.self) { name in
        Button {
          page = .artist(name)
        } label: {
          HStack {
            Text(name)
              .font(.body)
            Spacer()
            Text("\(app.library?.albumsByArtist[name]?.count ?? 0)")
              .foregroundStyle(.secondary)
            Image(systemName: "chevron.right")
              .foregroundStyle(.tertiary)
          }
          .padding(.vertical, 10)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        Divider()
      }
    }
  }

  private var trackResults: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Songs")
        .font(.title2.bold())
        .padding(.top, 8)
      ForEach(matchingTracks) { track in
        TrackRow(track: track, albumTracks: tracks(for: track))
      }
    }
  }

  private func tracks(for track: MediaItem) -> [MediaItem] {
    guard let albumId = track.albumId else { return [track] }
    return app.library?.tracksByAlbum[albumId] ?? [track]
  }

  private func artistAlbums(_ name: String) -> some View {
    let albums = app.library?.albumsByArtist[name] ?? []
    return ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        Button {
          page = .library
        } label: {
          Label("All music", systemImage: "chevron.left")
        }
        .buttonStyle(.borderless)
        Text(name)
          .font(.largeTitle.bold())
        albumGrid(albums)
      }
      .padding(24)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

struct AlbumCard: View {
  @EnvironmentObject private var app: AppModel
  let album: MediaItem
  let onOpen: () -> Void
  @State private var hovered = false

  private var allDownloaded: Bool {
    let tracks = app.library?.tracksByAlbum[album.id] ?? []
    return !tracks.isEmpty && tracks.allSatisfy { app.downloadSnapshot(for: $0.id)?.state == .completed }
  }

  var body: some View {
    ZStack(alignment: .topLeading) {
      Button(action: onOpen) {
        VStack(alignment: .leading, spacing: 6) {
        let art = albumArtwork(album, library: app.library)
        ZStack(alignment: .topTrailing) {
          CachedImage(itemId: art.id, tag: art.tag, kind: .primary, maxWidth: 400)
          if allDownloaded {
            DownloadedBadge(onArtwork: true)
              .padding(6)
          }
        }
        .frame(width: 160, height: 160)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
          Text(album.name)
            .font(.callout)
            .lineLimit(1)
            .foregroundStyle(.primary)
          Text(album.albumArtist ?? " ")
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .frame(width: 160, alignment: .leading)
      }
      .buttonStyle(.plain)

      if hovered {
        VStack(alignment: .leading, spacing: 6) {
          if !allDownloaded {
            albumHoverAction("Download", systemImage: "arrow.down") {
              app.download(album)
            }
            .accessibilityLabel("Download")
          }
          if app.hasDownload(album) {
            albumHoverAction("Remove", systemImage: "trash") {
              app.removeDownload(album)
            }
            .accessibilityLabel("Remove download")
          }
        }
        .padding(8)
      }
    }
    .scaleEffect(hovered ? 1.03 : 1)
    .onHover { hovering in
      withAnimation(.easeOut(duration: 0.16)) { hovered = hovering }
    }
  }

  private func albumHoverAction(
    _ title: String,
    systemImage: String,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Label(title, systemImage: systemImage)
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.black.opacity(0.75), in: Capsule())
        .foregroundStyle(.white)
    }
    .buttonStyle(.plain)
  }
}

/// A titled horizontal shelf of albums. Callers show it only when there is something to display.
struct AlbumRow: View {
  let title: String
  let albums: [MediaItem]
  let onOpen: (MediaItem) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(title)
        .font(.title2.bold())
      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(alignment: .top, spacing: 16) {
          ForEach(albums) { album in
            AlbumCard(album: album) { onOpen(album) }
          }
        }
        .padding(.vertical, 2)
      }
    }
  }
}

struct AlbumDetailView: View {
  @EnvironmentObject private var app: AppModel
  let album: MediaItem
  let onBack: () -> Void

  private var tracks: [MediaItem] {
    app.library?.tracksByAlbum[album.id] ?? []
  }

  private var allDownloaded: Bool {
    !tracks.isEmpty && tracks.allSatisfy { app.downloadSnapshot(for: $0.id)?.state == .completed }
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        Button(action: onBack) {
          Label("All music", systemImage: "chevron.left")
        }
        .buttonStyle(.borderless)

        HStack(alignment: .bottom, spacing: 20) {
          let art = albumArtwork(album, library: app.library)
          ZStack(alignment: .topTrailing) {
            CachedImage(itemId: art.id, tag: art.tag, kind: .primary, maxWidth: 600)
            if allDownloaded {
              DownloadedBadge(onArtwork: true)
                .padding(8)
            }
          }
          .frame(width: 200, height: 200)
          .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
          .shadow(radius: 8)
          VStack(alignment: .leading, spacing: 8) {
            Text(album.name)
              .font(.system(size: 32, weight: .bold))
            if let artist = album.albumArtist {
              Text(artist)
                .font(.title3)
                .foregroundStyle(.secondary)
            }
            Text("\(tracks.count) song\(tracks.count == 1 ? "" : "s")")
              .font(.callout)
              .foregroundStyle(.secondary)
            HStack(spacing: 10) {
              Button {
                app.playMusic(tracks: tracks, startingAt: 0, shuffled: false)
              } label: {
                Label("Play", systemImage: "play.fill")
              }
              .buttonStyle(.borderedProminent)
              .disabled(tracks.isEmpty)

              Button {
                let start = tracks.isEmpty ? 0 : Int.random(in: 0..<tracks.count)
                app.playMusic(tracks: tracks, startingAt: start, shuffled: true)
              } label: {
                Label("Shuffle", systemImage: "shuffle")
              }
              .buttonStyle(.bordered)
              .disabled(tracks.isEmpty)

              if !allDownloaded {
                Button {
                  app.download(album)
                } label: {
                  Label("Download", systemImage: "arrow.down.circle")
                }
                .buttonStyle(.bordered)
                .disabled(tracks.isEmpty)
              }
              if app.hasDownload(album) {
                Button {
                  app.removeDownload(album)
                } label: {
                  Label("Remove downloads", systemImage: "trash")
                }
                .buttonStyle(.bordered)
              }
            }
          }
          Spacer()
        }

        VStack(spacing: 0) {
          ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
            TrackRow(track: track, albumTracks: tracks, indexInAlbum: index)
            if index < tracks.count - 1 { Divider() }
          }
        }
      }
      .padding(24)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

struct TrackRow: View {
  @EnvironmentObject private var app: AppModel
  let track: MediaItem
  var albumTracks: [MediaItem]
  var indexInAlbum: Int?

  private var startIndex: Int {
    if let indexInAlbum { return indexInAlbum }
    return albumTracks.firstIndex { $0.id == track.id } ?? 0
  }

  var body: some View {
    HStack(spacing: 12) {
      Button {
        app.playMusic(tracks: albumTracks, startingAt: startIndex, shuffled: false)
      } label: {
        HStack(spacing: 12) {
          Text(track.indexNumber.map(String.init) ?? "–")
            .font(.body.monospacedDigit())
            .foregroundStyle(.secondary)
            .frame(width: 24, alignment: .trailing)
          VStack(alignment: .leading, spacing: 2) {
            Text(track.name)
              .lineLimit(1)
            if albumTracks.count == 1, let album = track.album {
              Text(album)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
          }
          Spacer(minLength: 8)
          if let ticks = track.runtimeTicks {
            Text(formatTime(Ticks.ToSeconds(ticks)))
              .font(.caption.monospacedDigit())
              .foregroundStyle(.secondary)
          }
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      if let snapshot = app.downloadSnapshot(for: track.id) {
        if snapshot.state == .completed {
          DownloadedBadge()
        } else {
          Text(downloadStateLabel(snapshot.state))
            .font(.caption2.weight(.semibold))
            .foregroundStyle(downloadStateColor(snapshot.state))
        }
        Button {
          app.deleteDownload(track.id)
        } label: {
          Image(systemName: "trash")
        }
        .buttonStyle(.borderless)
        .help(snapshot.state == .completed ? "Remove download" : "Cancel download")
      } else {
        Button {
          app.enqueueDownload(track)
        } label: {
          Image(systemName: "arrow.down.circle")
        }
        .buttonStyle(.borderless)
        .help("Download")
      }
    }
    .padding(.vertical, 6)
  }
}

struct MiniPlayerBar: View {
  @EnvironmentObject private var app: AppModel
  @ObservedObject var music: MusicPlayer
  @ObservedObject private var engine: AetherEngine
  @ObservedObject private var clock: PlaybackClock
  @State private var showQueue = false
  @State private var scrubValue: Double = 0
  @State private var isScrubbing = false

  init(music: MusicPlayer) {
    self.music = music
    _engine = ObservedObject(wrappedValue: music.engine)
    _clock = ObservedObject(wrappedValue: music.engine.clock)
  }

  var body: some View {
    if let track = music.current {
      bar(track)
        .sheet(isPresented: $showQueue) {
          QueueSheet(music: music)
            .environmentObject(app)
        }
    }
  }

  private func bar(_ track: MediaItem) -> some View {
    VStack(spacing: 0) {
      Divider()
      HStack(spacing: 14) {
        Button {
          showQueue = true
        } label: {
          HStack(spacing: 10) {
            let art = albumArtwork(track, library: app.library)
            CachedImage(itemId: art.id, tag: art.tag, kind: .primary, maxWidth: 200)
              .frame(width: 42, height: 42)
            VStack(alignment: .leading, spacing: 1) {
              Text(track.name)
                .font(.callout.weight(.semibold))
                .lineLimit(1)
              Text(track.albumArtist ?? track.album ?? "")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            .frame(width: 180, alignment: .leading)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)

        transport

        slider
          .frame(maxWidth: 420)

        Button {
          music.cycleRepeat()
        } label: {
          Image(systemName: music.queue.repeatMode == .one ? "repeat.1" : "repeat")
            .foregroundStyle(music.queue.repeatMode == .off ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
        }
        .buttonStyle(.plain)
        .help(repeatHelp)
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 8)

      if let message = music.unavailableMessage {
        Text(message)
          .font(.caption)
          .foregroundStyle(.red)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 16)
          .padding(.bottom, 6)
      }
    }
    .background(.regularMaterial)
  }

  private var transport: some View {
    HStack(spacing: 14) {
      Button { music.previous() } label: {
        Image(systemName: "backward.fill")
      }
      .buttonStyle(.plain)
      Button { music.togglePlayPause() } label: {
        Image(systemName: engine.state == .playing ? "pause.fill" : "play.fill")
          .font(.system(size: 16, weight: .semibold))
          .frame(width: 28, height: 28)
      }
      .buttonStyle(.plain)
      Button { music.next() } label: {
        Image(systemName: "forward.fill")
      }
      .buttonStyle(.plain)
    }
  }

  private var slider: some View {
    HStack(spacing: 8) {
      Text(formatTime(isScrubbing ? scrubValue : clock.currentTime))
        .font(.caption2.monospacedDigit())
        .foregroundStyle(.secondary)
        .frame(width: 36, alignment: .trailing)
      Slider(
        value: Binding(
          get: { isScrubbing ? scrubValue : clock.currentTime },
          set: { value in
            scrubValue = value
            isScrubbing = true
          }
        ),
        in: 0...max(engine.duration, 1),
        onEditingChanged: { editing in
          if !editing, isScrubbing {
            let target = scrubValue
            isScrubbing = false
            Task { await engine.seek(to: target) }
          }
        }
      )
      Text(formatTime(engine.duration))
        .font(.caption2.monospacedDigit())
        .foregroundStyle(.secondary)
        .frame(width: 36, alignment: .leading)
    }
  }

  private var repeatHelp: String {
    switch music.queue.repeatMode {
    case .off: return "Repeat off"
    case .all: return "Repeat all"
    case .one: return "Repeat one"
    }
  }
}

private struct QueueSheet: View {
  @EnvironmentObject private var app: AppModel
  @ObservedObject var music: MusicPlayer
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("Queue")
          .font(.title2.bold())
        Spacer()
        Button {
          music.toggleShuffle()
        } label: {
          Label("Shuffle", systemImage: "shuffle")
        }
        .buttonStyle(.bordered)
        .tint(music.queue.shuffled ? Color.accentColor : Color.secondary)
        Button("Done") { dismiss() }
          .keyboardShortcut(.defaultAction)
      }
      List {
        ForEach(music.queue.playbackOrder) { track in
          Button {
            if let index = music.queue.tracks.firstIndex(where: { $0.id == track.id }) {
              music.jump(to: index)
            }
          } label: {
            HStack {
              let art = albumArtwork(track, library: app.library)
              CachedImage(itemId: art.id, tag: art.tag, kind: .primary, maxWidth: 120)
                .frame(width: 36, height: 36)
              VStack(alignment: .leading, spacing: 2) {
                Text(track.name)
                  .lineLimit(1)
                Text(track.albumArtist ?? track.album ?? "")
                  .font(.caption)
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
              }
              Spacer()
              if track.id == music.current?.id {
                Image(systemName: "speaker.wave.2.fill")
                  .foregroundStyle(.secondary)
              }
            }
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
      }
      .listStyle(.plain)
    }
    .padding(20)
    .frame(minWidth: 420, minHeight: 480)
  }
}
