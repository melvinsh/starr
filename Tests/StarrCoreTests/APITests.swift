import Foundation
import Testing
@testable import StarrCore

@Suite(.serialized)
struct APITests {
  // MARK: - Authorization

  @Test func authHeaderWithToken() {
    let session = JellyfinSession(
      serverURL: URL(string: "http://127.0.0.1:18096")!,
      token: "TOK",
      userId: "UID",
      userName: "tester",
      deviceId: "DEV"
    )
    #expect(
      Endpoints.authHeader(session: session)
        == #"MediaBrowser Client="Starr", Device="Mac", DeviceId="DEV", Version="1.0.0", Token="TOK""#
    )
  }

  @Test func authHeaderWithoutToken() {
    #expect(
      Endpoints.authHeader(token: "", deviceId: "DEV")
        == #"MediaBrowser Client="Starr", Device="Mac", DeviceId="DEV", Version="1.0.0""#
    )
  }

  @Test func loginHeaderIsExact() {
    #expect(
      Endpoints.loginAuthHeader(deviceId: "probe1")
        == #"MediaBrowser Client="login", Device="probe", DeviceId="probe1", Version="1.0""#
    )
  }

  // MARK: - URL normalization

  @Test func normalizationAddsSchemeAndStripsSlash() {
    #expect(
      Endpoints.normalizeServerURL("server.localdomain:8096")?.absoluteString
        == "http://server.localdomain:8096"
    )
    #expect(
      Endpoints.normalizeServerURL("http://server.localdomain:8096/")?.absoluteString
        == "http://server.localdomain:8096"
    )
    #expect(
      Endpoints.normalizeServerURL("  https://example.com/jellyfin/  ")?.absoluteString
        == "https://example.com/jellyfin"
    )
  }

  @Test func normalizationRejectsInvalid() {
    #expect(Endpoints.normalizeServerURL("") == nil)
    #expect(Endpoints.normalizeServerURL("   ") == nil)
    #expect(Endpoints.normalizeServerURL("ftp://example.com") == nil)
  }

  // MARK: - Login request

  @Test func loginSendsEmptyPasswordAndAuthHeader() async throws {
    let bodyBox = LockedBox<Data?>(nil)
    let headerBox = LockedBox<String?>(nil)
    let headerCapture = LockedBox<[String: String]>([:])
    MockURLProtocol.handler = { request in
      #expect(request.url?.host == "example.test")
      if request.url?.path == "/System/Info/Public" {
        return mockResponse(for: request, status: 200, body: "{}")
      }
      bodyBox.set(request.bodyData)
      headerBox.set(request.value(forHTTPHeaderField: "Authorization"))
      headerCapture.set([
        "CF-Access-Client-Id": request.value(forHTTPHeaderField: "CF-Access-Client-Id") ?? "",
        "CF-Access-Client-Secret": request.value(forHTTPHeaderField: "CF-Access-Client-Secret") ?? "",
      ])
      let json = #"{"AccessToken":"TOK","ServerId":"S","User":{"Id":"U","Name":"tester"}}"#
      return mockResponse(for: request, status: 200, body: json)
    }
    defer { MockURLProtocol.handler = nil }

    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [MockURLProtocol.self]
    let urlSession = URLSession(configuration: configuration)
    let session = try await JellyfinClient.authenticate(
      serverURL: URL(string: "http://example.test")!,
      username: "tester",
      password: "",
      deviceId: "DEV",
      customHeaders: ["CF-Access-Client-Id": "cid"],
      urlSession: urlSession
    )

    #expect(session.token == "TOK")
    #expect(session.userId == "U")
    #expect(session.userName == "tester")
    #expect(session.deviceId == "DEV")
    #expect(session.customHeaders["CF-Access-Client-Id"] == "cid")
    #expect(
      headerBox.value
        == #"MediaBrowser Client="login", Device="probe", DeviceId="DEV", Version="1.0""#
    )
    #expect(headerCapture.value["CF-Access-Client-Id"] == "cid")

    let body = try #require(bodyBox.value)
    let object = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
    #expect(object["Username"] as? String == "tester")
    #expect(object.keys.contains("Pw"))
    #expect(object["Pw"] as? String == "")
  }

  @Test func decodesPublicSystemInfo() throws {
    let json = #"{"ServerName":"Home","Version":"10.10.7","ProductName":"Jellyfin Server","Id":"abc"}"#
    let info = try JSONDecoder().decode(PublicSystemInfo.self, from: Data(json.utf8))
    #expect(info.serverName == "Home")
    #expect(info.version == "10.10.7")
    #expect(info.productName == "Jellyfin Server")
    #expect(info.id == "abc")
  }

  @Test func probeReadsServerNameAndSendsHeaders() async throws {
    MockURLProtocol.handler = { request in
      #expect(request.url?.path == "/System/Info/Public")
      #expect(request.value(forHTTPHeaderField: "CF-Access-Client-Id") == "cid")
      let json = #"{"ServerName":"Living Room","Version":"10.10.7","ProductName":"Jellyfin Server"}"#
      return mockResponse(for: request, status: 200, body: json)
    }
    defer { MockURLProtocol.handler = nil }

    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [MockURLProtocol.self]
    let urlSession = URLSession(configuration: configuration)
    let info = try await JellyfinClient.probe(
      serverURL: URL(string: "http://example.test")!,
      customHeaders: ["CF-Access-Client-Id": "cid"],
      urlSession: urlSession
    )
    #expect(info.serverName == "Living Room")
  }

  // MARK: - Fixture decoding

  @Test func decodesLibraryFixture() throws {
    let url = try #require(
      Bundle.module.url(forResource: "library", withExtension: "json", subdirectory: "Fixtures")
    )
    let data = try Data(contentsOf: url)
    let response = try JSONDecoder().decode(ItemsResponse.self, from: data)

    #expect(response.items.count == 2)
    #expect(response.totalRecordCount == 260)

    let first = response.items[0]
    #expect(first.id == "11111111111111111111111111111111")
    #expect(first.type == "Episode")
    #expect(first.seriesId != nil)
    #expect(first.seasonId != nil)
    #expect(first.mediaSources?.count == 1)
    #expect(first.mediaSources?.first?.size == 594_018_059)
    #expect(first.mediaSources?.first?.mediaStreams?.count == 3)
    #expect(first.userData?.played == true)
  }

  @Test func mapsAudioDTO() throws {
    let json = """
    {"Id":"t1","Name":"So What","Type":"Audio","Album":"Blue","AlbumId":"a1","AlbumArtist":"Miles Davis","IndexNumber":1,"Artists":["Miles Davis"]}
    """
    let dto = try JSONDecoder().decode(ItemDto.self, from: Data(json.utf8))
    let item = try #require(dto.toMediaItem())
    #expect(item.type == .audio)
    #expect(item.album == "Blue")
    #expect(item.albumId == "a1")
    #expect(item.albumArtist == "Miles Davis")
    #expect(item.indexNumber == 1)
  }

  @Test func mapsDTOToDomain() throws {
    let url = try #require(
      Bundle.module.url(forResource: "library", withExtension: "json", subdirectory: "Fixtures")
    )
    let response = try JSONDecoder().decode(ItemsResponse.self, from: Data(contentsOf: url))
    let item = try #require(response.items[0].toMediaItem())

    #expect(item.type == .episode)
    #expect(item.mediaSourceId != nil)
    #expect(item.container != nil)
    #expect(item.sizeBytes == 594_018_059)
    #expect(item.videoSummary == "H264 1920×804")
    #expect(item.audioSummary == "AAC 2.0")
    #expect(item.externalSubtitles.count == 1)
    #expect(item.externalSubtitles.first?.streamIndex == 0)
    #expect(item.externalSubtitles.first?.fileExtension == "srt")
  }

  // MARK: - Request URLs

  @Test func streamURL() throws {
    let url = Endpoints.streamURL(
      baseURL: URL(string: "http://127.0.0.1:18096")!,
      itemId: "abc",
      mediaSourceId: "src"
    )
    let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
    #expect(components.path == "/Videos/abc/stream")
    let query = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value) })
    #expect(query["static"] == "true")
    #expect(query["mediaSourceId"] == "src")
  }

  @Test func downloadRequestRange() {
    let session = JellyfinSession(
      serverURL: URL(string: "http://127.0.0.1:18096")!,
      token: "TOK",
      userId: "UID",
      userName: "tester",
      deviceId: "DEV"
    )
    let fresh = Endpoints.downloadRequest(session: session, itemId: "abc", existingBytes: 0)
    #expect(fresh.url?.absoluteString == "http://127.0.0.1:18096/Items/abc/Download")
    #expect(fresh.value(forHTTPHeaderField: "Range") == nil)
    #expect(fresh.value(forHTTPHeaderField: "Authorization")?.contains(#"Token="TOK""#) == true)

    let resumed = Endpoints.downloadRequest(session: session, itemId: "abc", existingBytes: 123)
    #expect(resumed.value(forHTTPHeaderField: "Range") == "bytes=123-")
  }

  @Test func subtitleURL() {
    let url = Endpoints.subtitleURL(
      baseURL: URL(string: "http://127.0.0.1:18096")!,
      itemId: "abc",
      mediaSourceId: "src",
      streamIndex: 0,
      format: "srt"
    )
    #expect(
      url.absoluteString
        == "http://127.0.0.1:18096/Videos/abc/src/Subtitles/0/Stream.srt"
    )
  }

  @Test func imageURLs() throws {
    let base = URL(string: "http://127.0.0.1:18096")!
    let primary = Endpoints.imageURL(baseURL: base, itemId: "abc", tag: "TAG", kind: .primary, maxWidth: 400)
    let primaryComponents = try #require(URLComponents(url: primary, resolvingAgainstBaseURL: false))
    #expect(primaryComponents.path == "/Items/abc/Images/Primary")
    let primaryQuery = Dictionary(
      uniqueKeysWithValues: (primaryComponents.queryItems ?? []).map { ($0.name, $0.value) }
    )
    #expect(primaryQuery["maxWidth"] == "400")
    #expect(primaryQuery["quality"] == "90")
    #expect(primaryQuery["tag"] == "TAG")

    let backdrop = Endpoints.imageURL(baseURL: base, itemId: "abc", tag: "B", kind: .backdrop, maxWidth: 1280)
    let backdropComponents = try #require(URLComponents(url: backdrop, resolvingAgainstBaseURL: false))
    #expect(backdropComponents.path == "/Items/abc/Images/Backdrop/0")
    let backdropQuery = Dictionary(
      uniqueKeysWithValues: (backdropComponents.queryItems ?? []).map { ($0.name, $0.value) }
    )
    #expect(backdropQuery["maxWidth"] == "1280")
    #expect(backdropQuery["tag"] == "B")
  }

  @Test func userDataURL() throws {
    let url = Endpoints.userDataURL(
      baseURL: URL(string: "http://127.0.0.1:18096")!,
      userId: "UID",
      itemId: "abc"
    )
    let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
    #expect(components.path == "/UserItems/abc/UserData")
    #expect(components.queryItems?.first?.value == "UID")
  }

  @Test func authenticatedRequestsSendCustomHeaders() async throws {
    let captured = LockedBox<[String: String]>([:])
    MockURLProtocol.handler = { request in
      captured.set([
        "Authorization": request.value(forHTTPHeaderField: "Authorization") ?? "",
        "CF-Access-Client-Id": request.value(forHTTPHeaderField: "CF-Access-Client-Id") ?? "",
        "CF-Access-Client-Secret": request.value(forHTTPHeaderField: "CF-Access-Client-Secret") ?? "",
      ])
      return mockResponse(for: request, status: 200, body: #"{"Items":[]}"#)
    }
    defer { MockURLProtocol.handler = nil }

    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [MockURLProtocol.self]
    let client = JellyfinClient(urlSession: URLSession(configuration: configuration))
    let session = JellyfinSession(
      serverURL: URL(string: "https://jellyfin.test")!,
      token: "TOK",
      userId: "UID",
      userName: "tester",
      deviceId: "DEV",
      customHeaders: [
        "CF-Access-Client-Id": "cid",
        "CF-Access-Client-Secret": "secret",
      ]
    )
    await client.setSession(session)
    _ = try await client.fetchViews()

    let headers = captured.value
    #expect(headers["CF-Access-Client-Id"] == "cid")
    #expect(headers["CF-Access-Client-Secret"] == "secret")
    #expect(headers["Authorization"]?.contains(#"Token="TOK""#) == true)
  }

  @Test func subtitleExtensions() {
    #expect(SubtitleRef(streamIndex: 0, codec: "subrip", language: "eng", displayTitle: nil).fileExtension == "srt")
    #expect(SubtitleRef(streamIndex: 1, codec: "ass", language: nil, displayTitle: nil).fileExtension == "ass")
    #expect(SubtitleRef(streamIndex: 2, codec: "ssa", language: nil, displayTitle: nil).fileExtension == "ssa")
    #expect(SubtitleRef(streamIndex: 3, codec: "webvtt", language: nil, displayTitle: nil).fileExtension == "vtt")
    #expect(SubtitleRef(streamIndex: 4, codec: "mov_text", language: nil, displayTitle: nil).fileExtension == "srt")
    #expect(SubtitleRef(streamIndex: 5, codec: "pgssub", language: nil, displayTitle: nil).fileExtension == nil)
  }
}

// MARK: - Test URL protocol

final class LockedBox<T>: @unchecked Sendable {
  private let lock = NSLock()
  private var stored: T

  init(_ value: T) { stored = value }

  var value: T {
    lock.lock()
    defer { lock.unlock() }
    return stored
  }

  func set(_ value: T) {
    lock.lock()
    defer { lock.unlock() }
    stored = value
  }
}

final class MockURLProtocol: URLProtocol, @unchecked Sendable {
  nonisolated(unsafe) static var handler: (@Sendable (URLRequest) throws -> (HTTPURLResponse, Data))?

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    guard let handler = Self.handler else {
      client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
      return
    }
    do {
      let (response, data) = try handler(request)
      client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
      client?.urlProtocol(self, didLoad: data)
      client?.urlProtocolDidFinishLoading(self)
    } catch {
      client?.urlProtocol(self, didFailWithError: error)
    }
  }

  override func stopLoading() {}
}

func mockResponse(for request: URLRequest, status: Int, body: String) -> (HTTPURLResponse, Data) {
  let response = HTTPURLResponse(
    url: request.url!,
    statusCode: status,
    httpVersion: "HTTP/1.1",
    headerFields: ["Content-Type": "application/json"]
  )!
  return (response, Data(body.utf8))
}

extension URLRequest {
  var bodyData: Data? {
    if let httpBody { return httpBody }
    guard let stream = httpBodyStream else { return nil }
    stream.open()
    defer { stream.close() }
    var data = Data()
    let size = 4096
    var buffer = [UInt8](repeating: 0, count: size)
    while stream.hasBytesAvailable {
      let read = stream.read(&buffer, maxLength: size)
      if read <= 0 { break }
      data.append(buffer, count: read)
    }
    return data
  }
}
