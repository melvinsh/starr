import Foundation
import Testing
@testable import StarrCore

struct CustomHeadersTests {
  @Test func parsesHeaderLines() throws {
    let headers = try CustomHeaders.parse("""
      # Cloudflare Access
      CF-Access-Client-Id: abc.access
      CF-Access-Client-Secret:cfast_secret

      X-Empty:
      """)
    #expect(headers["CF-Access-Client-Id"] == "abc.access")
    #expect(headers["CF-Access-Client-Secret"] == "cfast_secret")
    #expect(headers["X-Empty"] == "")
    #expect(headers.count == 3)
  }

  @Test func rejectsMalformedLines() {
    #expect(throws: CustomHeaderError.self) {
      try CustomHeaders.parse("Missing colon")
    }
    #expect(throws: CustomHeaderError.self) {
      try CustomHeaders.parse("Bad Header: value")
    }
    #expect(throws: CustomHeaderError.self) {
      try CustomHeaders.parse(": no name")
    }
  }

  @Test func formatsRoundTrip() throws {
    let headers = ["A-First": "1", "B-Second": "2"]
    let text = CustomHeaders.format(headers)
    #expect(text == "A-First: 1\nB-Second: 2")
    #expect(try CustomHeaders.parse(text) == headers)
  }

  @Test func authorizationStaysAppOwned() {
    let merged = Endpoints.mergedHeaders(
      custom: ["authorization": "Bearer user", "CF-Access-Client-Id": "id"],
      authorization: "MediaBrowser app"
    )
    #expect(merged["Authorization"] == "MediaBrowser app")
    #expect(merged["authorization"] == nil)
    #expect(merged["CF-Access-Client-Id"] == "id")
  }

  @Test func sessionDecodesWithoutCustomHeaders() throws {
    let json = #"{"serverURL":"http://127.0.0.1:18096","token":"t","userId":"u","userName":"tester","deviceId":"d"}"#
    let session = try JSONDecoder().decode(JellyfinSession.self, from: Data(json.utf8))
    #expect(session.customHeaders.isEmpty)
  }

  @Test func sessionRoundTripsHeaders() throws {
    let original = JellyfinSession(
      serverURL: URL(string: "https://jellyfin.example.com")!,
      token: "t",
      userId: "u",
      userName: "tester",
      deviceId: "d",
      customHeaders: ["CF-Access-Client-Id": "id", "CF-Access-Client-Secret": "secret"]
    )
    let data = try JSONEncoder().encode(original)
    let restored = try JSONDecoder().decode(JellyfinSession.self, from: data)
    #expect(restored == original)
    #expect(restored.customHeaders["CF-Access-Client-Secret"] == "secret")
  }

  @Test func downloadAndSubtitleRequestsCarryHeaders() {
    let session = JellyfinSession(
      serverURL: URL(string: "https://jellyfin.example.com")!,
      token: "TOK",
      userId: "UID",
      userName: "tester",
      deviceId: "DEV",
      customHeaders: ["CF-Access-Client-Id": "cid", "CF-Access-Client-Secret": "secret"]
    )

    let download = Endpoints.downloadRequest(session: session, itemId: "item", existingBytes: 10)
    #expect(download.value(forHTTPHeaderField: "CF-Access-Client-Id") == "cid")
    #expect(download.value(forHTTPHeaderField: "CF-Access-Client-Secret") == "secret")
    #expect(download.value(forHTTPHeaderField: "Authorization")?.contains(#"Token="TOK""#) == true)
    #expect(download.value(forHTTPHeaderField: "Range") == "bytes=10-")

    let subtitle = Endpoints.subtitleRequest(
      session: session,
      itemId: "item",
      mediaSourceId: "source",
      streamIndex: 0,
      format: "srt"
    )
    #expect(subtitle.value(forHTTPHeaderField: "CF-Access-Client-Id") == "cid")
    #expect(subtitle.value(forHTTPHeaderField: "Authorization")?.contains("TOK") == true)
  }
}
