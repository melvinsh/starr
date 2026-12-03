import AppKit
import StarrCore
import SwiftUI

struct LoginView: View {
  @EnvironmentObject private var app: AppModel

  @State private var serverURL = UserDefaults.standard.string(forKey: "lastServerURL") ?? ""
  @State private var username = UserDefaults.standard.string(forKey: "lastUsername") ?? ""
  @State private var password = ""
  @State private var headerText = SessionStore.loadHeaderText()
  @State private var showHeaders = !SessionStore.loadHeaderText().isEmpty
  @State private var headerError: String?

  var body: some View {
    VStack(spacing: 20) {
      VStack(spacing: 6) {
        Image(nsImage: NSApp.applicationIconImage)
          .resizable()
          .frame(width: 72, height: 72)
        Text("Starr")
          .font(.system(size: 40, weight: .bold, design: .rounded))
        Text("Offline-first Jellyfin")
          .foregroundStyle(.secondary)
      }

      VStack(spacing: 12) {
        TextField("Server URL", text: $serverURL, prompt: Text("http://192.168.1.10:8096"))
          .textContentType(.URL)
          .onSubmit(connect)
        TextField("Username", text: $username)
          .textContentType(.username)
          .onSubmit(connect)
        SecureField("Password (may be empty)", text: $password)
          .textContentType(.password)
          .onSubmit(connect)
      }
      .textFieldStyle(.roundedBorder)
      .frame(width: 340)

      DisclosureGroup(isExpanded: $showHeaders) {
        VStack(alignment: .leading, spacing: 6) {
          TextEditor(text: $headerText)
            .font(.system(.caption, design: .monospaced))
            .frame(width: 340, height: 88)
            .padding(4)
            .background(Color(nsColor: .textBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay {
              RoundedRectangle(cornerRadius: 6)
                .stroke(.quaternary)
            }
          Text("One Name: Value per line. Sent with every API, image, download and stream request. Authorization stays app-managed.")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: 340, alignment: .leading)
        }
        .padding(.top, 6)
      } label: {
        HStack(spacing: 6) {
          Image(systemName: "lock.shield")
          Text("Custom headers")
          Spacer()
          if !headerText.isEmpty {
            Text("Set")
              .foregroundStyle(.secondary)
          }
        }
        .font(.callout)
        .frame(width: 340)
      }

      Button {
        connect()
      } label: {
        Group {
          if app.isLoggingIn {
            ProgressView()
              .controlSize(.small)
          } else {
            Text("Connect")
          }
        }
        .frame(width: 120)
      }
      .buttonStyle(.borderedProminent)
      .disabled(app.isLoggingIn || serverURL.isEmpty || username.isEmpty)
      .keyboardShortcut(.defaultAction)

      if let error = headerError ?? app.loginError {
        Text(error)
          .font(.callout)
          .foregroundStyle(.red)
          .multilineTextAlignment(.center)
          .frame(maxWidth: 340)
      }
    }
    .padding(40)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private func connect() {
    headerError = nil
    let headers: [String: String]
    do {
      headers = try CustomHeaders.parse(headerText)
    } catch {
      headerError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
      return
    }
    Task {
      await app.login(
        server: serverURL,
        username: username,
        password: password,
        customHeaders: headers
      )
    }
  }
}
