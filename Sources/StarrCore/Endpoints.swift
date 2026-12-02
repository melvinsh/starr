import Foundation

public enum Endpoints {
  // MARK: - Server URL

  /// Accepts `host:port`, `http://host:port/`, or `https://host` and returns a
  /// scheme-qualified URL with any trailing slash removed.
  public static func normalizeServerURL(_ raw: String) -> URL? {
    var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return nil }
    if !text.contains("://") {
      text = "http://" + text
    }
    while text.hasSuffix("/") {
      text.removeLast()
    }
    guard
      let components = URLComponents(string: text),
      let scheme = components.scheme?.lowercased(),
      scheme == "http" || scheme == "https",
      let host = components.host,
      !host.isEmpty
    else { return nil }
    return components.url
  }

  // MARK: - Authorization

  public static func authHeader(session: JellyfinSession) -> String {
    authHeader(token: session.token, deviceId: session.deviceId)
  }

  public static func authHeader(token: String, deviceId: String) -> String {
    var header = #"MediaBrowser Client="Starr", Device="Mac", DeviceId="\#(deviceId)", Version="1.0.0""#
    if !token.isEmpty {
      header += #", Token="\#(token)""#
    }
    return header
  }

  public static func loginAuthHeader(deviceId: String) -> String {
    #"MediaBrowser Client="login", Device="probe", DeviceId="\#(deviceId)", Version="1.0""#
  }

  /// Custom headers are applied to every request; the Authorization header stays app-owned.
  public static func mergedHeaders(
    custom: [String: String],
    authorization: String?
  ) -> [String: String] {
    var headers: [String: String] = [:]
    for (name, value) in custom where name.lowercased() != "authorization" {
      headers[name] = value
    }
    if let authorization {
      headers["Authorization"] = authorization
    }
    return headers
  }

  public static func apply(headers: [String: String], to request: inout URLRequest) {
    for (name, value) in headers {
      request.setValue(value, forHTTPHeaderField: name)
    }
  }

  // MARK: - Item URLs

  public static func streamURL(baseURL: URL, itemId: String, mediaSourceId: String?) -> URL {
    var components = URLComponents(url: baseURL.appending(path: "Videos/\(itemId)/stream"), resolvingAgainstBaseURL: false)!
    var items = [URLQueryItem(name: "static", value: "true")]
    if let mediaSourceId, !mediaSourceId.isEmpty {
      items.append(URLQueryItem(name: "mediaSourceId", value: mediaSourceId))
    }
    components.queryItems = items
    return components.url!
  }

  public static func downloadRequest(session: JellyfinSession, itemId: String, existingBytes: Int64) -> URLRequest {
    let url = session.serverURL.appending(path: "Items/\(itemId)/Download")
    var request = URLRequest(url: url)
    apply(
      headers: mergedHeaders(custom: session.customHeaders, authorization: authHeader(session: session)),
      to: &request
    )
    if existingBytes > 0 {
      request.setValue("bytes=\(existingBytes)-", forHTTPHeaderField: "Range")
    }
    return request
  }

  public static func subtitleRequest(
    session: JellyfinSession,
    itemId: String,
    mediaSourceId: String?,
    streamIndex: Int,
    format: String
  ) -> URLRequest {
    var request = URLRequest(
      url: subtitleURL(
        baseURL: session.serverURL,
        itemId: itemId,
        mediaSourceId: mediaSourceId,
        streamIndex: streamIndex,
        format: format
      )
    )
    apply(
      headers: mergedHeaders(custom: session.customHeaders, authorization: authHeader(session: session)),
      to: &request
    )
    return request
  }

  public static func subtitleURL(
    baseURL: URL,
    itemId: String,
    mediaSourceId: String?,
    streamIndex: Int,
    format: String
  ) -> URL {
    let source = (mediaSourceId?.isEmpty == false ? mediaSourceId! : itemId)
    return baseURL.appending(
      path: "Videos/\(itemId)/\(source)/Subtitles/\(streamIndex)/Stream.\(format)"
    )
  }

  public static func imageURL(
    baseURL: URL,
    itemId: String,
    tag: String?,
    kind: ImageKind,
    maxWidth: Int
  ) -> URL {
    var components: URLComponents
    switch kind {
    case .primary:
      components = URLComponents(
        url: baseURL.appending(path: "Items/\(itemId)/Images/Primary"),
        resolvingAgainstBaseURL: false
      )!
      var items = [
        URLQueryItem(name: "maxWidth", value: "\(maxWidth)"),
        URLQueryItem(name: "quality", value: "90"),
      ]
      if let tag, !tag.isEmpty { items.append(URLQueryItem(name: "tag", value: tag)) }
      components.queryItems = items
    case .backdrop:
      components = URLComponents(
        url: baseURL.appending(path: "Items/\(itemId)/Images/Backdrop/0"),
        resolvingAgainstBaseURL: false
      )!
      var items = [URLQueryItem(name: "maxWidth", value: "\(maxWidth)")]
      if let tag, !tag.isEmpty { items.append(URLQueryItem(name: "tag", value: tag)) }
      components.queryItems = items
    }
    return components.url!
  }

  public static func userDataURL(baseURL: URL, userId: String, itemId: String) -> URL {
    var components = URLComponents(
      url: baseURL.appending(path: "UserItems/\(itemId)/UserData"),
      resolvingAgainstBaseURL: false
    )!
    components.queryItems = [URLQueryItem(name: "userId", value: userId)]
    return components.url!
  }
}
