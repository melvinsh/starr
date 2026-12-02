import StarrCore
import SwiftUI

enum SidebarSection: String, CaseIterable, Identifiable, Hashable {
  case home
  case movies
  case shows
  case downloads

  var id: String { rawValue }

  var title: String {
    switch self {
    case .home: return "Home"
    case .movies: return "Movies"
    case .shows: return "Shows"
    case .downloads: return "Downloads"
    }
  }

  var systemImage: String {
    switch self {
    case .home: return "house"
    case .movies: return "film"
    case .shows: return "tv"
    case .downloads: return "arrow.down.circle"
    }
  }
}

struct RootView: View {
  @EnvironmentObject private var app: AppModel
  @State private var section: SidebarSection? = .home
  @State private var searchText = ""

  var body: some View {
    Group {
      switch app.phase {
      case .booting:
        ProgressView()
          .frame(maxWidth: .infinity, maxHeight: .infinity)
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
    .overlay {
      if let playback = app.playback, playback.presentedItem != nil {
        PlayerView(playback: playback)
          .environmentObject(app)
      }
    }
  }

  private var sidebar: some View {
    List(selection: $section) {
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
      if let count = count(for: item) {
        Text("\(count)")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
    }
  }

  private func count(for section: SidebarSection) -> Int? {
    switch section {
    case .home: return nil
    case .movies: return app.library?.movies.count
    case .shows: return app.library?.series.count
    case .downloads: return nil
    }
  }

  private var statusFooter: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 6) {
        Circle()
          .fill(app.isOnline ? Color.green : Color.orange)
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
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
      }
    }
    .padding(10)
    .background(.regularMaterial)
  }

  private var statusText: String {
    if !app.isOnline { return "Offline" }
    if app.pendingCount > 0 { return "\(app.pendingCount) pending" }
    return "Synced"
  }

  @ViewBuilder
  private var detail: some View {
    switch section ?? .home {
    case .home:
      HomeView(searchText: searchText)
    case .movies:
      MoviesView(searchText: searchText)
    case .shows:
      ShowsView(searchText: searchText)
    case .downloads:
      DownloadsView(searchText: searchText)
    }
  }
}
