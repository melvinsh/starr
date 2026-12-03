import AppKit
import StarrCore
import SwiftUI

struct LoginView: View {
  @EnvironmentObject private var app: AppModel

  private enum Step {
    case server
    case account
  }

  @State private var step: Step
  @State private var serverURL: String
  @State private var confirmedURL: URL?
  @State private var serverName: String?
  @State private var username: String
  @State private var password = ""
  @State private var headerText = SessionStore.loadHeaderText()
  @State private var showHeaders = false
  @State private var headerError: String?
  @State private var isProbing = false
  @FocusState private var focused: Field?

  private enum Field: Hashable {
    case server
    case username
    case password
  }

  init() {
    let saved = UserDefaults.standard.string(forKey: "lastServerURL") ?? ""
    let normalized = Endpoints.normalizeServerURL(saved)
    _serverURL = State(initialValue: saved)
    _confirmedURL = State(initialValue: normalized)
    _username = State(initialValue: UserDefaults.standard.string(forKey: "lastUsername") ?? "")
    _step = State(initialValue: normalized == nil ? .server : .account)
  }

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

      switch step {
      case .server:
        serverStep
      case .account:
        accountStep
      }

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
    .onAppear {
      focused = step == .server ? .server : .username
      if step == .account, serverName == nil, let confirmedURL {
        Task { await loadServerName(for: confirmedURL) }
      }
    }
  }

  private var serverStep: some View {
    VStack(spacing: 16) {
      TextField("Server address", text: $serverURL, prompt: Text("http://192.168.1.10:8096"))
        .textContentType(.URL)
        .textFieldStyle(.roundedBorder)
        .frame(width: 340)
        .focused($focused, equals: .server)
        .onSubmit(continueToAccount)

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
          if !headerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Text("Saved")
              .foregroundStyle(.secondary)
          }
        }
        .font(.callout)
      }
      .frame(width: 340)

      Button {
        continueToAccount()
      } label: {
        Group {
          if isProbing {
            ProgressView()
              .controlSize(.small)
          } else {
            Text("Continue")
          }
        }
        .frame(width: 120)
      }
      .buttonStyle(.borderedProminent)
      .disabled(isProbing || serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      .keyboardShortcut(.defaultAction)
    }
  }

  private var accountStep: some View {
    VStack(spacing: 16) {
      VStack(spacing: 2) {
        Text(serverName ?? confirmedURL?.host ?? "Jellyfin")
          .font(.title3.weight(.semibold))
        if let confirmedURL {
          Text(confirmedURL.absoluteString)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
      }
      .frame(width: 340)

      Button("Change server") {
        headerError = nil
        app.loginError = nil
        step = .server
        focused = .server
      }
      .buttonStyle(.borderless)

      VStack(alignment: .leading, spacing: 8) {
        TextField("Username", text: $username)
          .textContentType(.username)
          .focused($focused, equals: .username)
          .onSubmit(connect)
        SecureField("Password", text: $password)
          .textContentType(.password)
          .focused($focused, equals: .password)
          .onSubmit(connect)
        Text("Leave blank if this account has none.")
          .font(.caption)
          .foregroundStyle(.secondary)
      }
      .textFieldStyle(.roundedBorder)
      .frame(width: 340)

      Button {
        connect()
      } label: {
        Group {
          if app.isLoggingIn {
            ProgressView()
              .controlSize(.small)
          } else {
            Text("Sign in")
          }
        }
        .frame(width: 120)
      }
      .buttonStyle(.borderedProminent)
      .disabled(app.isLoggingIn || username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      .keyboardShortcut(.defaultAction)
    }
  }

  private func continueToAccount() {
    headerError = nil
    app.loginError = nil
    guard let url = Endpoints.normalizeServerURL(serverURL) else {
      headerError = JellyfinError.invalidURL.errorDescription
      return
    }
    let headers: [String: String]
    do {
      headers = try CustomHeaders.parse(headerText)
    } catch {
      headerError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
      return
    }
    isProbing = true
    Task {
      defer { isProbing = false }
      do {
        let info = try await JellyfinClient.probe(serverURL: url, customHeaders: headers)
        serverName = info.serverName ?? info.productName
        confirmedURL = url
        serverURL = url.absoluteString
        step = .account
        focused = .username
      } catch {
        headerError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
      }
    }
  }

  private func loadServerName(for url: URL) async {
    let headers = (try? CustomHeaders.parse(headerText)) ?? [:]
    guard let info = try? await JellyfinClient.probe(serverURL: url, customHeaders: headers) else { return }
    serverName = info.serverName ?? info.productName
  }

  private func connect() {
    headerError = nil
    guard let url = confirmedURL ?? Endpoints.normalizeServerURL(serverURL) else {
      headerError = JellyfinError.invalidURL.errorDescription
      step = .server
      return
    }
    let headers: [String: String]
    do {
      headers = try CustomHeaders.parse(headerText)
    } catch {
      headerError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
      step = .server
      showHeaders = true
      return
    }
    Task {
      await app.login(
        server: url.absoluteString,
        username: username,
        password: password,
        customHeaders: headers
      )
    }
  }
}
