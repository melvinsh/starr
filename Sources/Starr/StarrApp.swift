import AetherEngine
import AppKit
import SwiftUI

@main
struct StarrApp: App {
  @StateObject private var app = AppModel()

  var body: some Scene {
    WindowGroup("Starr") {
      Group {
        if let message = app.startupError {
          VStack(spacing: 12) {
            Text("Starr could not start")
              .font(.title2)
            Text(message)
              .foregroundStyle(.secondary)
              .multilineTextAlignment(.center)
              .padding(.horizontal, 40)
          }
        } else {
          RootView()
            .environmentObject(app)
        }
      }
      .frame(minWidth: 900, minHeight: 600)
    }
    .defaultSize(width: 1200, height: 800)
  }
}

struct OpeningLibraryView: View {
  var body: some View {
    VStack(spacing: 16) {
      Image(nsImage: NSApp.applicationIconImage)
        .resizable()
        .frame(width: 72, height: 72)
      ProgressView()
      Text("Opening your library")
        .foregroundStyle(.secondary)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
