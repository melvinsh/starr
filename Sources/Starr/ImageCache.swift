import AppKit
import CryptoKit
import StarrCore
import SwiftUI

final class SendableImageBox: @unchecked Sendable {
  let image: NSImage

  init(_ image: NSImage) {
    self.image = image
  }
}

actor ImageCache {
  private let memory = NSCache<NSString, SendableImageBox>()
  private let diskDirectory: URL
  private let urlSession: URLSession
  private var baseURL: URL?
  private var token = ""
  private var deviceId = "starr-images"
  private var customHeaders: [String: String] = [:]
  private var inFlight: [String: Task<SendableImageBox?, Never>] = [:]
  private var activeFetches = 0
  private let maxConcurrentFetches = 4
  private var waiters: [CheckedContinuation<Void, Never>] = []

  private static let memoryLimit = 200 * 1024 * 1024
  private static let diskLimit: Int64 = 500 * 1024 * 1024

  init() {
    memory.totalCostLimit = Self.memoryLimit
    let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    diskDirectory = caches.appending(path: "Starr/Images")
    try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)

    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 15
    configuration.timeoutIntervalForResource = 60
    urlSession = URLSession(configuration: configuration)

    pruneDiskCache()
  }

  func configure(
    baseURL: URL,
    token: String,
    deviceId: String,
    customHeaders: [String: String] = [:]
  ) {
    self.baseURL = baseURL
    self.token = token
    self.deviceId = deviceId
    self.customHeaders = customHeaders
  }

  func image(itemId: String, tag: String?, kind: ImageKind, maxWidth: Int) async -> SendableImageBox? {
    guard let baseURL else { return nil }
    let url = Endpoints.imageURL(baseURL: baseURL, itemId: itemId, tag: tag, kind: kind, maxWidth: maxWidth)
    let key = url.absoluteString
    if let cached = memory.object(forKey: key as NSString) {
      return cached
    }
    if let existing = inFlight[key] {
      return await existing.value
    }
    let task = Task<SendableImageBox?, Never> { [weak self] in
      await self?.load(url: url, key: key, maxWidth: maxWidth)
    }
    inFlight[key] = task
    let result = await task.value
    inFlight[key] = nil
    return result
  }

  private func load(url: URL, key: String, maxWidth: Int) async -> SendableImageBox? {
    await acquireFetchSlot()
    defer { releaseFetchSlot() }

    let data: Data
    let diskURL = diskFileURL(for: key)
    if let cached = try? Data(contentsOf: diskURL), !cached.isEmpty {
      data = cached
    } else {
      var request = URLRequest(url: url)
      Endpoints.apply(
        headers: Endpoints.mergedHeaders(
          custom: customHeaders,
          authorization: Endpoints.authHeader(token: token, deviceId: deviceId)
        ),
        to: &request
      )
      guard let (downloaded, response) = try? await urlSession.data(for: request),
        (response as? HTTPURLResponse)?.statusCode == 200
      else { return nil }
      data = downloaded
      try? data.write(to: diskURL, options: .atomic)
    }

    guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: maxWidth,
    ]
    guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
      return nil
    }
    let image = NSImage(
      cgImage: cgImage,
      size: NSSize(width: cgImage.width, height: cgImage.height)
    )
    let box = SendableImageBox(image)
    memory.setObject(box, forKey: key as NSString, cost: cgImage.bytesPerRow * cgImage.height)
    return box
  }

  // MARK: - Concurrency gate

  private func acquireFetchSlot() async {
    if activeFetches < maxConcurrentFetches {
      activeFetches += 1
      return
    }
    // The releasing fetch hands its slot straight to this waiter.
    await withCheckedContinuation { continuation in
      waiters.append(continuation)
    }
  }

  private func releaseFetchSlot() {
    if !waiters.isEmpty {
      waiters.removeFirst().resume()
      return
    }
    activeFetches -= 1
  }

  // MARK: - Disk cache

  private func diskFileURL(for key: String) -> URL {
    let digest = SHA256.hash(data: Data(key.utf8))
      .map { String(format: "%02x", $0) }
      .joined()
    return diskDirectory.appending(path: digest)
  }

  nonisolated private func pruneDiskCache() {
    let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
    guard let files = try? FileManager.default.contentsOfDirectory(
      at: diskDirectory,
      includingPropertiesForKeys: keys,
      options: [.skipsHiddenFiles]
    ) else { return }

    var entries: [(url: URL, size: Int64, date: Date)] = []
    for file in files {
      guard let values = try? file.resourceValues(forKeys: Set(keys)) else { continue }
      entries.append((file, Int64(values.fileSize ?? 0), values.contentModificationDate ?? .distantPast))
    }
    var total = entries.reduce(0) { $0 + $1.size }
    guard total > Self.diskLimit else { return }

    for entry in entries.sorted(by: { $0.date < $1.date }) {
      if total <= Self.diskLimit { break }
      try? FileManager.default.removeItem(at: entry.url)
      total -= entry.size
    }
  }
}

struct CachedImage: View {
  @EnvironmentObject private var app: AppModel

  let itemId: String
  let tag: String?
  let kind: ImageKind
  let maxWidth: Int

  @State private var image: NSImage?

  private var cacheKey: String {
    "\(itemId)|\(tag ?? "")|\(kind)|\(maxWidth)"
  }

  var body: some View {
    RoundedRectangle(cornerRadius: 8)
      .fill(Color.gray.opacity(0.15))
      .overlay {
        if let image {
          Image(nsImage: image)
            .resizable()
            .scaledToFill()
        }
      }
      .clipped()
      .clipShape(RoundedRectangle(cornerRadius: 8))
      .task(id: cacheKey) {
        image = nil
        image = await app.imageCache.image(
          itemId: itemId,
          tag: tag,
          kind: kind,
          maxWidth: maxWidth
        )?.image
      }
  }
}
