import Foundation

// MARK: - Ticks

public enum Ticks {
  public static let perSecond: Int64 = 10_000_000

  public static func FromSeconds(_ seconds: Double) -> Int64 {
    guard seconds.isFinite, seconds > 0 else { return 0 }
    return Int64((seconds * Double(perSecond)).rounded())
  }

  public static func ToSeconds(_ ticks: Int64) -> Double {
    guard ticks > 0 else { return 0 }
    return Double(ticks) / Double(perSecond)
  }
}

// MARK: - Enums

public enum ItemType: String, Codable, Sendable, CaseIterable {
  case movie = "Movie"
  case series = "Series"
  case season = "Season"
  case episode = "Episode"
  case audio = "Audio"
  case musicAlbum = "MusicAlbum"
}

public enum PlayMethod: String, Codable, Sendable {
  case directPlay = "DirectPlay"
}

public enum ImageKind: Sendable, Hashable {
  case primary
  case backdrop
}

// MARK: - DTOs

public struct AuthenticationResult: Decodable, Sendable {
  public let accessToken: String
  public let serverId: String?
  public let user: UserDto

  enum CodingKeys: String, CodingKey {
    case accessToken = "AccessToken"
    case serverId = "ServerId"
    case user = "User"
  }
}

public struct UserDto: Decodable, Sendable {
  public let id: String
  public let name: String
  public let serverId: String?

  enum CodingKeys: String, CodingKey {
    case id = "Id"
    case name = "Name"
    case serverId = "ServerId"
  }
}

public struct PublicSystemInfo: Decodable, Sendable {
  public let id: String?
  public let serverName: String?
  public let version: String?
  public let productName: String?

  enum CodingKeys: String, CodingKey {
    case id = "Id"
    case serverName = "ServerName"
    case version = "Version"
    case productName = "ProductName"
  }
}

public struct ItemsResponse: Decodable, Sendable {
  public let items: [ItemDto]
  public let totalRecordCount: Int

  enum CodingKeys: String, CodingKey {
    case items = "Items"
    case totalRecordCount = "TotalRecordCount"
  }

  public init(items: [ItemDto], totalRecordCount: Int) {
    self.items = items
    self.totalRecordCount = totalRecordCount
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    items = try c.decodeIfPresent([ItemDto].self, forKey: .items) ?? []
    totalRecordCount = try c.decodeIfPresent(Int.self, forKey: .totalRecordCount) ?? items.count
  }
}

public struct LibraryView: Decodable, Sendable, Identifiable {
  public let id: String
  public let name: String
  public let collectionType: String?

  enum CodingKeys: String, CodingKey {
    case id = "Id"
    case name = "Name"
    case collectionType = "CollectionType"
  }
}

public struct ItemDto: Decodable, Sendable {
  public let id: String
  public let name: String
  public let type: String
  public let sortName: String?
  public let seriesId: String?
  public let seasonId: String?
  public let seriesName: String?
  public let seasonName: String?
  public let album: String?
  public let albumId: String?
  public let albumArtist: String?
  public let artists: [String]?
  public let indexNumber: Int?
  public let parentIndexNumber: Int?
  public let runTimeTicks: Int64?
  public let productionYear: Int?
  public let overview: String?
  public let officialRating: String?
  public let communityRating: Double?
  public let dateCreated: String?
  public let imageTags: [String: String]?
  public let backdropImageTags: [String]?
  public let userData: UserItemDataDto?
  public let mediaSources: [MediaSourceInfo]?

  enum CodingKeys: String, CodingKey {
    case id = "Id"
    case name = "Name"
    case type = "Type"
    case sortName = "SortName"
    case seriesId = "SeriesId"
    case seasonId = "SeasonId"
    case seriesName = "SeriesName"
    case seasonName = "SeasonName"
    case album = "Album"
    case albumId = "AlbumId"
    case albumArtist = "AlbumArtist"
    case artists = "Artists"
    case indexNumber = "IndexNumber"
    case parentIndexNumber = "ParentIndexNumber"
    case runTimeTicks = "RunTimeTicks"
    case productionYear = "ProductionYear"
    case overview = "Overview"
    case officialRating = "OfficialRating"
    case communityRating = "CommunityRating"
    case dateCreated = "DateCreated"
    case imageTags = "ImageTags"
    case backdropImageTags = "BackdropImageTags"
    case userData = "UserData"
    case mediaSources = "MediaSources"
  }
}

public struct MediaSourceInfo: Decodable, Sendable {
  public let id: String?
  public let name: String?
  public let path: String?
  public let container: String?
  public let size: Int64?
  public let runTimeTicks: Int64?
  public let mediaStreams: [MediaStreamInfo]?

  enum CodingKeys: String, CodingKey {
    case id = "Id"
    case name = "Name"
    case path = "Path"
    case container = "Container"
    case size = "Size"
    case runTimeTicks = "RunTimeTicks"
    case mediaStreams = "MediaStreams"
  }
}

public struct MediaStreamInfo: Decodable, Sendable {
  public let index: Int
  public let type: String?
  public let codec: String?
  public let language: String?
  public let displayTitle: String?
  public let isExternal: Bool?
  public let isDefault: Bool?
  public let width: Int?
  public let height: Int?
  public let channels: Int?
  public let videoRangeType: String?

  enum CodingKeys: String, CodingKey {
    case index = "Index"
    case type = "Type"
    case codec = "Codec"
    case language = "Language"
    case displayTitle = "DisplayTitle"
    case isExternal = "IsExternal"
    case isDefault = "IsDefault"
    case width = "Width"
    case height = "Height"
    case channels = "Channels"
    case videoRangeType = "VideoRangeType"
  }
}

public struct UserItemDataDto: Decodable, Sendable {
  public let playbackPositionTicks: Int64?
  public let playCount: Int?
  public let isFavorite: Bool?
  public let played: Bool?
  public let lastPlayedDate: String?

  enum CodingKeys: String, CodingKey {
    case playbackPositionTicks = "PlaybackPositionTicks"
    case playCount = "PlayCount"
    case isFavorite = "IsFavorite"
    case played = "Played"
    case lastPlayedDate = "LastPlayedDate"
  }
}

// MARK: - Domain

public struct SubtitleRef: Codable, Sendable, Hashable {
  public let streamIndex: Int
  public let codec: String
  public let language: String?
  public let displayTitle: String?

  public init(streamIndex: Int, codec: String, language: String?, displayTitle: String?) {
    self.streamIndex = streamIndex
    self.codec = codec
    self.language = language
    self.displayTitle = displayTitle
  }

  /// Jellyfin codec name to the extension used by the subtitle stream endpoint.
  public var fileExtension: String? {
    switch codec.lowercased() {
    case "subrip", "srt", "mov_text": return "srt"
    case "ass": return "ass"
    case "ssa": return "ssa"
    case "webvtt", "vtt": return "vtt"
    default: return nil
    }
  }
}

public struct UserDataSnapshot: Codable, Sendable, Hashable {
  public var positionTicks: Int64
  public var played: Bool
  public var playCount: Int
  public var lastPlayedDate: String?
  public var isFavorite: Bool

  public init(
    positionTicks: Int64 = 0,
    played: Bool = false,
    playCount: Int = 0,
    lastPlayedDate: String? = nil,
    isFavorite: Bool = false
  ) {
    self.positionTicks = positionTicks
    self.played = played
    self.playCount = playCount
    self.lastPlayedDate = lastPlayedDate
    self.isFavorite = isFavorite
  }
}

public struct MediaItem: Sendable, Hashable, Identifiable {
  public var id: String
  public var name: String
  public var type: ItemType
  public var sortName: String
  public var seriesId: String?
  public var seasonId: String?
  public var seriesName: String?
  public var seasonName: String?
  public var albumId: String?
  public var album: String?
  public var albumArtist: String?
  public var indexNumber: Int?
  public var parentIndexNumber: Int?
  public var runtimeTicks: Int64?
  public var productionYear: Int?
  public var overview: String?
  public var officialRating: String?
  public var communityRating: Double?
  public var dateCreated: String?
  public var imageTag: String?
  public var backdropTag: String?
  public var mediaSourceId: String?
  public var container: String?
  public var sizeBytes: Int64?
  public var externalSubtitles: [SubtitleRef]
  public var videoSummary: String
  public var audioSummary: String
  public var userData: UserDataSnapshot

  public init(
    id: String,
    name: String,
    type: ItemType,
    sortName: String,
    seriesId: String? = nil,
    seasonId: String? = nil,
    seriesName: String? = nil,
    seasonName: String? = nil,
    albumId: String? = nil,
    album: String? = nil,
    albumArtist: String? = nil,
    indexNumber: Int? = nil,
    parentIndexNumber: Int? = nil,
    runtimeTicks: Int64? = nil,
    productionYear: Int? = nil,
    overview: String? = nil,
    officialRating: String? = nil,
    communityRating: Double? = nil,
    dateCreated: String? = nil,
    imageTag: String? = nil,
    backdropTag: String? = nil,
    mediaSourceId: String? = nil,
    container: String? = nil,
    sizeBytes: Int64? = nil,
    externalSubtitles: [SubtitleRef] = [],
    videoSummary: String = "",
    audioSummary: String = "",
    userData: UserDataSnapshot = UserDataSnapshot()
  ) {
    self.id = id
    self.name = name
    self.type = type
    self.sortName = sortName
    self.seriesId = seriesId
    self.seasonId = seasonId
    self.seriesName = seriesName
    self.seasonName = seasonName
    self.albumId = albumId
    self.album = album
    self.albumArtist = albumArtist
    self.indexNumber = indexNumber
    self.parentIndexNumber = parentIndexNumber
    self.runtimeTicks = runtimeTicks
    self.productionYear = productionYear
    self.overview = overview
    self.officialRating = officialRating
    self.communityRating = communityRating
    self.dateCreated = dateCreated
    self.imageTag = imageTag
    self.backdropTag = backdropTag
    self.mediaSourceId = mediaSourceId
    self.container = container
    self.sizeBytes = sizeBytes
    self.externalSubtitles = externalSubtitles
    self.videoSummary = videoSummary
    self.audioSummary = audioSummary
    self.userData = userData
  }
}

// MARK: - DTO to domain mapping

extension ItemDto {
  public func toMediaItem() -> MediaItem? {
    guard let type = ItemType(rawValue: type) else { return nil }
    let source = mediaSources?.first
    let streams = source?.mediaStreams ?? []

    let subtitles = streams.compactMap { stream -> SubtitleRef? in
      guard stream.type == "Subtitle", stream.isExternal == true, let codec = stream.codec else { return nil }
      return SubtitleRef(
        streamIndex: stream.index,
        codec: codec,
        language: stream.language,
        displayTitle: stream.displayTitle
      )
    }.filter { $0.fileExtension != nil }

    return MediaItem(
      id: id,
      name: name,
      type: type,
      sortName: sortName ?? name,
      seriesId: seriesId,
      seasonId: seasonId,
      seriesName: seriesName,
      seasonName: seasonName,
      albumId: albumId,
      album: album,
      albumArtist: albumArtist ?? artists?.first,
      indexNumber: indexNumber,
      parentIndexNumber: parentIndexNumber,
      runtimeTicks: runTimeTicks ?? source?.runTimeTicks,
      productionYear: productionYear,
      overview: overview,
      officialRating: officialRating,
      communityRating: communityRating,
      dateCreated: dateCreated,
      imageTag: imageTags?["Primary"],
      backdropTag: backdropImageTags?.first,
      mediaSourceId: source?.id,
      container: source?.container,
      sizeBytes: source?.size,
      externalSubtitles: subtitles,
      videoSummary: Self.videoSummary(streams: streams),
      audioSummary: Self.audioSummary(streams: streams),
      userData: UserDataSnapshot(
        positionTicks: userData?.playbackPositionTicks ?? 0,
        played: userData?.played ?? false,
        playCount: userData?.playCount ?? 0,
        lastPlayedDate: userData?.lastPlayedDate,
        isFavorite: userData?.isFavorite ?? false
      )
    )
  }

  static func videoSummary(streams: [MediaStreamInfo]) -> String {
    guard let video = streams.first(where: { $0.type == "Video" }) else { return "" }
    var parts: [String] = []
    if let codec = video.codec, !codec.isEmpty { parts.append(codec.uppercased()) }
    if let w = video.width, let h = video.height, w > 0, h > 0 { parts.append("\(w)×\(h)") }
    if let range = video.videoRangeType, !range.isEmpty, range.uppercased() != "SDR" {
      parts.append(range.uppercased())
    }
    return parts.joined(separator: " ")
  }

  static func audioSummary(streams: [MediaStreamInfo]) -> String {
    guard let audio = streams.first(where: { $0.type == "Audio" }) else { return "" }
    var parts: [String] = []
    if let codec = audio.codec, !codec.isEmpty { parts.append(codec.uppercased()) }
    if let label = Self.channelLabel(audio.channels) { parts.append(label) }
    return parts.joined(separator: " ")
  }

  static func channelLabel(_ channels: Int?) -> String? {
    switch channels {
    case 1: return "Mono"
    case 2: return "2.0"
    case 6: return "5.1"
    case 8: return "7.1"
    case let c?: return "\(c)ch"
    case nil: return nil
    }
  }
}
