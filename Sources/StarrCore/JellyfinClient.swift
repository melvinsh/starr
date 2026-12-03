import Foundation

// MARK: - Errors

public enum JellyfinError: LocalizedError, Sendable {
  case invalidURL
  case unauthorized
  case server(Int, String)
  case network(String)
  case decoding(String)

  public var errorDescription: String? {
    switch self {
    case .invalidURL:
      return "That server address is not valid."
    case .unauthorized:
      return "Invalid username or password."
    case .server(let status, let message):
      if status == 404 { return "Not found on the server." }
      return "Server error \(status): \(message)"
    case .network(let message):
      return message
    case .decoding(let message):
      return "Unexpected response from the server: \(message)"
    }
  }
}

// MARK: - Protocol

public protocol JellyfinAPI: Sendable {
  func fetchViews() async throws -> [LibraryView]
  func fetchItems(types: [ItemType]) async throws -> [ItemDto]
  func userData(itemId: String) async throws -> UserItemDataDto
  func updateUserData(itemId: String, positionTicks: Int64, played: Bool) async throws -> UserItemDataDto
  func reportStart(_ payload: PlaybackStartPayload) async throws
  func reportProgress(_ payload: PlaybackProgressPayload) async throws
  func reportStop(_ payload: PlaybackStopPayload) async throws
}

// MARK: - Payloads

public struct PlaybackStartPayload: Codable, Sendable, Equatable {
  public var itemId: String
  public var mediaSourceId: String?
  public var playSessionId: String
  public var positionTicks: Int64
  public var canSeek: Bool
  public var isPaused: Bool
  public var isMuted: Bool
  public var playMethod: PlayMethod

  public init(
    itemId: String,
    mediaSourceId: String?,
    playSessionId: String,
    positionTicks: Int64,
    isPaused: Bool = false
  ) {
    self.itemId = itemId
    self.mediaSourceId = mediaSourceId
    self.playSessionId = playSessionId
    self.positionTicks = positionTicks
    self.canSeek = true
    self.isPaused = isPaused
    self.isMuted = false
    self.playMethod = .directPlay
  }

  enum CodingKeys: String, CodingKey {
    case itemId = "ItemId"
    case mediaSourceId = "MediaSourceId"
    case playSessionId = "PlaySessionId"
    case positionTicks = "PositionTicks"
    case canSeek = "CanSeek"
    case isPaused = "IsPaused"
    case isMuted = "IsMuted"
    case playMethod = "PlayMethod"
  }
}

public struct PlaybackProgressPayload: Codable, Sendable, Equatable {
  public var itemId: String
  public var mediaSourceId: String?
  public var playSessionId: String
  public var positionTicks: Int64
  public var canSeek: Bool
  public var isPaused: Bool
  public var isMuted: Bool
  public var playMethod: PlayMethod

  public init(
    itemId: String,
    mediaSourceId: String?,
    playSessionId: String,
    positionTicks: Int64,
    isPaused: Bool
  ) {
    self.itemId = itemId
    self.mediaSourceId = mediaSourceId
    self.playSessionId = playSessionId
    self.positionTicks = positionTicks
    self.canSeek = true
    self.isPaused = isPaused
    self.isMuted = false
    self.playMethod = .directPlay
  }

  enum CodingKeys: String, CodingKey {
    case itemId = "ItemId"
    case mediaSourceId = "MediaSourceId"
    case playSessionId = "PlaySessionId"
    case positionTicks = "PositionTicks"
    case canSeek = "CanSeek"
    case isPaused = "IsPaused"
    case isMuted = "IsMuted"
    case playMethod = "PlayMethod"
  }
}

public struct PlaybackStopPayload: Codable, Sendable, Equatable {
  public var itemId: String
  public var mediaSourceId: String?
  public var playSessionId: String
  public var positionTicks: Int64
  public var failed: Bool

  public init(itemId: String, mediaSourceId: String?, playSessionId: String, positionTicks: Int64) {
    self.itemId = itemId
    self.mediaSourceId = mediaSourceId
    self.playSessionId = playSessionId
    self.positionTicks = positionTicks
    self.failed = false
  }

  enum CodingKeys: String, CodingKey {
    case itemId = "ItemId"
    case mediaSourceId = "MediaSourceId"
    case playSessionId = "PlaySessionId"
    case positionTicks = "PositionTicks"
    case failed = "Failed"
  }
}

// MARK: - Client

public actor JellyfinClient: JellyfinAPI {
  public private(set) var session: JellyfinSession?
  private let urlSession: URLSession
  private let decoder = JSONDecoder()
  private let encoder = JSONEncoder()

  public init(urlSession: URLSession? = nil) {
    if let urlSession {
      self.urlSession = urlSession
    } else {
      let configuration = URLSessionConfiguration.ephemeral
      configuration.timeoutIntervalForRequest = 10
      configuration.timeoutIntervalForResource = 30
      self.urlSession = URLSession(configuration: configuration)
    }
  }

  public func setSession(_ session: JellyfinSession?) {
    self.session = session
  }

  public func clearSession() {
    session = nil
  }

  // MARK: Authentication

  /// Asks the server who it is. The same public request runs again inside `authenticate`.
  public static func probe(
    serverURL: URL,
    customHeaders: [String: String] = [:],
    urlSession injectedSession: URLSession? = nil
  ) async throws -> PublicSystemInfo {
    let ownsSession = injectedSession == nil
    let session = injectedSession ?? makeProbeSession()
    defer {
      if ownsSession { session.invalidateAndCancel() }
    }
    var request = URLRequest(url: serverURL.appending(path: "System/Info/Public"))
    request.timeoutInterval = 10
    Endpoints.apply(
      headers: Endpoints.mergedHeaders(custom: customHeaders, authorization: nil),
      to: &request
    )
    let data = try await perform(request, with: session, authorized: false)
    do {
      return try JSONDecoder().decode(PublicSystemInfo.self, from: data)
    } catch {
      throw JellyfinError.decoding(error.localizedDescription)
    }
  }

  public static func authenticate(
    serverURL: URL,
    username: String,
    password: String,
    deviceId: String,
    customHeaders: [String: String] = [:],
    urlSession injectedSession: URLSession? = nil
  ) async throws -> JellyfinSession {
    let ownsSession = injectedSession == nil
    let probeSession = injectedSession ?? makeProbeSession()
    defer {
      if ownsSession { probeSession.invalidateAndCancel() }
    }

    _ = try await probe(serverURL: serverURL, customHeaders: customHeaders, urlSession: probeSession)

    var loginRequest = URLRequest(url: serverURL.appending(path: "Users/AuthenticateByName"))
    loginRequest.httpMethod = "POST"
    loginRequest.timeoutInterval = 10
    Endpoints.apply(
      headers: Endpoints.mergedHeaders(
        custom: customHeaders,
        authorization: Endpoints.loginAuthHeader(deviceId: deviceId)
      ),
      to: &loginRequest
    )
    loginRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
    loginRequest.httpBody = try JSONEncoder().encode(LoginRequest(username: username, password: password))

    let data = try await perform(loginRequest, with: probeSession, authorized: false)
    let result: AuthenticationResult
    do {
      result = try JSONDecoder().decode(AuthenticationResult.self, from: data)
    } catch {
      throw JellyfinError.decoding(error.localizedDescription)
    }
    return JellyfinSession(
      serverURL: serverURL,
      token: result.accessToken,
      userId: result.user.id,
      userName: result.user.name,
      deviceId: deviceId,
      customHeaders: customHeaders
    )
  }

  private struct LoginRequest: Encodable {
    let username: String
    let password: String

    enum CodingKeys: String, CodingKey {
      case username = "Username"
      case password = "Pw"
    }
  }

  private struct ViewsResponse: Decodable {
    let items: [LibraryView]
    enum CodingKeys: String, CodingKey { case items = "Items" }
    init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      items = try c.decodeIfPresent([LibraryView].self, forKey: .items) ?? []
    }
  }

  // MARK: Library

  public func fetchViews() async throws -> [LibraryView] {
    let session = try requireSession()
    let url = session.serverURL.appending(path: "Users/\(session.userId)/Views")
    let data = try await get(url)
    return try decode(ViewsResponse.self, from: data).items
  }

  public func fetchItems(types: [ItemType]) async throws -> [ItemDto] {
    let session = try requireSession()
    let requested = types.isEmpty ? ItemType.allCases : types
    let include = requested.map(\.rawValue).joined(separator: ",")
    let fields = "UserData,MediaSources,ImageTags,BackdropImageTags,DateCreated,Overview,Genres"
    let limit = 200

    var collected: [ItemDto] = []
    var startIndex = 0
    while true {
      var components = URLComponents(
        url: session.serverURL.appending(path: "Users/\(session.userId)/Items"),
        resolvingAgainstBaseURL: false
      )!
      components.queryItems = [
        URLQueryItem(name: "Recursive", value: "true"),
        URLQueryItem(name: "IncludeItemTypes", value: include),
        URLQueryItem(name: "Fields", value: fields),
        URLQueryItem(name: "Limit", value: "\(limit)"),
        URLQueryItem(name: "StartIndex", value: "\(startIndex)"),
      ]
      let data = try await get(components.url!)
      let page = try decode(ItemsResponse.self, from: data)
      collected.append(contentsOf: page.items)
      if page.items.isEmpty { break }
      startIndex += page.items.count
      if startIndex >= page.totalRecordCount { break }
    }
    return collected
  }

  // MARK: User data

  public func userData(itemId: String) async throws -> UserItemDataDto {
    let session = try requireSession()
    let url = Endpoints.userDataURL(baseURL: session.serverURL, userId: session.userId, itemId: itemId)
    let data = try await get(url)
    return try decode(UserItemDataDto.self, from: data)
  }

  private struct UserDataUpdate: Encodable {
    let positionTicks: Int64
    let played: Bool
    enum CodingKeys: String, CodingKey {
      case positionTicks = "PlaybackPositionTicks"
      case played = "Played"
    }
  }

  public func updateUserData(itemId: String, positionTicks: Int64, played: Bool) async throws -> UserItemDataDto {
    let session = try requireSession()
    let url = Endpoints.userDataURL(baseURL: session.serverURL, userId: session.userId, itemId: itemId)
    let body = try encoder.encode(UserDataUpdate(positionTicks: positionTicks, played: played))
    let data = try await post(url, body: body)
    return try decode(UserItemDataDto.self, from: data)
  }

  // MARK: Playback reporting

  public func reportStart(_ payload: PlaybackStartPayload) async throws {
    try await report(path: "Sessions/Playing", body: payload)
  }

  public func reportProgress(_ payload: PlaybackProgressPayload) async throws {
    try await report(path: "Sessions/Playing/Progress", body: payload)
  }

  public func reportStop(_ payload: PlaybackStopPayload) async throws {
    try await report(path: "Sessions/Playing/Stopped", body: payload)
  }

  private func report<T: Encodable>(path: String, body: T) async throws {
    let session = try requireSession()
    let data = try encoder.encode(body)
    _ = try await post(session.serverURL.appending(path: path), body: data)
  }

  // MARK: Transport

  private func requireSession() throws -> JellyfinSession {
    guard let session else { throw JellyfinError.unauthorized }
    return session
  }

  private func get(_ url: URL) async throws -> Data {
    let session = try requireSession()
    var request = URLRequest(url: url)
    Endpoints.apply(
      headers: Endpoints.mergedHeaders(custom: session.customHeaders, authorization: Endpoints.authHeader(session: session)),
      to: &request
    )
    return try await perform(request, with: urlSession, authorized: true)
  }

  private func post(_ url: URL, body: Data) async throws -> Data {
    let session = try requireSession()
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    Endpoints.apply(
      headers: Endpoints.mergedHeaders(custom: session.customHeaders, authorization: Endpoints.authHeader(session: session)),
      to: &request
    )
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = body
    return try await perform(request, with: urlSession, authorized: true)
  }

  private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
    do {
      return try decoder.decode(type, from: data)
    } catch {
      throw JellyfinError.decoding(error.localizedDescription)
    }
  }

  private static func perform(
    _ request: URLRequest,
    with session: URLSession,
    authorized: Bool
  ) async throws -> Data {
    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await session.data(for: request)
    } catch let error as URLError {
      throw JellyfinError.network(Self.humanMessage(for: error))
    } catch {
      throw JellyfinError.network(error.localizedDescription)
    }
    guard let http = response as? HTTPURLResponse else {
      throw JellyfinError.network("The server returned an unexpected response.")
    }
    switch http.statusCode {
    case 200..<300:
      return data
    case 401:
      throw JellyfinError.unauthorized
    case 404:
      throw JellyfinError.server(404, "Not found")
    default:
      let text = String(data: data, encoding: .utf8) ?? ""
      throw JellyfinError.server(http.statusCode, text.isEmpty ? "HTTP \(http.statusCode)" : text)
    }
  }

  private func perform(_ request: URLRequest, with session: URLSession, authorized: Bool) async throws -> Data {
    try await Self.perform(request, with: session, authorized: authorized)
  }

  private static func makeProbeSession() -> URLSession {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 10
    configuration.timeoutIntervalForResource = 30
    return URLSession(configuration: configuration)
  }

  private static func humanMessage(for error: URLError) -> String {
    switch error.code {
    case .timedOut: return "The server timed out."
    case .cannotConnectToHost, .cannotFindHost: return "Could not reach the server."
    case .notConnectedToInternet, .networkConnectionLost: return "No network connection."
    case .cancelled: return "The request was cancelled."
    default: return error.localizedDescription
    }
  }
}
