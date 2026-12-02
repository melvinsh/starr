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

// MARK: - Poster card

struct PosterCard: View {
  @EnvironmentObject private var app: AppModel
  let item: MediaItem
  var width: CGFloat = 160
  var height: CGFloat = 240
  var onTap: (() -> Void)? = nil

  private var artwork: (id: String, tag: String?) {
    if item.imageTag == nil, let seriesId = item.seriesId,
      let series = app.library?.item(id: seriesId), series.imageTag != nil
    {
      return (seriesId, series.imageTag)
    }
    return (item.id, item.imageTag)
  }

  private var progress: Double {
    guard item.type != .series, let runtime = item.runtimeTicks, runtime > 0 else { return 0 }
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
    }
  }

  var body: some View {
    Button {
      if let onTap {
        onTap()
      } else {
        app.openDetail(item)
      }
    } label: {
      VStack(alignment: .leading, spacing: 6) {
        ZStack(alignment: .bottomLeading) {
          CachedImage(
            itemId: artwork.id,
            tag: artwork.tag,
            kind: .primary,
            maxWidth: 400
          )
          .frame(width: width, height: height)

          if progress > 0 {
            ProgressView(value: progress)
              .progressViewStyle(.linear)
              .tint(.accentColor)
              .padding(.horizontal, 8)
              .padding(.bottom, 8)
          }
        }
        Text(item.name)
          .font(.callout)
          .lineLimit(2)
          .foregroundStyle(.primary)
        if let subtitle {
          Text(subtitle)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
      }
      .frame(width: width, alignment: .leading)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }
}

// MARK: - Home

struct HomeView: View {
  @EnvironmentObject private var app: AppModel
  let searchText: String

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 32) {
        Text("Home")
          .font(.largeTitle.bold())

        if let library = app.library {
          mediaRow("Continue Watching", items: library.continueWatching.filter { matches($0, searchText) })
          mediaRow("Recently Added", items: library.recent.filter { matches($0, searchText) })
        } else {
          ProgressView("Loading library…")
            .frame(maxWidth: .infinity, minHeight: 240)
        }
      }
      .padding(24)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private func mediaRow(_ title: String, items: [MediaItem]) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(title)
        .font(.title2.bold())
      if items.isEmpty {
        Text(searchText.isEmpty ? "Nothing here yet." : "No matches.")
          .foregroundStyle(.secondary)
          .padding(.vertical, 24)
      } else {
        ScrollView(.horizontal, showsIndicators: false) {
          LazyHStack(alignment: .top, spacing: 16) {
            ForEach(items) { item in
              PosterCard(item: item)
            }
          }
          .padding(.vertical, 2)
        }
      }
    }
  }
}

// MARK: - Movies

struct MoviesView: View {
  @EnvironmentObject private var app: AppModel
  let searchText: String

  private var items: [MediaItem] {
    (app.library?.movies ?? []).filter { matches($0, searchText) }
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        Text("Movies")
          .font(.largeTitle.bold())

        if items.isEmpty {
          ContentUnavailableView(
            searchText.isEmpty ? "No movies" : "No matches",
            systemImage: "film",
            description: Text(searchText.isEmpty ? "Sync your library to see movies." : "Try another search.")
          )
          .frame(maxWidth: .infinity, minHeight: 320)
        } else {
          LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 160), spacing: 20)],
            alignment: .leading,
            spacing: 24
          ) {
            ForEach(items) { item in
              PosterCard(item: item)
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
  @State private var selectedSeriesId: String?

  private var items: [MediaItem] {
    (app.library?.series ?? []).filter { matches($0, searchText) }
  }

  var body: some View {
    Group {
      if let selectedSeriesId, let series = app.library?.item(id: selectedSeriesId) {
        SeriesDetailView(series: series) {
          self.selectedSeriesId = nil
        }
      } else {
        ScrollView {
          VStack(alignment: .leading, spacing: 20) {
            Text("Shows")
              .font(.largeTitle.bold())

            if items.isEmpty {
              ContentUnavailableView(
                searchText.isEmpty ? "No shows" : "No matches",
                systemImage: "tv",
                description: Text(searchText.isEmpty ? "Sync your library to see shows." : "Try another search.")
              )
              .frame(maxWidth: .infinity, minHeight: 320)
            } else {
              LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 160), spacing: 20)],
                alignment: .leading,
                spacing: 24
              ) {
                ForEach(items) { series in
                  PosterCard(item: series) {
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
  }
}

// MARK: - Series detail

struct SeriesDetailView: View {
  @EnvironmentObject private var app: AppModel
  let series: MediaItem
  let onBack: () -> Void

  private var seasons: [MediaItem] {
    app.library?.seasonsBySeries[series.id] ?? []
  }

  private func episodes(in season: MediaItem) -> [MediaItem] {
    app.library?.episodesBySeason[season.id] ?? []
  }

  private var backdrop: (id: String, tag: String?) {
    if let tag = series.backdropTag { return (series.id, tag) }
    return (series.id, nil)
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
          .frame(height: 260)

          LinearGradient(
            colors: [.clear, Color.black.opacity(0.75)],
            startPoint: .top,
            endPoint: .bottom
          )
          .frame(height: 260)

          HStack(alignment: .bottom, spacing: 20) {
            CachedImage(itemId: series.id, tag: series.imageTag, kind: .primary, maxWidth: 400)
              .frame(width: 140, height: 210)
              .shadow(radius: 8)

            VStack(alignment: .leading, spacing: 8) {
              Text(series.name)
                .font(.system(size: 32, weight: .bold))
                .foregroundStyle(.white)
              HStack(spacing: 8) {
                if let year = series.productionYear {
                  Text(String(year))
                }
                if let rating = series.officialRating {
                  Text(rating)
                }
                Text("\(seasons.count) season\(seasons.count == 1 ? "" : "s")")
              }
              .font(.callout)
              .foregroundStyle(.white.opacity(0.75))
            }
            Spacer()
          }
          .padding(24)
        }
        .frame(height: 260)
        .clipped()

        VStack(alignment: .leading, spacing: 24) {
          HStack(spacing: 10) {
            Button {
              onBack()
            } label: {
              Label("All Shows", systemImage: "chevron.left")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            Spacer()
          }

          if let overview = series.overview, !overview.isEmpty {
            Text(overview)
              .foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
          }

          if seasons.isEmpty {
            Text("No seasons cached for this show.")
              .foregroundStyle(.secondary)
          } else {
            ForEach(seasons) { season in
              VStack(alignment: .leading, spacing: 8) {
                Text(season.name ?? "Season \(season.indexNumber ?? 0)")
                  .font(.title3.bold())

                ForEach(episodes(in: season)) { episode in
                  EpisodeRow(episode: episode)
                  Divider()
                }
              }
              .padding(.bottom, 8)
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

  private var progress: Double {
    guard let runtime = episode.runtimeTicks, runtime > 0 else { return 0 }
    return min(1, Double(episode.userData.positionTicks) / Double(runtime))
  }

  var body: some View {
    Button {
      app.openDetail(episode)
    } label: {
      HStack(spacing: 14) {
        Text("\(episode.indexNumber ?? 0)")
          .font(.headline.monospacedDigit())
          .foregroundStyle(.secondary)
          .frame(width: 28, alignment: .trailing)

        CachedImage(itemId: episode.id, tag: episode.imageTag, kind: .primary, maxWidth: 400)
          .frame(width: 120, height: 68)

        VStack(alignment: .leading, spacing: 4) {
          Text(episode.name)
            .font(.body)
            .lineLimit(1)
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
        Spacer()
        Button {
          app.play(episode)
        } label: {
          Image(systemName: "play.fill")
            .frame(width: 26, height: 26)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)

        if app.downloadSnapshot(for: episode.id) == nil {
          Button {
            app.enqueueDownload(episode)
          } label: {
            Image(systemName: "arrow.down.circle")
              .frame(width: 26, height: 26)
          }
          .buttonStyle(.bordered)
          .controlSize(.small)
        }
        Image(systemName: "chevron.right")
          .foregroundStyle(.tertiary)
      }
      .padding(.vertical, 6)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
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
          CachedImage(
            itemId: item.seriesId ?? item.id,
            tag: item.backdropTag,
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
          }
          .padding(24)
        }
        .frame(height: 260)
        .clipped()

        HStack(alignment: .top, spacing: 24) {
          CachedImage(itemId: item.id, tag: item.imageTag, kind: .primary, maxWidth: 400)
            .frame(width: 160, height: 240)
            .shadow(radius: 6)

          VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
              if let year = item.productionYear { Text(String(year)) }
              if let rating = item.officialRating { Text(rating) }
              if let runtime = formatRuntime(item.runtimeTicks) { Text(runtime) }
              if let code = episodeCode(item) { Text(code) }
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

      if app.playback?.isLocalPlayback == true {
        Label("Offline copy", systemImage: "arrow.down.circle.fill")
          .font(.caption)
          .foregroundStyle(.green)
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

  private var filtered: [DownloadSnapshot] {
    app.downloads.filter { snapshot in
      switch filter {
      case .all: break
      case .active:
        if snapshot.state == .completed { return false }
      case .completed:
        if snapshot.state != .completed { return false }
      }
      guard !searchText.isEmpty else { return true }
      guard let item = app.library?.item(id: snapshot.itemId) else { return false }
      return matches(item, searchText)
    }
  }

  private var totalBytes: Int64 {
    app.downloads.filter { $0.state == .completed }.reduce(0) { $0 + $1.totalBytes }
  }

  var body: some View {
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

        if filtered.isEmpty {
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
          LazyVStack(spacing: 12) {
            ForEach(filtered) { snapshot in
              DownloadRow(snapshot: snapshot)
            }
          }
        }
      }
      .padding(24)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

struct DownloadRow: View {
  @EnvironmentObject private var app: AppModel
  let snapshot: DownloadSnapshot

  private var item: MediaItem? {
    app.library?.item(id: snapshot.itemId)
  }

  private var artwork: (id: String, tag: String?) {
    if let item {
      return (item.seriesId ?? item.id, item.imageTag)
    }
    return (snapshot.itemId, nil)
  }

  var body: some View {
    HStack(spacing: 14) {
      CachedImage(itemId: artwork.id, tag: artwork.tag, kind: .primary, maxWidth: 400)
        .frame(width: 80, height: 120)

      VStack(alignment: .leading, spacing: 6) {
        Text(item?.name ?? snapshot.itemId)
          .font(.headline)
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
        }
      }

      Spacer()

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
          Button("Delete", role: .destructive) { app.deleteDownload(snapshot.itemId) }
        }
      }
      .buttonStyle(.bordered)
      .controlSize(.small)
    }
    .padding(12)
    .background(Color.gray.opacity(0.08))
    .clipShape(RoundedRectangle(cornerRadius: 10))
  }
}
