import SwiftUI

struct LoginView: View {
  @EnvironmentObject private var app: AppModel

  @State private var serverURL = UserDefaults.standard.string(forKey: "lastServerURL") ?? ""
  @State private var username = UserDefaults.standard.string(forKey: "lastUsername") ?? ""
  @State private var password = ""

  var body: some View {
    VStack(spacing: 20) {
      VStack(spacing: 6) {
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

      if let error = app.loginError {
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
    Task {
      await app.login(server: serverURL, username: username, password: password)
    }
  }
}
