import Foundation

public enum CustomHeaderError: LocalizedError, Equatable {
  case missingColon(String)
  case invalidName(String)

  public var errorDescription: String? {
    switch self {
    case .missingColon(let line):
      return "Header line is missing a colon: \(line)"
    case .invalidName(let line):
      return "Invalid header name: \(line)"
    }
  }
}

/// Parses `Name: Value` lines into request headers.
public enum CustomHeaders {
  /// Blank lines and lines starting with `#` are ignored. The first colon separates name and value.
  public static func parse(_ text: String) throws -> [String: String] {
    var headers: [String: String] = [:]
    for rawLine in text.split(whereSeparator: \.isNewline) {
      let line = rawLine.trimmingCharacters(in: .whitespaces)
      if line.isEmpty || line.hasPrefix("#") { continue }
      guard let colon = line.firstIndex(of: ":") else {
        throw CustomHeaderError.missingColon(line)
      }
      let name = line[..<colon].trimmingCharacters(in: .whitespaces)
      let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
      guard isValidName(name) else {
        throw CustomHeaderError.invalidName(line)
      }
      headers[name] = value
    }
    return headers
  }

  public static func format(_ headers: [String: String]) -> String {
    headers
      .sorted { $0.key.localizedCaseInsensitiveCompare($1.key) == .orderedAscending }
      .map { "\($0.key): \($0.value)" }
      .joined(separator: "\n")
  }

  /// RFC 9110 token characters.
  static func isValidName(_ name: String) -> Bool {
    guard !name.isEmpty else { return false }
    return name.unicodeScalars.allSatisfy { tokenCharacters.contains($0) }
  }

  private static let tokenCharacters = CharacterSet(
    charactersIn: "!#$%&'*+-.^_`|~0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"
  )
}
