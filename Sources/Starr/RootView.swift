import StarrCore
import SwiftUI

enum SidebarSection: String, CaseIterable, Identifiable, Hashable {
  case overview
  case movies
  case shows
  case music
  case downloads

  var id: String { rawValue }

  var title: String {
    switch self {
    case .overview: return "Overview"
    case .movies: return "Movies"
    case .shows: return "Shows"
    case .music: return "Music"
    case .downloads: return "Downloads"
    }
  }

  var systemImage: String {
    switch self {
    case .overview: return "square.grid.2x2"
    case .movies: return "film"
    case .shows: return "tv"
    case .music: return "music.note"
    case .downloads: return "arrow.down.circle"
    }
  }
}

struct RootView: View {
  @EnvironmentObject private var app: AppModel
  @State private var section: SidebarSection = .overview
  @State private var requestedSeriesId: String?
  @State private var requestedAlbumId: String? = nil
  @State private var searchText = ""

  /// Keeps a row highlighted. A plain optional selection clears itself when the current row is clicked.
  private var sectionSelection: Binding<SidebarSection?> {
    Binding(
      get: { section },
      set: { newValue in
        if let newValue { section = newValue }
      }
    )
  }

  var body: some View {
    Group {
      switch app.phase {
      case .booting:
        OpeningLibraryView()
      case .loggedOut:
        LoginView()
      case .loggedIn:
        main
      }
    }
    .task {
      await app.boot()
    }
  }

  private var main: some View {
    NavigationSplitView {
      sidebar
        .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 260)
    } detail: {
      detail
        .searchable(text: $searchText, prompt: "Search library")
    }
    .sheet(item: $app.selectedItem) { item in
      NavigationStack {
        ItemDetailView(itemId: item.id)
      }
      .frame(minWidth: 860, minHeight: 600)
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      if !app.playerVisible, let music = app.music {
        MiniPlayerBar(music: music)
          .environmentObject(app)
      }
    }
    .toolbar(app.playerVisible ? .hidden : .automatic, for: .windowToolbar)
    .overlay {
      if app.playerVisible, let playback = app.playback, playback.presentedItem != nil {
        PlayerView(playback: playback)
          .environmentObject(app)
      }
    }
  }

  private var sidebar: some View {
    List(selection: sectionSelection) {
      Section {
        ForEach(SidebarSection.allCases) { item in
          sidebarRow(item)
            .tag(item)
        }
      }
    }
    .listStyle(.sidebar)
    .safeAreaInset(edge: .bottom) {
      statusFooter
    }
  }

  private func sidebarRow(_ item: SidebarSection) -> some View {
    HStack(spacing: 8) {
      Label(item.title, systemImage: item.systemImage)
      Spacer()
      if item == .downloads, !activeDownloads.isEmpty {
        DownloadIndicator(
          progress: activeDownloadProgress ?? 0,
          count: activeDownloads.count
        )
      } else if let count = count(for: item) {
        Text("\(count)")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
    }
  }

  private var activeDownloads: [DownloadSnapshot] {
    app.downloads.filter { $0.state == .downloading || $0.state == .queued }
  }

  /// Aggregate progress across queued and running downloads; queued items count
  /// with their full size so the ring does not jump when a transfer starts.
  private var activeDownloadProgress: Double? {
    let sized = activeDownloads.filter { $0.totalBytes > 0 }
    guard !sized.isEmpty else { return nil }
    let total = sized.reduce(Int64(0)) { $0 + $1.totalBytes }
    let done = sized.reduce(Int64(0)) { $0 + min($1.bytesDownloaded, $1.totalBytes) }
    return total > 0 ? min(1, Double(done) / Double(total)) : nil
  }

  private func count(for section: SidebarSection) -> Int? {
    switch section {
    case .overview: return nil
    case .movies: return app.library?.movies.count
    case .shows: return app.library?.series.count
    case .music:
      let count = app.library?.albums.count ?? 0
      return count > 0 ? count : nil
    case .downloads:
      let count = app.downloads.count
      return count > 0 ? count : nil
    }
  }

  private var statusFooter: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Circle()
          .fill(app.pathOnline && app.isOnline ? Color.green : Color.orange)
          .frame(width: 8, height: 8)
        Text(statusText)
          .font(.caption)
          .foregroundStyle(.secondary)
        if app.isSyncing {
          ProgressView()
            .controlSize(.mini)
        }
      }
      HStack(spacing: 8) {
        Button("Sync now") {
          Task { await app.refreshLibrary() }
        }
        .controlSize(.small)
        .disabled(app.isSyncing)

        Spacer()

        Menu {
          Button("Sign out") {
            Task { await app.signOut() }
          }
        } label: {
          Label(app.userName, systemImage: "person.crop.circle")
            .labelStyle(.titleAndIcon)
            .font(.caption)
            .lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .frame(maxWidth: 120)
      }
    }
    .padding(10)
    .background(.regularMaterial)
  }

  private var statusText: String {
    if !app.pathOnline { return "Offline" }
    if !app.isOnline { return "Can't reach server" }
    if app.pendingCount > 0 { return "\(app.pendingCount) pending" }
    return "Synced"
  }

  @ViewBuilder
  private var detail: some View {
    switch section {
    case .overview:
      OverviewView(
        searchText: searchText,
        onOpenSeries: { series in
          requestedSeriesId = series.id
          section = .shows
        },
        onOpenAlbum: { album in
          requestedAlbumId = album.id
          section = .music
        }
      )
    case .movies:
      MoviesView(searchText: searchText)
    case .shows:
      ShowsView(searchText: searchText, requestedSeriesId: $requestedSeriesId)
    case .music:
      MusicView(searchText: searchText, requestedAlbumId: $requestedAlbumId)
    case .downloads:
      DownloadsView(searchText: searchText)
    }
  }
}

/// Compact ring plus active count for the Downloads sidebar row.
private struct DownloadIndicator: View {
  let progress: Double
  let count: Int

  var body: some View {
    HStack(spacing: 5) {
      ZStack {
        Circle()
          .stroke(Color.secondary.opacity(0.25), lineWidth: 2)
        Circle()
          .trim(from: 0, to: progress)
          .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineCap: .round))
          .rotationEffect(.degrees(-90))
      }
      .frame(width: 12, height: 12)

      Text("\(count)")
        .font(.caption)
        .foregroundStyle(.secondary)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(count) downloading, \(Int(progress * 100)) percent")
  }
}
