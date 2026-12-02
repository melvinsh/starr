import Foundation

public actor LibraryService {
  public init() {}

  /// Full refresh: validate the session with `/Views`, fetch every item, replace the cache.
  @discardableResult
  public func syncAll(api: JellyfinAPI, store: LibraryStore) async throws -> Int {
    let views = try await api.fetchViews()
    print("[Starr] library views: \(views.map(\.name).joined(separator: ", "))")

    let dtos = try await api.fetchItems(types: ItemType.allCases)
    let items = dtos.compactMap { $0.toMediaItem() }
    try await store.replaceLibrary(items: items)
    return items.count
  }
}
