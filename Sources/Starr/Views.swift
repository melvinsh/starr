import StarrCore
import SwiftUI

// MARK: - Shared helpers

private func matches(_ item: MediaItem, _ query: String) -> Bool {
  let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
  guard !trimmed.isEmpty else { return true }
  if item.name.localizedCaseInsensitiveContains(trimmed) { return true }
  if let series = item.seriesName, series.localizedCaseInsensitiveContains(trimmed) { return true }
  return false
}

private func seriesMatches(_ series: MediaItem, _ query: String, _ library: LibrarySnapshot?) -> Bool {
  if matches(series, query) { return true }
  guard let library else { return false }
  for season in library.seasonsBySeries[series.id] ?? [] {
    for episode in library.episodesBySeason[season.id] ?? [] where matches(episode, query) {
      return true
    }
  }
  return false
}

/// Newest first, with an alphabetical tie-break so equal or missing dates keep a stable order.
func recentlyAdded(_ items: [MediaItem], limit: Int = 20) -> [MediaItem] {
  let sorted = items.sorted { first, second in
    let firstDate = first.dateCreated ?? ""
    let secondDate = second.dateCreated ?? ""
    if firstDate != secondDate { return firstDate > secondDate }
    return first.sortName.localizedCaseInsensitiveCompare(second.sortName) == .orderedAscending
  }
  return Array(sorted.prefix(limit))
}

func albumMatches(_ album: MediaItem, _ query: String) -> Bool {
  album.name.localizedCaseInsensitiveContains(query)
    || album.albumArtist?.localizedCaseInsensitiveContains(query) == true
}

func albumArtwork(_ item: MediaItem, library: LibrarySnapshot?) -> (id: String, tag: String?) {
  if item.type == .musicAlbum {
    return (item.id, item.imageTag)
  }
  if let tag = item.imageTag, !tag.isEmpty {
    return (item.id, tag)
  }
  if let albumId = item.albumId,
    let album = library?.item(id: albumId),
    let tag = album.imageTag, !tag.isEmpty
  {
    return (albumId, tag)
  }
  return (item.albumId ?? item.id, nil)
}

private func posterArtwork(_ item: MediaItem, library: LibrarySnapshot?) -> (id: String, tag: String?) {
  if item.imageTag == nil, let seriesId = item.seriesId,
    let series = library?.item(id: seriesId), series.imageTag != nil
  {
    return (seriesId, series.imageTag)
  }
  return (item.id, item.imageTag)
}

private func backdropArtwork(_ item: MediaItem, library: LibrarySnapshot?) -> (id: String, tag: String?) {
  if let tag = item.backdropTag, !tag.isEmpty {
    return (item.id, tag)
  }
  if let seriesId = item.seriesId,
    let series = library?.item(id: seriesId),
    let tag = series.backdropTag, !tag.isEmpty
  {
    return (seriesId, tag)
  }
  return (item.id, nil)
}

func formatBytes(_ bytes: Int64?) -> String? {
  guard let bytes, bytes > 0 else { return nil }
  return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

func formatRuntime(_ ticks: Int64?) -> String? {
  guard let seconds = ticks.map(Ticks.ToSeconds), seconds >= 60 else { return nil }
  let totalMinutes = Int(seconds / 60)
  let hours = totalMinutes / 60
  let minutes = totalMinutes % 60
  if hours > 0 {
    return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
  }
  return "\(minutes)m"
}

func episodeCode(_ item: MediaItem) -> String? {
  guard let season = item.parentIndexNumber, let episode = item.indexNumber else { return nil }
  return "S\(season) E\(episode)"
}

// MARK: - Status badges

/// Played in Jellyfin. An eye and the word "Seen" — never a checkmark.
struct SeenBadge: View {
  /// Dark capsule for artwork. Quiet chip for rows and detail text.
  var onArtwork: Bool = false

  var body: some View {
    let label = Label("Seen", systemImage: "eye.fill")
      .font(.caption2.weight(.semibold))
      .padding(.horizontal, 7)
      .padding(.vertical, 3)
      .help("Seen")
      .accessibilityLabel("Seen")
    if onArtwork {
      label
        .background(.black.opacity(0.72), in: Capsule())
        .foregroundStyle(.white)
    } else {
      label
        .background(.quaternary, in: Capsule())
        .foregroundStyle(.secondary)
    }
  }
}

/// A finished offline copy. The word "Downloaded", never a green check.
struct DownloadedBadge: View {
  var onArtwork: Bool = false

  var body: some View {
    let label = Label("Downloaded", systemImage: "arrow.down.circle.fill")
      .font(.caption2.weight(.semibold))
      .padding(.horizontal, 7)
      .padding(.vertical, 3)
      .help("Downloaded")
      .accessibilityLabel("Downloaded")
    if onArtwork {
      label
        .background(Color.accentColor, in: Capsule())
        .foregroundStyle(.white)
    } else {
      label
        .background(Color.accentColor.opacity(0.16), in: Capsule())
        .foregroundStyle(Color.accentColor)
    }
  }
}

// MARK: - Poster card

struct PosterCard: View {
  @EnvironmentObject private var app: AppModel
  let item: MediaItem
  var width: CGFloat = 160
  var height: CGFloat = 240
  var expands: Bool = false
  /// 16:9 still, used for Continue Watching. Status stays in the top corner; actions sit along the bottom.
  var landscape: Bool = false
  var allowsMarkSeen: Bool = false
  var onTap: (() -> Void)? = nil
  @State private var hovered = false

  private var cardWidth: CGFloat { landscape ? 300 : width }
  private var cardHeight: CGFloat { landscape ? 169 : height }

  private var artwork: (id: String, tag: String?) {
    if landscape {
      if item.type == .episode, let tag = item.imageTag, !tag.isEmpty {
        return (item.id, tag)
      }
      return backdropArtwork(item, library: app.library)
    }
    return posterArtwork(item, library: app.library)
  }

  private var canDownload: Bool {
    item.type == .movie || item.type == .series
  }

  private var progress: Double {
    guard !item.userData.played, item.type != .series, let runtime = item.runtimeTicks, runtime > 0 else { return 0 }
    return min(1, Double(item.userData.positionTicks) / Double(runtime))
  }

  private var subtitle: String? {
    switch item.type {
    case .movie:
      return item.productionYear.map(String.init)
    case .series:
      return item.productionYear.map(String.init)
    case .episode:
      if let code = episodeCode(item) {
        return [item.seriesName, code].compactMap { $0 }.joined(separator: " · ")
      }
      return item.seriesName
    case .season:
      return item.seriesName
    case .audio:
      let line = [item.albumArtist, item.album].compactMap { $0 }.filter { !$0.isEmpty }
      return line.isEmpty ? nil : line.joined(separator: " · ")
    case .musicAlbum:
      return item.albumArtist
    }
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      ZStack(alignment: .bottomLeading) {
        Button(action: open) {
          artworkView
        }
        .buttonStyle(.plain)

        if hovered && hasHoverActions {
          hoverActions
            .padding(8)
            .padding(.bottom, progress > 0 ? 14 : 0)
        }
      }

      Button(action: open) {
        VStack(alignment: .leading, spacing: 6) {
          Text(item.name)
            .font(.callout)
            .lineLimit(2)
            .foregroundStyle(.primary)
          if let subtitle {
            Text(subtitle)
              .font(.caption)
              .foregroundStyle(.secondary)
              .lineLimit(1)
          } else {
            Text(" ")
              .font(.caption)
              .hidden()
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
    }
    .frame(width: expands ? nil : cardWidth, alignment: .leading)
    .frame(maxWidth: expands ? .infinity : nil, alignment: .leading)
    .scaleEffect(hovered ? 1.03 : 1)
    .zIndex(hovered ? 1 : 0)
    .onHover { hovering in
      withAnimation(.easeOut(duration: 0.16)) {
        hovered = hovering
      }
    }
  }

  private func open() {
    if let onTap {
      onTap()
    } else {
      app.openDetail(item)
    }
  }

  private var hasHoverActions: Bool {
    (canDownload && !app.isFullyDownloaded(item))
      || app.hasDownload(item)
      || (allowsMarkSeen && !item.userData.played)
      || (item.userData.played && (item.type == .movie || item.type == .episode))
  }

  private var hoverActions: some View {
    VStack(alignment: .leading, spacing: 6) {
      if canDownload && !app.isFullyDownloaded(item) {
        hoverAction("Download", systemImage: "arrow.down") {
          app.download(item)
        }
        .accessibilityLabel("Download")
      }
      if app.hasDownload(item) {
        hoverAction("Remove", systemImage: "trash") {
          app.removeDownload(item)
        }
        .accessibilityLabel("Remove download")
      }
      if allowsMarkSeen && !item.userData.played {
        hoverAction("Seen", systemImage: "eye") {
          app.markSeen(item)
        }
        .accessibilityLabel("Mark as seen")
      }
      if item.userData.played, item.type == .movie || item.type == .episode {
        hoverAction("Unseen", systemImage: "eye.slash") {
          app.markUnseen(item)
        }
        .accessibilityLabel("Mark as unseen")
      }
    }
  }

  private var artworkView: some View {
    let stack = ZStack(alignment: .bottom) {
      CachedImage(
        itemId: artwork.id,
        tag: artwork.tag,
        kind: .primary,
        maxWidth: landscape ? 800 : 400
      )
      if progress > 0 {
        progressBar
      }
    }
    .overlay(alignment: .topTrailing) {
      VStack(alignment: .trailing, spacing: 4) {
        if app.isFullyDownloaded(item) {
          DownloadedBadge(onArtwork: true)
        }
        if item.userData.played {
          SeenBadge(onArtwork: true)
        }
      }
      .padding(6)
    }
    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

    return Group {
      if expands {
        stack.aspectRatio(landscape ? 16 / 9 : 2 / 3, contentMode: .fit)
      } else {
        stack.frame(width: cardWidth, height: cardHeight)
      }
    }
  }

  private func hoverAction(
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

  private var progressBar: some View {
    GeometryReader { geometry in
      Capsule()
        .fill(.white.opacity(0.28))
        .overlay(alignment: .leading) {
          Capsule()
            .fill(Color.accentColor)
            .frame(width: max(4, geometry.size.width * progress))
        }
    }
    .frame(height: 3)
    .padding(.horizontal, 8)
    .padding(.bottom, 8)
  }
}

// MARK: - Shared rows

/// A titled horizontal shelf. Callers show it only when there is something to display.
struct MediaRow: View {
  let title: String
  let items: [MediaItem]
  var landscape: Bool = false
  var allowsMarkSeen: Bool = false
  let onTap: (MediaItem) -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(title)
        .font(.title2.bold())
      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(alignment: .top, spacing: 16) {
          ForEach(items) { item in
            PosterCard(
              item: item,
              landscape: landscape,
              allowsMarkSeen: allowsMarkSeen || item.type == .movie
            ) {
              onTap(item)
            }
          }
        }
        .padding(.vertical, 2)
      }
    }
  }
}

// MARK: - Overview

struct OverviewView: View {
  @EnvironmentObject private var app: AppModel
  let searchText: String
  var onOpenSeries: (MediaItem) -> Void = { _ in }
  var onOpenAlbum: (MediaItem) -> Void = { _ in }

  private var query: String {
    searchText.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// No cached movies or shows yet. A sync in progress, or a failed sync, should not look like an empty shelf.
  private var libraryIsEmpty: Bool {
    guard let library = app.library else { return true }
    return library.movies.isEmpty && library.series.isEmpty && library.albums.isEmpty
      && library.continueWatching.isEmpty && library.recent.isEmpty
  }

  private func libraryStatus<Actions: View>(
    _ message: String,
    systemImage: String,
    showsProgress: Bool,
    @ViewBuilder actions: () -> Actions = { EmptyView() }
  ) -> some View {
    VStack(spacing: 12) {
      if showsProgress {
        ProgressView()
          .controlSize(.large)
      } else {
        Image(systemName: systemImage)
          .font(.system(size: 28))
          .foregroundStyle(.secondary)
      }
      Text(message)
        .foregroundStyle(.secondary)
      actions()
    }
    .frame(maxWidth: .infinity, minHeight: 280)
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 32) {
        Text("Overview")
          .font(.largeTitle.bold())

        if libraryIsEmpty && app.isSyncing {
          libraryStatus(
            "Syncing your library",
            systemImage: "arrow.triangle.2.circlepath",
            showsProgress: true
          )
        } else if libraryIsEmpty && !app.isOnline {
          libraryStatus(
            "Starr can't reach the server.",
            systemImage: "wifi.slash",
            showsProgress: false
          ) {
            Button("Sync now") {
              Task { await app.refreshLibrary() }
            }
            .buttonStyle(.borderedProminent)
          }
        } else if let library = app.library {
          if query.isEmpty {
            shelves(library)
          } else {
            searchResults(library)
          }
        } else {
          ProgressView("Loading library…")
            .frame(maxWidth: .infinity, minHeight: 240)
        }
      }
      .padding(24)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private func shelves(_ library: LibrarySnapshot) -> some View {
    let continueWatching = library.continueWatching
    let recentMovies = recentlyAdded(library.movies)
    let recentShows = recentlyAdded(library.episodesBySeason.values.flatMap { $0 })
    let recentAlbums = recentlyAdded(library.albums)

    return Group {
      if continueWatching.isEmpty && recentMovies.isEmpty && recentShows.isEmpty && recentAlbums.isEmpty {
        ContentUnavailableView(
          "Nothing here yet",
          systemImage: "square.grid.2x2",
          description: Text("Movies, shows, and music appear here after the first sync.")
        )
        .frame(maxWidth: .infinity, minHeight: 280)
      } else {
        VStack(alignment: .leading, spacing: 32) {
          if !continueWatching.isEmpty {
            MediaRow(
              title: "Continue Watching",
              items: continueWatching,
              landscape: true,
              allowsMarkSeen: true,
              onTap: openOverviewItem
            )
          }
          if !recentMovies.isEmpty {
            MediaRow(title: "Recently Added Movies", items: recentMovies) {
              app.openDetail($0)
            }
          }
          if !recentShows.isEmpty {
            MediaRow(title: "Recently Added Shows", items: recentShows, landscape: true) {
              app.openDetail($0)
            }
          }
          if !recentAlbums.isEmpty {
            AlbumRow(title: "Recently Added Music", albums: recentAlbums, onOpen: onOpenAlbum)
          }
        }
      }
    }
  }

  private func searchResults(_ library: LibrarySnapshot) -> some View {
    let movies = library.movies.filter { matches($0, query) }
    let shows = library.series.filter { seriesMatches($0, query, library) }
    let albums = library.albums.filter { albumMatches($0, query) }

    return Group {
      if movies.isEmpty && shows.isEmpty && albums.isEmpty {
        ContentUnavailableView(
          "No matches",
          systemImage: "magnifyingglass",
          description: Text("Try another search.")
        )
        .frame(maxWidth: .infinity, minHeight: 280)
      } else {
        VStack(alignment: .leading, spacing: 32) {
          if !movies.isEmpty {
            MediaRow(title: "Movies", items: movies) {
              app.openDetail($0)
            }
          }
          if !shows.isEmpty {
            MediaRow(title: "Shows", items: shows, onTap: onOpenSeries)
          }
          if !albums.isEmpty {
            AlbumRow(title: "Music", albums: albums, onOpen: onOpenAlbum)
          }
        }
      }
    }
  }

  private func openOverviewItem(_ item: MediaItem) {
    if item.type == .series {
      onOpenSeries(item)
    } else {
      app.openDetail(item)
    }
  }
}

// MARK: - Movies

struct MoviesView: View {
  @EnvironmentObject private var app: AppModel
  let searchText: String

  private var query: String {
    searchText.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var continueWatching: [MediaItem] {
    (app.library?.continueWatching ?? []).filter { $0.type == .movie }
  }

  private var items: [MediaItem] {
    (app.library?.movies ?? []).filter { matches($0, searchText) }
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        Text("Movies")
          .font(.largeTitle.bold())

        if query.isEmpty && !continueWatching.isEmpty {
          MediaRow(
            title: "Continue Watching",
            items: continueWatching,
            landscape: true,
            allowsMarkSeen: true
          ) {
            app.openDetail($0)
          }
        }

        if items.isEmpty {
          ContentUnavailableView(
            searchText.isEmpty ? "No movies" : "No matches",
            systemImage: "film",
            description: Text(searchText.isEmpty ? "Sync your library to see movies." : "Try another search.")
          )
          .frame(maxWidth: .infinity, minHeight: 320)
        } else {
          LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 148, maximum: 188), spacing: 18)],
            alignment: .leading,
            spacing: 20
          ) {
            ForEach(items) { item in
              PosterCard(item: item, expands: true, allowsMarkSeen: true)
            }
          }
        }
      }
      .padding(24)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

// MARK: - Shows

struct ShowsView: View {
  @EnvironmentObject private var app: AppModel
  let searchText: String
  @Binding var requestedSeriesId: String?
  @State private var selectedSeriesId: String?

  private var query: String {
    searchText.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var continueWatching: [MediaItem] {
    (app.library?.continueWatching ?? []).filter { $0.type == .episode }
  }

  private var items: [MediaItem] {
    let series = app.library?.series ?? []
    guard !query.isEmpty else { return series }
    return series.filter { seriesMatches($0, query, app.library) }
  }

  var body: some View {
    Group {
      if let selectedSeriesId, let series = app.library?.item(id: selectedSeriesId) {
        SeriesDetailView(series: series, searchText: searchText) {
          self.selectedSeriesId = nil
        }
      } else {
        ScrollView {
          VStack(alignment: .leading, spacing: 20) {
            Text("Shows")
              .font(.largeTitle.bold())

            if query.isEmpty && !continueWatching.isEmpty {
              MediaRow(
                title: "Continue Watching",
                items: continueWatching,
                landscape: true,
                allowsMarkSeen: true
              ) { episode in
                if let seriesId = episode.seriesId {
                  selectedSeriesId = seriesId
                } else {
                  app.openDetail(episode)
                }
              }
            }

            if items.isEmpty {
              ContentUnavailableView(
                searchText.isEmpty ? "No shows" : "No matches",
                systemImage: "tv",
                description: Text(searchText.isEmpty ? "Sync your library to see shows." : "Try another search.")
              )
              .frame(maxWidth: .infinity, minHeight: 320)
            } else {
              LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 148, maximum: 188), spacing: 18)],
                alignment: .leading,
                spacing: 20
              ) {
                ForEach(items) { series in
                  PosterCard(item: series, expands: true) {
                    selectedSeriesId = series.id
                  }
                }
              }
            }
          }
          .padding(24)
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }
    .onAppear(perform: consumeSeriesRequest)
    .onChange(of: requestedSeriesId) { _, _ in consumeSeriesRequest() }
  }

  private func consumeSeriesRequest() {
    guard let id = requestedSeriesId else { return }
    selectedSeriesId = id
    requestedSeriesId = nil
  }
}

// MARK: - Series detail

struct SeriesDetailView: View {
  @EnvironmentObject private var app: AppModel
  let series: MediaItem
  let searchText: String
  let onBack: () -> Void

  private var seasons: [MediaItem] {
    app.library?.seasonsBySeries[series.id] ?? []
  }

  private func episodes(in season: MediaItem) -> [MediaItem] {
    (app.library?.episodesBySeason[season.id] ?? []).filter { matches($0, searchText) }
  }

  private var backdrop: (id: String, tag: String?) {
    if let tag = series.backdropTag, !tag.isEmpty { return (series.id, tag) }
    return (series.id, nil)
  }

  private var seasonCountLabel: String {
    let count = seasons.count
    return "\(count) season\(count == 1 ? "" : "s")"
  }

  private func seasonTitle(_ season: MediaItem) -> String {
    season.name.isEmpty ? "Season \(season.indexNumber ?? 0)" : season.name
  }

  @ViewBuilder
  private func seasonActions(for season: MediaItem) -> some View {
    let isFullyDownloaded = app.isFullyDownloaded(season)
    if isFullyDownloaded {
      DownloadedBadge()
    }
    if !isFullyDownloaded {
      Button {
        app.download(season)
      } label: {
        Label("Download", systemImage: "arrow.down.circle")
      }
      .buttonStyle(.bordered)
      .controlSize(.small)
      .help("Download every episode in \(seasonTitle(season))")
      .accessibilityLabel("Download \(seasonTitle(season))")
    }
    if app.hasDownload(season) {
      Button(role: .destructive) {
        app.removeDownload(season)
      } label: {
        Label("Remove", systemImage: "trash")
      }
      .buttonStyle(.bordered)
      .controlSize(.small)
      .help("Remove downloaded episodes in \(seasonTitle(season))")
      .accessibilityLabel("Remove \(seasonTitle(season)) downloads")
    }
  }

  private func seriesAction(
    _ title: String,
    systemImage: String,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Label(title, systemImage: systemImage)
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.black.opacity(0.45), in: Capsule())
        .foregroundStyle(.white)
    }
    .buttonStyle(.plain)
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        ZStack(alignment: .bottomLeading) {
          CachedImage(
            itemId: backdrop.id,
            tag: backdrop.tag,
            kind: .backdrop,
            maxWidth: 1280
          )
          .frame(maxWidth: .infinity)
          .frame(height: 340)
          .clipped()

          LinearGradient(
            colors: [.clear, Color.black.opacity(0.82)],
            startPoint: .center,
            endPoint: .bottom
          )
          .frame(height: 340)

          VStack(alignment: .leading, spacing: 14) {
            Button {
              onBack()
            } label: {
              Label("All Shows", systemImage: "chevron.left")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.black.opacity(0.4), in: Capsule())

            HStack(alignment: .bottom, spacing: 18) {
              CachedImage(itemId: series.id, tag: series.imageTag, kind: .primary, maxWidth: 400)
                .frame(width: 120, height: 180)
                .shadow(radius: 8)

              VStack(alignment: .leading, spacing: 8) {
                Text(series.name)
                  .font(.system(size: 32, weight: .bold))
                  .foregroundStyle(.white)
                  .lineLimit(3)
                  .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                  if let year = series.productionYear {
                    Text(String(year))
                  }
                  if let rating = series.officialRating {
                    Text(rating)
                  }
                  Text(seasonCountLabel)
                }
                .font(.callout)
                .foregroundStyle(.white.opacity(0.75))
                HStack(spacing: 8) {
                  if !seasons.isEmpty && !app.isFullyDownloaded(series) {
                    seriesAction("Download", systemImage: "arrow.down") {
                      app.download(series)
                    }
                  }
                  if app.hasDownload(series) {
                    seriesAction("Remove downloads", systemImage: "trash") {
                      app.removeDownload(series)
                    }
                  }
                }
              }
              Spacer()
            }
          }
          .padding(24)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 340)

        VStack(alignment: .leading, spacing: 24) {
          if let overview = series.overview, !overview.isEmpty {
            Text(overview)
              .foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }

          if seasons.isEmpty {
            Text("No seasons cached for this show.")
              .foregroundStyle(.secondary)
          } else if seasons.allSatisfy({ episodes(in: $0).isEmpty }) {
            Text(searchText.isEmpty ? "No episodes cached for this show." : "No matching episodes.")
              .foregroundStyle(.secondary)
          } else {
            ForEach(seasons) { season in
              let seasonEpisodes = episodes(in: season)
              if !seasonEpisodes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                  HStack(spacing: 8) {
                    Text(seasonTitle(season))
                      .font(.title3.bold())
                    seasonActions(for: season)
                    Spacer()
                  }
                  .padding(.bottom, 4)

                  ForEach(seasonEpisodes) { episode in
                    EpisodeRow(episode: episode)
                  }
                }
                .padding(.bottom, 8)
              }
            }
          }
        }
        .padding(24)
      }
    }
  }
}

struct EpisodeRow: View {
  @EnvironmentObject private var app: AppModel
  let episode: MediaItem
  @State private var hovered = false

  private var progress: Double {
    guard !episode.userData.played, let runtime = episode.runtimeTicks, runtime > 0 else { return 0 }
    return min(1, Double(episode.userData.positionTicks) / Double(runtime))
  }

  var body: some View {
    HStack(spacing: 14) {
      Button {
        app.openDetail(episode)
      } label: {
        HStack(spacing: 14) {
          Text(episode.indexNumber.map(String.init) ?? "–")
            .font(.headline.monospacedDigit())
            .foregroundStyle(.secondary)
            .frame(width: 28, alignment: .trailing)

          CachedImage(itemId: episode.id, tag: episode.imageTag, kind: .primary, maxWidth: 400)
            .frame(width: 120, height: 68)

          VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
              Text(episode.name)
                .font(.body)
                .lineLimit(1)
              if episode.userData.played {
                SeenBadge()
              }
              if app.downloadSnapshot(for: episode.id)?.state == .completed {
                DownloadedBadge()
              }
            }
            HStack(spacing: 8) {
              if let runtime = formatRuntime(episode.runtimeTicks) {
                Text(runtime)
              }
              if !episode.videoSummary.isEmpty {
                Text(episode.videoSummary)
              }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            if progress > 0 {
              ProgressView(value: progress)
                .tint(.accentColor)
                .frame(width: 180)
            }
          }
          Spacer(minLength: 0)
          Image(systemName: "chevron.right")
            .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)

      Button {
        app.play(episode)
      } label: {
        Image(systemName: "play.fill")
          .frame(width: 26, height: 26)
      }
      .buttonStyle(.bordered)
      .controlSize(.small)
      .accessibilityLabel("Play")

      Button {
        if episode.userData.played {
          app.markUnseen(episode)
        } else {
          app.markSeen(episode)
        }
      } label: {
        Image(systemName: episode.userData.played ? "eye.slash" : "eye")
          .frame(width: 26, height: 26)
      }
      .buttonStyle(.bordered)
      .controlSize(.small)
      .help(episode.userData.played ? "Mark as unseen" : "Mark as seen")
      .accessibilityLabel(episode.userData.played ? "Mark as unseen" : "Mark as seen")

      if let snapshot = app.downloadSnapshot(for: episode.id) {
        if snapshot.state != .completed {
          Text(downloadStateLabel(snapshot.state))
            .font(.caption2.weight(.semibold))
            .foregroundStyle(downloadStateColor(snapshot.state))
        }
        Button {
          app.deleteDownload(episode.id)
        } label: {
          Image(systemName: "trash")
            .frame(width: 26, height: 26)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .help(snapshot.state == .completed ? "Remove download" : "Cancel download")
        .accessibilityLabel(snapshot.state == .completed ? "Remove download" : "Cancel download")
      } else {
        Button {
          app.enqueueDownload(episode)
        } label: {
          Image(systemName: "arrow.down.circle")
            .frame(width: 26, height: 26)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityLabel("Download")
      }
    }
    .padding(.vertical, 4)
    .padding(.horizontal, 8)
    .background(hovered ? Color.primary.opacity(0.06) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
    .onHover { hovered = $0 }
  }
}

// MARK: - Item detail

struct ItemDetailView: View {
  @EnvironmentObject private var app: AppModel
  @Environment(\.dismiss) private var dismiss
  let itemId: String

  private var item: MediaItem? {
    app.library?.item(id: itemId) ?? (app.selectedItem?.id == itemId ? app.selectedItem : nil)
  }

  var body: some View {
    Group {
      if let item {
        content(for: item)
      } else {
        ContentUnavailableView("Item unavailable", systemImage: "questionmark.circle")
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button("Close") { dismiss() }
          .keyboardShortcut(.cancelAction)
      }
    }
  }

  private func content(for item: MediaItem) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 0) {
        ZStack(alignment: .bottomLeading) {
          let backdrop = backdropArtwork(item, library: app.library)
          CachedImage(
            itemId: backdrop.id,
            tag: backdrop.tag,
            kind: .backdrop,
            maxWidth: 1280
          )
          .frame(maxWidth: .infinity)
          .frame(height: 260)

          LinearGradient(
            colors: [.clear, Color.black.opacity(0.8)],
            startPoint: .top,
            endPoint: .bottom
          )
          .frame(height: 260)

          VStack(alignment: .leading, spacing: 4) {
            if let series = item.seriesName {
              Text(series)
                .font(.headline)
                .foregroundStyle(.white.opacity(0.8))
            }
            Text(item.name)
              .font(.system(size: 30, weight: .bold))
              .foregroundStyle(.white)
              .lineLimit(2)
              .fixedSize(horizontal: false, vertical: true)
          }
          .padding(24)
        }
        .frame(height: 260)
        .clipped()

        HStack(alignment: .top, spacing: 24) {
          let poster = posterArtwork(item, library: app.library)
          ZStack(alignment: .topTrailing) {
            CachedImage(itemId: poster.id, tag: poster.tag, kind: .primary, maxWidth: 400)
            VStack(alignment: .trailing, spacing: 4) {
              if app.isFullyDownloaded(item) {
                DownloadedBadge(onArtwork: true)
              }
              if item.userData.played {
                SeenBadge(onArtwork: true)
              }
            }
            .padding(6)
          }
          .frame(width: 160, height: 240)
          .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
          .shadow(radius: 6)

          VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
              if let year = item.productionYear { Text(String(year)) }
              if let rating = item.officialRating { Text(rating) }
              if let runtime = formatRuntime(item.runtimeTicks) { Text(runtime) }
              if let code = episodeCode(item) { Text(code) }
              if item.userData.played {
                SeenBadge()
              }
              if app.isFullyDownloaded(item) {
                DownloadedBadge()
              }
            }
            .font(.callout)
            .foregroundStyle(.secondary)

            HStack(spacing: 8) {
              if !item.videoSummary.isEmpty {
                Text(item.videoSummary)
              }
              if !item.audioSummary.isEmpty {
                Text(item.audioSummary)
              }
              if let size = formatBytes(item.sizeBytes) {
                Text(size)
              }
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            if let overview = item.overview, !overview.isEmpty {
              Text(overview)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
            }
          }
          Spacer()
        }
        .padding(24)

        playControls(for: item)
          .padding(.horizontal, 24)
          .padding(.bottom, 12)

        downloadControls(for: item)
          .padding(.horizontal, 24)
          .padding(.bottom, 24)
      }
    }
  }

  @ViewBuilder
  private func playControls(for item: MediaItem) -> some View {
    let startSeconds = PlaybackRules.startPositionSeconds(
      positionTicks: item.userData.positionTicks,
      durationTicks: item.runtimeTicks,
      played: item.userData.played,
      resume: true
    )
    HStack(spacing: 10) {
      Button {
        app.play(item)
      } label: {
        Label(
          startSeconds > 0 ? "Resume from \(formatTime(startSeconds))" : "Play",
          systemImage: "play.fill"
        )
      }
      .buttonStyle(.borderedProminent)
      .controlSize(.large)

      if startSeconds > 0 {
        Button("Play from beginning") {
          app.play(item, resume: false)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
      }

      if item.type == .movie || item.type == .episode {
        Button {
          if item.userData.played {
            app.markUnseen(item)
          } else {
            app.markSeen(item)
          }
        } label: {
          Label(
            item.userData.played ? "Unseen" : "Seen",
            systemImage: item.userData.played ? "eye.slash" : "eye"
          )
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
      }

      Spacer()
    }
  }

  @ViewBuilder
  private func downloadControls(for item: MediaItem) -> some View {
    if let snapshot = app.downloadSnapshot(for: item.id) {
      HStack(spacing: 10) {
        Text(downloadStateLabel(snapshot.state))
          .font(.callout)
          .foregroundStyle(downloadStateColor(snapshot.state))

        if snapshot.state == .downloading || snapshot.state == .queued || snapshot.state == .paused {
          ProgressView(value: snapshot.progress)
            .frame(width: 180)
          Text("\(formatBytes(snapshot.bytesDownloaded) ?? "0") / \(formatBytes(snapshot.totalBytes) ?? "?")")
            .font(.caption)
            .foregroundStyle(.secondary)
        }

        Spacer()

        switch snapshot.state {
        case .queued, .downloading:
          Button("Pause") { app.pauseDownload(item.id) }
          Button("Cancel", role: .destructive) { app.deleteDownload(item.id) }
        case .paused:
          Button("Resume") { app.resumeDownload(item.id) }
          Button("Cancel", role: .destructive) { app.deleteDownload(item.id) }
        case .failed:
          Button("Retry") { app.resumeDownload(item.id) }
          Button("Remove", role: .destructive) { app.deleteDownload(item.id) }
        case .completed:
          Button("Delete", role: .destructive) { app.deleteDownload(item.id) }
        }
      }
      .buttonStyle(.bordered)
      .controlSize(.small)

      if let error = snapshot.error {
        Text(error)
          .font(.caption)
          .foregroundStyle(.red)
      }
    } else {
      HStack(spacing: 10) {
        Button {
          app.enqueueDownload(item)
        } label: {
          Label("Download", systemImage: "arrow.down.circle")
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.regular)
        Text("Available offline after download.")
          .font(.caption)
          .foregroundStyle(.secondary)
        Spacer()
      }
    }
  }
}

func downloadStateLabel(_ state: DownloadState) -> String {
  switch state {
  case .queued: return "Queued"
  case .downloading: return "Downloading"
  case .paused: return "Paused"
  case .completed: return "Downloaded"
  case .failed: return "Failed"
  }
}

func downloadStateColor(_ state: DownloadState) -> Color {
  switch state {
  case .completed: return .green
  case .failed: return .red
  case .paused: return .orange
  case .queued, .downloading: return .accentColor
  }
}

// MARK: - Downloads

enum DownloadFilter: String, CaseIterable, Identifiable {
  case all
  case active
  case completed

  var id: String { rawValue }

  var title: String {
    switch self {
    case .all: return "All"
    case .active: return "Active"
    case .completed: return "Completed"
    }
  }
}

struct DownloadsView: View {
  @EnvironmentObject private var app: AppModel
  let searchText: String
  @State private var filter: DownloadFilter = .all

  private struct DownloadSection: Identifiable {
    let kind: DownloadGroup.Kind
    let title: String
    let groups: [DownloadGroup]

    var id: DownloadGroup.Kind { kind }
  }

  private var stateFiltered: [DownloadSnapshot] {
    app.downloads.filter { snapshot in
      switch filter {
      case .all: return true
      case .active: return snapshot.state != .completed
      case .completed: return snapshot.state == .completed
      }
    }
  }

  private var sections: [DownloadSection] {
    let groups = DownloadGrouping.groups(
      downloads: stateFiltered,
      items: app.library?.itemsById ?? [:],
      searchText: searchText
    )
    return DownloadGroup.Kind.allCases.compactMap { kind in
      let matching = groups.filter { $0.kind == kind }
      guard !matching.isEmpty else { return nil }
      return DownloadSection(kind: kind, title: sectionTitle(for: kind), groups: matching)
    }
  }

  private func sectionTitle(for kind: DownloadGroup.Kind) -> String {
    switch kind {
    case .series: return "Shows"
    case .album: return "Music"
    case .movie: return "Movies"
    case .other: return "Other"
    }
  }

  private var totalBytes: Int64 {
    app.downloads.filter { $0.state == .completed }.reduce(0) { $0 + $1.totalBytes }
  }

  var body: some View {
    let downloadSections = sections
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        HStack(alignment: .firstTextBaseline) {
          Text("Downloads")
            .font(.largeTitle.bold())
          Spacer()
          if totalBytes > 0, let formatted = formatBytes(totalBytes) {
            Text("\(formatted) on disk")
              .font(.callout)
              .foregroundStyle(.secondary)
          }
        }

        Picker("Filter", selection: $filter) {
          ForEach(DownloadFilter.allCases) { item in
            Text(item.title).tag(item)
          }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .frame(width: 280)

        if downloadSections.isEmpty {
          ContentUnavailableView(
            app.downloads.isEmpty ? "No downloads yet" : "Nothing here",
            systemImage: "arrow.down.circle",
            description: Text(
              app.downloads.isEmpty
                ? "Items you download will be available offline here."
                : "No downloads match this filter."
            )
          )
          .frame(maxWidth: .infinity, minHeight: 320)
        } else {
          LazyVStack(alignment: .leading, spacing: 24) {
            ForEach(downloadSections) { section in
              VStack(alignment: .leading, spacing: 10) {
                Text(section.title)
                  .font(.title2.bold())

                if section.kind == .series || section.kind == .album {
                  ForEach(section.groups) { group in
                    DownloadGroupCard(group: group)
                  }
                } else {
                  ForEach(section.groups) { group in
                    ForEach(group.entries) { entry in
                      DownloadRow(entry: entry)
                    }
                  }
                }
              }
            }
          }
        }
      }
      .padding(24)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

struct DownloadGroupCard: View {
  @EnvironmentObject private var app: AppModel
  let group: DownloadGroup
  @State private var expanded = false

  private var artwork: (id: String, tag: String?) {
    if let parent = group.parent {
      return group.kind == .album
        ? albumArtwork(parent, library: app.library)
        : posterArtwork(parent, library: app.library)
    }
    if let item = group.entries.first?.item {
      return group.kind == .album
        ? albumArtwork(item, library: app.library)
        : posterArtwork(item, library: app.library)
    }
    return (group.entries.first?.id ?? group.id, nil)
  }

  private var artworkSize: CGSize {
    group.kind == .album ? CGSize(width: 52, height: 52) : CGSize(width: 40, height: 60)
  }

  private var summary: String {
    let count = group.itemCount
    let noun: String
    switch group.kind {
    case .series: noun = count == 1 ? "episode" : "episodes"
    case .album: noun = count == 1 ? "track" : "tracks"
    case .movie, .other: noun = count == 1 ? "item" : "items"
    }
    var parts = ["\(count) \(noun)"]
    if let bytes = formatBytes(group.isComplete ? group.totalBytes : group.bytesDownloaded) {
      parts.append(bytes)
    }
    return parts.joined(separator: " · ")
  }

  private var entryIds: [String] {
    group.entries.map(\.id)
  }

  private var pausableIds: [String] {
    group.entries
      .filter { $0.snapshot.state == .queued || $0.snapshot.state == .downloading }
      .map(\.id)
  }

  private var resumableIds: [String] {
    group.entries
      .filter { $0.snapshot.state == .paused || $0.snapshot.state == .failed }
      .map(\.id)
  }

  private var progressTint: Color {
    if group.hasFailure { return .red }
    if group.activeCount > 0 { return .accentColor }
    if group.pausedCount > 0 { return .orange }
    return .accentColor
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 12) {
        Button {
          withAnimation(.easeOut(duration: 0.16)) { expanded.toggle() }
        } label: {
          HStack(spacing: 12) {
            Image(systemName: "chevron.right")
              .font(.caption.weight(.bold))
              .foregroundStyle(.secondary)
              .rotationEffect(expanded ? .degrees(90) : .zero)
              .frame(width: 10)

            CachedImage(itemId: artwork.id, tag: artwork.tag, kind: .primary, maxWidth: 400)
              .frame(width: artworkSize.width, height: artworkSize.height)

            VStack(alignment: .leading, spacing: 3) {
              Text(group.title)
                .font(.headline)
                .lineLimit(1)
              if let subtitle = group.subtitle {
                Text(subtitle)
                  .font(.caption)
                  .foregroundStyle(.secondary)
                  .lineLimit(1)
              }
              Text(summary)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
          }
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(expanded ? "Collapse \(group.title)" : "Expand \(group.title)")

        status

        Menu {
          menu
        } label: {
          Image(systemName: "ellipsis.circle")
            .frame(width: 24, height: 24)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Download options")
        .accessibilityLabel("Download options")
      }
      .padding(12)

      if !group.isComplete {
        ProgressView(value: group.progress)
          .tint(progressTint)
          .padding(.horizontal, 12)
          .padding(.bottom, 10)
      }

      if expanded {
        Divider()
          .padding(.leading, 34)
        VStack(spacing: 0) {
          ForEach(group.entries) { entry in
            DownloadEntryRow(entry: entry, kind: group.kind)
            if entry.id != group.entries.last?.id {
              Divider()
                .padding(.leading, 48)
            }
          }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
      }
    }
    .background(.quaternary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
  }

  @ViewBuilder
  private var status: some View {
    if group.isComplete {
      DownloadedBadge()
    } else if group.hasFailure {
      Text("\(group.failedCount) failed")
        .font(.caption.weight(.semibold))
        .foregroundStyle(.red)
    } else if group.activeCount > 0 {
      Text(group.activeCount == group.itemCount ? "Downloading" : "\(group.completedCount) of \(group.itemCount)")
        .font(.caption.weight(.semibold))
        .foregroundStyle(Color.accentColor)
    } else if group.pausedCount > 0 {
      Text("Paused")
        .font(.caption.weight(.semibold))
        .foregroundStyle(.orange)
    } else {
      Text("\(group.completedCount) of \(group.itemCount)")
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
    }
  }

  @ViewBuilder
  private var menu: some View {
    if group.activeCount > 0 {
      Button("Pause All") { app.pauseDownloads(pausableIds) }
    }
    if group.pausedCount > 0 || group.failedCount > 0 {
      Button("Resume All") { app.resumeDownloads(resumableIds) }
    }
    if group.activeCount > 0 || group.pausedCount > 0 || group.failedCount > 0 {
      Divider()
    }
    Button("Remove Downloads", role: .destructive) { app.deleteDownloads(entryIds) }
  }
}

struct DownloadEntryRow: View {
  @EnvironmentObject private var app: AppModel
  let entry: DownloadEntry
  let kind: DownloadGroup.Kind
  @State private var hovered = false

  private var item: MediaItem? { entry.item }
  private var snapshot: DownloadSnapshot { entry.snapshot }

  private var artwork: (id: String, tag: String?) {
    guard let item else { return (entry.id, nil) }
    return kind == .album
      ? albumArtwork(item, library: app.library)
      : posterArtwork(item, library: app.library)
  }

  private var artworkSize: CGSize {
    kind == .album ? CGSize(width: 36, height: 36) : CGSize(width: 64, height: 36)
  }

  private var code: String? {
    guard let item else { return nil }
    switch item.type {
    case .episode:
      guard let season = item.parentIndexNumber, let episode = item.indexNumber else { return nil }
      return "S\(season) E\(episode)"
    case .audio:
      return item.indexNumber.map(String.init)
    case .movie, .series, .season, .musicAlbum:
      return nil
    }
  }

  var body: some View {
    HStack(spacing: 10) {
      Button {
        if let item { app.openDetail(item) }
      } label: {
        HStack(spacing: 10) {
          Text(code ?? "–")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .frame(width: 46, alignment: .trailing)

          CachedImage(itemId: artwork.id, tag: artwork.tag, kind: .primary, maxWidth: 400)
            .frame(width: artworkSize.width, height: artworkSize.height)

          VStack(alignment: .leading, spacing: 3) {
            Text(item?.name ?? entry.id)
              .font(.body)
              .lineLimit(1)
            HStack(spacing: 8) {
              Text(downloadStateLabel(snapshot.state))
                .font(.caption)
                .foregroundStyle(downloadStateColor(snapshot.state))
              Text("\(formatBytes(snapshot.bytesDownloaded) ?? "0") / \(formatBytes(snapshot.totalBytes) ?? "?")")
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            if snapshot.state != .completed {
              ProgressView(value: snapshot.progress)
                .tint(downloadStateColor(snapshot.state))
                .frame(maxWidth: 220)
            }
            if let error = snapshot.error {
              Text(error)
                .font(.caption)
                .foregroundStyle(.red)
                .lineLimit(1)
            }
          }
          Spacer(minLength: 8)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(item == nil)

      HStack(spacing: 6) {
        switch snapshot.state {
        case .queued, .downloading:
          iconButton("pause.fill", help: "Pause") { app.pauseDownload(entry.id) }
          iconButton("xmark", help: "Cancel") { app.deleteDownload(entry.id) }
        case .paused:
          iconButton("play.fill", help: "Resume") { app.resumeDownload(entry.id) }
          iconButton("xmark", help: "Cancel") { app.deleteDownload(entry.id) }
        case .failed:
          iconButton("arrow.clockwise", help: "Retry") { app.resumeDownload(entry.id) }
          iconButton("trash", help: "Remove") { app.deleteDownload(entry.id) }
        case .completed:
          if let item {
            iconButton("play.fill", help: "Play") { app.playDownload(item) }
          }
          iconButton("trash", help: "Remove download") { app.deleteDownload(entry.id) }
        }
      }
    }
    .padding(.vertical, 4)
    .padding(.horizontal, 6)
    .background(
      hovered ? Color.primary.opacity(0.06) : Color.clear,
      in: RoundedRectangle(cornerRadius: 8)
    )
    .onHover { hovered = $0 }
  }

  private func iconButton(
    _ systemImage: String,
    help: String,
    action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Image(systemName: systemImage)
        .frame(width: 24, height: 24)
    }
    .buttonStyle(.bordered)
    .controlSize(.small)
    .help(help)
    .accessibilityLabel(help)
  }
}

struct DownloadRow: View {
  @EnvironmentObject private var app: AppModel
  let entry: DownloadEntry
  @State private var hovered = false

  private var snapshot: DownloadSnapshot { entry.snapshot }
  private var item: MediaItem? { entry.item }

  private var artwork: (id: String, tag: String?) {
    if let item {
      return posterArtwork(item, library: app.library)
    }
    return (snapshot.itemId, nil)
  }

  var body: some View {
    HStack(spacing: 14) {
      Button {
        if let item { app.openDetail(item) }
      } label: {
        HStack(spacing: 14) {
          CachedImage(itemId: artwork.id, tag: artwork.tag, kind: .primary, maxWidth: 400)
            .frame(width: 80, height: 120)

          VStack(alignment: .leading, spacing: 6) {
            Text(item?.name ?? snapshot.itemId)
              .font(.headline)
              .lineLimit(2)
            if let series = item?.seriesName {
              Text(series)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
              Text(downloadStateLabel(snapshot.state))
                .font(.caption)
                .foregroundStyle(downloadStateColor(snapshot.state))
              Text("\(formatBytes(snapshot.bytesDownloaded) ?? "0") / \(formatBytes(snapshot.totalBytes) ?? "?")")
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            ProgressView(value: snapshot.progress)
              .tint(downloadStateColor(snapshot.state))
              .frame(maxWidth: 320)
            if let error = snapshot.error {
              Text(error)
                .font(.caption)
                .foregroundStyle(.red)
                .lineLimit(2)
            }
          }
          Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .disabled(item == nil)

      HStack(spacing: 8) {
        switch snapshot.state {
        case .queued, .downloading:
          Button("Pause") { app.pauseDownload(snapshot.itemId) }
          Button("Cancel", role: .destructive) { app.deleteDownload(snapshot.itemId) }
        case .paused:
          Button("Resume") { app.resumeDownload(snapshot.itemId) }
          Button("Cancel", role: .destructive) { app.deleteDownload(snapshot.itemId) }
        case .failed:
          Button("Retry") { app.resumeDownload(snapshot.itemId) }
          Button("Remove", role: .destructive) { app.deleteDownload(snapshot.itemId) }
        case .completed:
          if let item {
            Button("Play") { app.playDownload(item) }
          }
          Button("Delete", role: .destructive) { app.deleteDownload(snapshot.itemId) }
        }
      }
      .buttonStyle(.bordered)
      .controlSize(.small)
    }
    .padding(12)
    .background(
      RoundedRectangle(cornerRadius: 10, style: .continuous)
        .fill(hovered ? AnyShapeStyle(Color.primary.opacity(0.08)) : AnyShapeStyle(.quaternary))
    )
    .onHover { hovered = $0 }
  }
}
