import Foundation

public struct JellyfinSession: Codable, Sendable, Hashable {
  public var serverURL: URL
  public var token: String
  public var userId: String
  public var userName: String
  public var deviceId: String
  /// Extra headers sent on every request, for example Cloudflare Access service tokens.
  public var customHeaders: [String: String]

  public init(
    serverURL: URL,
    token: String,
    userId: String,
    userName: String,
    deviceId: String,
    customHeaders: [String: String] = [:]
  ) {
    self.serverURL = serverURL
    self.token = token
    self.userId = userId
    self.userName = userName
    self.deviceId = deviceId
    self.customHeaders = customHeaders
  }

  enum CodingKeys: String, CodingKey {
    case serverURL, token, userId, userName, deviceId, customHeaders
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    serverURL = try container.decode(URL.self, forKey: .serverURL)
    token = try container.decode(String.self, forKey: .token)
    userId = try container.decode(String.self, forKey: .userId)
    userName = try container.decode(String.self, forKey: .userName)
    deviceId = try container.decode(String.self, forKey: .deviceId)
    customHeaders = try container.decodeIfPresent([String: String].self, forKey: .customHeaders) ?? [:]
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(serverURL, forKey: .serverURL)
    try container.encode(token, forKey: .token)
    try container.encode(userId, forKey: .userId)
    try container.encode(userName, forKey: .userName)
    try container.encode(deviceId, forKey: .deviceId)
    try container.encode(customHeaders, forKey: .customHeaders)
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

  /// Header text is kept separately so the login form can prefill it after sign-out.
  public nonisolated static var headerTextURL: URL {
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    return support.appending(path: "Starr/headers.txt")
  }

  public nonisolated static func loadHeaderText() -> String {
    (try? String(contentsOf: headerTextURL, encoding: .utf8)) ?? ""
  }

  public nonisolated static func saveHeaderText(_ text: String) throws {
    let url = headerTextURL
    try FileManager.default.createDirectory(
      at: url.deletingLastPathComponent(),
      withIntermediateDirectories: true,
      attributes: [.posixPermissions: 0o700]
    )
    try text.write(to: url, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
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
