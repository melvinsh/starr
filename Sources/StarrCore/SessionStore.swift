import Foundation

public struct JellyfinSession: Codable, Sendable, Hashable {
  public var serverURL: URL
  public var token: String
  public var userId: String
  public var userName: String
  public var deviceId: String

  public init(serverURL: URL, token: String, userId: String, userName: String, deviceId: String) {
    self.serverURL = serverURL
    self.token = token
    self.userId = userId
    self.userName = userName
    self.deviceId = deviceId
  }
}

/// Sessions live in a user-only file rather than the Keychain.
///
/// The app is ad-hoc signed, so every rebuild changes its code identity and the Keychain treats it
/// as a new application, prompting for the login password on each launch. The file is written with
/// mode 0600 inside the app's Application Support directory: readable only by this user, protected
/// by the account login. It is a deliberate tradeoff for a locally built single-user client.
public actor SessionStore {
  private static let deviceIdKey = "deviceId"

  public init() {}

  public nonisolated static var sessionFileURL: URL {
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    return support.appending(path: "Starr/session.json")
  }

  public func load() -> JellyfinSession? {
    let url = Self.sessionFileURL
    guard let data = try? Data(contentsOf: url) else { return nil }
    return try? JSONDecoder().decode(JellyfinSession.self, from: data)
  }

  public func save(_ session: JellyfinSession) throws {
    let url = Self.sessionFileURL
    let directory = url.deletingLastPathComponent()
    try FileManager.default.createDirectory(
      at: directory,
      withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700]
    )
    let data = try JSONEncoder().encode(session)
    try data.write(to: url, options: [.atomic])
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
  }

  public func clear() {
    try? FileManager.default.removeItem(at: Self.sessionFileURL)
  }

  /// Stable device identity used before a session exists.
  public static func deviceId() -> String {
    let defaults = UserDefaults.standard
    if let existing = defaults.string(forKey: deviceIdKey), !existing.isEmpty {
      return existing
    }
    let id = UUID().uuidString
    defaults.set(id, forKey: deviceIdKey)
    return id
  }
}

public enum SessionError: LocalizedError {
  case io(String)

  public var errorDescription: String? {
    switch self {
    case .io(let message):
      return "Could not save the session: \(message)"
    }
  }
}
