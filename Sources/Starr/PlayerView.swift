import AetherEngine
import AppKit
import StarrCore
import SwiftUI

struct PlayerView: View {
  @EnvironmentObject private var app: AppModel
  @ObservedObject var playback: PlaybackController
  @ObservedObject private var engine: AetherEngine
  @ObservedObject private var clock: PlaybackClock

  @State private var controlsVisible = true
  @State private var hideTask: Task<Void, Never>?
  @State private var keyMonitor: Any?

  init(playback: PlaybackController) {
    self.playback = playback
    let engine = playback.engine
    self.engine = engine
    self.clock = engine.clock
  }

  private var item: MediaItem? { playback.presentedItem }

  var body: some View {
    ZStack {
      Color.black.ignoresSafeArea()

      if let item {
        AetherPlayerSurface(engine: engine)
          .ignoresSafeArea()

        SubtitleOverlayView(engine: engine)
          .ignoresSafeArea()

        if !engine.hasFirstFrameReadyForDisplay, playback.loadError == nil {
          loadingOverlay(item)
        }

        if let error = playback.loadError {
          errorOverlay(error, item: item)
        } else if controlsVisible {
          chrome(item)
        }
      }
    }
    .onAppear {
      installKeyMonitor()
      showControls()
    }
    .onDisappear {
      removeKeyMonitor()
      hideTask?.cancel()
    }
    .onContinuousHover { phase in
      if case .active = phase {
        showControls()
      }
    }
  }

  private func loadingOverlay(_ item: MediaItem) -> some View {
    VStack(spacing: 14) {
      ProgressView()
        .controlSize(.large)
      Text(item.seriesName.map { "\($0) — \(item.name)" } ?? item.name)
        .font(.headline)
      Text("Direct play")
        .font(.caption)
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Color.black)
  }

  private func errorOverlay(_ message: String, item: MediaItem) -> some View {
    VStack(spacing: 16) {
      Image(systemName: "exclamationmark.triangle")
        .font(.system(size: 40))
        .foregroundStyle(.orange)
      Text("Playback failed")
        .font(.title2.bold())
      Text(message)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .frame(maxWidth: 520)
      HStack(spacing: 12) {
        Button("Retry") {
          if let session = app.session {
            playback.start(item: item, session: session, resume: true)
          }
        }
        .buttonStyle(.borderedProminent)
        Button("Close") {
          playback.close()
        }
      }
    }
    .padding(40)
    .background(Color.black.opacity(0.85))
    .clipShape(RoundedRectangle(cornerRadius: 16))
  }

  private func chrome(_ item: MediaItem) -> some View {
    VStack(spacing: 0) {
      HStack(alignment: .top) {
        VStack(alignment: .leading, spacing: 4) {
          if let series = item.seriesName {
            Text(series)
              .font(.headline)
          }
          Text(item.name)
            .font(.title3.weight(.semibold))
          if let code = episodeCode(item) {
            Text(code)
              .font(.caption)
              .foregroundStyle(.white.opacity(0.7))
          }
        }
        Spacer()
        Button {
          playback.close()
        } label: {
          Image(systemName: "xmark")
            .font(.system(size: 16, weight: .semibold))
            .padding(8)
        }
        .buttonStyle(.plain)
        .background(.black.opacity(0.35), in: Circle())
      }
      .padding(20)
      .background(
        LinearGradient(
          colors: [.black.opacity(0.75), .clear],
          startPoint: .top,
          endPoint: .bottom
        )
      )

      Spacer()

      TransportBar(playback: playback, engine: engine, clock: clock)
        .padding(20)
        .background(
          LinearGradient(
            colors: [.clear, .black.opacity(0.8)],
            startPoint: .top,
            endPoint: .bottom
          )
        )
    }
    .transition(.opacity)
  }

  private func showControls() {
    controlsVisible = true
    hideTask?.cancel()
    hideTask = Task {
      try? await Task.sleep(for: .seconds(3))
      guard !Task.isCancelled else { return }
      withAnimation(.easeOut(duration: 0.25)) {
        controlsVisible = false
      }
    }
  }

  private func installKeyMonitor() {
    guard keyMonitor == nil else { return }
    keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
      let keyCode = event.keyCode
      let hasCommand = event.modifierFlags.contains(.command)
      let handled = MainActor.assumeIsolated {
        handleKeyCode(keyCode, hasCommand: hasCommand)
      }
      return handled ? nil : event
    }
  }

  private func removeKeyMonitor() {
    if let keyMonitor {
      NSEvent.removeMonitor(keyMonitor)
      self.keyMonitor = nil
    }
  }

  private func handleKeyCode(_ keyCode: UInt16, hasCommand: Bool) -> Bool {
    if hasCommand { return false }
    switch keyCode {
    case 49: // space
      engine.togglePlayPause()
      return true
    case 123: // left
      seek(by: -10)
      return true
    case 124: // right
      seek(by: 10)
      return true
    case 3: // f
      NSApp.keyWindow?.toggleFullScreen(nil)
      return true
    case 53: // escape
      if NSApp.keyWindow?.styleMask.contains(.fullScreen) == true {
        NSApp.keyWindow?.toggleFullScreen(nil)
      } else {
        playback.close()
      }
      return true
    default:
      return false
    }
  }

  private func seek(by delta: Double) {
    let target = max(0, min(engine.duration, clock.currentTime + delta))
    Task { await engine.seek(to: target) }
  }
}

// MARK: - Transport

struct TransportBar: View {
  @ObservedObject var playback: PlaybackController
  @ObservedObject var engine: AetherEngine
  @ObservedObject var clock: PlaybackClock

  @State private var scrubValue: Double = 0
  @State private var isScrubbing = false
  @State private var showInfo = false
  @State private var selectedSubtitle: Int?

  private var duration: Double {
    max(engine.duration, 1)
  }

  private var bufferedFraction: Double {
    guard duration > 0 else { return 0 }
    return min(1, max(0, clock.bufferedPosition / duration))
  }

  var body: some View {
    VStack(spacing: 10) {
      HStack(spacing: 12) {
        Text(formatTime(displayTime))
          .font(.caption.monospacedDigit())
          .foregroundStyle(.white.opacity(0.85))
          .frame(width: 52, alignment: .trailing)

        ZStack(alignment: .leading) {
          Capsule()
            .fill(.white.opacity(0.15))
            .frame(height: 4)
          GeometryReader { geometry in
            Capsule()
              .fill(.white.opacity(0.35))
              .frame(width: geometry.size.width * bufferedFraction, height: 4)
          }
          .frame(height: 4)

          Slider(
            value: Binding(
              get: { isScrubbing ? scrubValue : clock.currentTime },
              set: { value in
                scrubValue = value
                isScrubbing = true
              }
            ),
            in: 0...duration,
            onEditingChanged: { editing in
              if !editing, isScrubbing {
                let target = scrubValue
                isScrubbing = false
                Task { await engine.seek(to: target) }
              }
            }
          )
          .tint(.white)
        }

        Text(formatTime(engine.duration))
          .font(.caption.monospacedDigit())
          .foregroundStyle(.white.opacity(0.85))
          .frame(width: 52, alignment: .leading)
      }

      HStack(spacing: 16) {
        Button {
          seek(by: -10)
        } label: {
          Image(systemName: "gobackward.10")
        }
        .buttonStyle(.plain)

        Button {
          engine.togglePlayPause()
        } label: {
          Image(systemName: isPlaying ? "pause.fill" : "play.fill")
            .font(.system(size: 20, weight: .semibold))
            .frame(width: 34, height: 34)
        }
        .buttonStyle(.plain)
        .background(.white.opacity(0.12), in: Circle())

        Button {
          seek(by: 10)
        } label: {
          Image(systemName: "goforward.10")
        }
        .buttonStyle(.plain)

        Spacer()

        HStack(spacing: 6) {
          Image(systemName: "speaker.wave.2.fill")
            .font(.caption)
          Slider(
            value: Binding(
              get: { Double(engine.volume) },
              set: { engine.volume = Float($0) }
            ),
            in: 0...1
          )
          .frame(width: 90)
        }
        .foregroundStyle(.white.opacity(0.85))

        Menu {
          if engine.audioTracks.isEmpty {
            Text("No audio tracks")
          } else {
            ForEach(engine.audioTracks, id: \.id) { track in
              Button {
                engine.selectAudioTrack(index: track.id)
              } label: {
                Text(trackLabel(track))
              }
            }
          }
        } label: {
          Label("Audio", systemImage: "waveform")
            .labelStyle(.iconOnly)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()

        Menu {
          Button("Off") {
            selectedSubtitle = nil
            engine.clearSubtitle()
          }
          if !engine.subtitleTracks.isEmpty {
            Divider()
            ForEach(engine.subtitleTracks, id: \.id) { track in
              Button {
                selectedSubtitle = track.id
                engine.selectSubtitleTrack(index: track.id)
              } label: {
                Text(trackLabel(track))
              }
            }
          }
        } label: {
          Label("Subtitles", systemImage: "captions.bubble")
            .labelStyle(.iconOnly)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()

        Button {
          showInfo.toggle()
        } label: {
          Image(systemName: "info.circle")
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showInfo) {
          infoPopover
        }

        Button {
          NSApp.keyWindow?.toggleFullScreen(nil)
        } label: {
          Image(systemName: "arrow.up.left.and.arrow.down.right")
        }
        .buttonStyle(.plain)

        Button {
          playback.close()
        } label: {
          Image(systemName: "xmark.circle")
        }
        .buttonStyle(.plain)
      }
      .foregroundStyle(.white)
      .font(.system(size: 15, weight: .medium))
    }
  }

  private var displayTime: Double {
    isScrubbing ? scrubValue : clock.currentTime
  }

  private var isPlaying: Bool {
    engine.state == .playing
  }

  private var infoPopover: some View {
    VStack(alignment: .leading, spacing: 8) {
      infoRow("Route", engine.videoRoute.rawValue)
      infoRow("Audio delivery", engine.audioDelivery.rawValue)
      infoRow("Video", videoFormatLabel)
      infoRow("Duration", formatTime(engine.duration))
    }
    .padding(16)
  }

  private func infoRow(_ label: String, _ value: String) -> some View {
    HStack(alignment: .firstTextBaseline) {
      Text(label)
        .foregroundStyle(.secondary)
      Spacer()
      Text(value)
        .monospacedDigit()
    }
    .font(.callout)
    .frame(minWidth: 220, alignment: .leading)
  }

  private var videoFormatLabel: String {
    switch engine.videoFormat {
    case .sdr: return "SDR"
    case .hdr10: return "HDR10"
    case .hdr10Plus: return "HDR10+"
    case .dolbyVision: return "Dolby Vision"
    case .hlg: return "HLG"
    }
  }

  private func trackLabel(_ track: TrackInfo) -> String {
    var parts = [track.name]
    if let language = track.language, !language.isEmpty {
      parts.append("(\(language))")
    }
    if !track.codec.isEmpty {
      parts.append("· \(track.codec)")
    }
    return parts.joined(separator: " ")
  }

  private func seek(by delta: Double) {
    let target = max(0, min(engine.duration, clock.currentTime + delta))
    Task { await engine.seek(to: target) }
  }
}

func formatTime(_ seconds: Double) -> String {
  guard seconds.isFinite, seconds >= 0 else { return "0:00" }
  let total = Int(seconds.rounded())
  let hours = total / 3600
  let minutes = (total % 3600) / 60
  let secs = total % 60
  if hours > 0 {
    return String(format: "%d:%02d:%02d", hours, minutes, secs)
  }
  return String(format: "%d:%02d", minutes, secs)
}

// MARK: - Subtitles

struct SubtitleOverlayView: View {
  @ObservedObject var engine: AetherEngine
  @ObservedObject var clock: PlaybackClock

  init(engine: AetherEngine) {
    self.engine = engine
    self.clock = engine.clock
  }

  private var activeCue: SubtitleCue? {
    let time = clock.sourceTime
    return engine.subtitleCues.last { $0.startTime <= time && time < $0.endTime }
  }

  var body: some View {
    GeometryReader { geometry in
      if let cue = activeCue {
        cueView(cue, size: geometry.size)
          .frame(
            maxWidth: .infinity,
            maxHeight: .infinity,
            alignment: alignment(for: cue.placement?.alignment)
          )
          .padding(.horizontal, 40)
          .padding(.vertical, 40)
      }
    }
    .allowsHitTesting(false)
  }

  @ViewBuilder
  private func cueView(_ cue: SubtitleCue, size: CGSize) -> some View {
    switch cue.body {
    case .text(let text):
      textCue(Text(text))
    case .richText(let runs):
      textCue(Text(attributed(runs)))
    case .image(let image):
      Image(decorative: image.cgImage, scale: 1)
        .resizable()
        .scaledToFit()
        .frame(maxWidth: size.width * 0.75, maxHeight: size.height * 0.3)
        .shadow(color: .black.opacity(0.8), radius: 2)
    }
  }

  private func textCue(_ text: Text) -> some View {
    text
      .font(.system(size: 30, weight: .medium))
      .foregroundStyle(.white)
      .multilineTextAlignment(.center)
      .padding(.horizontal, 12)
      .padding(.vertical, 6)
      .background(.black.opacity(0.62), in: RoundedRectangle(cornerRadius: 6))
  }

  private func attributed(_ runs: [SubtitleTextRun]) -> AttributedString {
    var result = AttributedString()
    for run in runs {
      var piece = AttributedString(run.text)
      var font = Font.system(size: 30)
      if run.isBold { font = font.bold() }
      if run.isItalic { font = font.italic() }
      piece.font = font
      if run.isUnderlined { piece.underlineStyle = .single }
      if run.isStruckThrough { piece.strikethroughStyle = .single }
      if let color = run.color {
        piece.foregroundColor = Color(
          red: Double(color.r) / 255,
          green: Double(color.g) / 255,
          blue: Double(color.b) / 255
        )
      }
      result += piece
    }
    return result
  }

  private func alignment(for value: Int?) -> Alignment {
    switch value {
    case 1: return .bottomLeading
    case 2: return .bottom
    case 3: return .bottomTrailing
    case 4: return .leading
    case 5: return .center
    case 6: return .trailing
    case 7: return .topLeading
    case 8: return .top
    case 9: return .topTrailing
    default: return .bottom
    }
  }
}
