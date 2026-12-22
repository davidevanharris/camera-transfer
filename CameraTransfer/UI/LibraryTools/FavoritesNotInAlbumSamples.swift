import Foundation

/// Screenshot mode (`-SampleScreen library-favorites-album`): a made-up library for Favorites Not in an
/// Album. Every item is synthetic (generated names, sizes and times); nothing reads Photos, and album
/// changes only change this in-memory library.
final class FavAlbumSampleLibrary: FavAlbumLibrary, @unchecked Sendable {
    private let lock = NSLock()
    private var albumMembers: [String: [String]] = [:]
    private let favoriteItems: [FavAlbumItem]
    private let sharedItems: [FavAlbumItem]
    private let burstNeighbours: [FavAlbumItem]

    static let sharedAlbum = FavAlbumAlbum(id: "sample-shared-1", title: "Family Trip", shared: true, count: 18)
    static let otherShared = FavAlbumAlbum(id: "sample-shared-2", title: "Garden Birds", shared: true, count: 0)
    static let ownAlbum = FavAlbumAlbum(id: "sample-own-1", title: "Prints", shared: false, count: 0)

    init() {
        // 30 favorites, one every 19 hours back from 1 Dec 2026, every fifth a video.
        let start = 1_796_083_200.0
        var favorites: [FavAlbumItem] = []
        for index in 0..<30 {
            let video = index % 5 == 4
            favorites.append(FavAlbumItem(id: "sample-fav-\(index)", kind: video ? .video : .photo,
                                          created: start - Double(index) * 68_400 + 0.25,
                                          width: video ? 3840 : 4032, height: video ? 2160 : 3024,
                                          duration: video ? 12 + Double(index) : 0,
                                          filename: String(format: video ? "IMG_%04ld.MOV" : "IMG_%04ld.HEIC", 1000 + index),
                                          isFavorite: true))
        }
        // A burst: three favorites in one second; the album has one copy without a name.
        let burstTime = start - 40 * 68_400
        for frame in 0..<3 {
            favorites.append(FavAlbumItem(id: "sample-burst-\(frame)", kind: .photo, created: burstTime + Double(frame) * 0.1,
                                          width: 4032, height: 3024, filename: nil, isFavorite: true))
        }
        favoriteItems = favorites
        burstNeighbours = []
        // The shared album holds smaller copies of the older half (rotated in one case).
        var shared: [FavAlbumItem] = []
        for item in favorites.prefix(30) where item.id.hasSuffix("0") || Int(item.id.split(separator: "-").last ?? "") ?? 0 >= 14 {
            let rotated = item.id == "sample-fav-20"
            shared.append(FavAlbumItem(id: "copy-" + item.id, kind: item.kind, created: item.created.map { $0.rounded(.down) },
                                       width: item.kind == .video ? 1280 : (rotated ? 1536 : 2048),
                                       height: item.kind == .video ? 720 : (rotated ? 2048 : 1536),
                                       duration: item.duration, filename: item.filename))
        }
        shared.append(FavAlbumItem(id: "copy-burst", kind: .photo, created: burstTime, width: 2048, height: 1536, filename: nil))
        sharedItems = shared
    }

    func albums() async -> [FavAlbumAlbum] {
        [Self.sharedAlbum, Self.otherShared, Self.ownAlbum]
    }

    func favorites(control: LTRunControl) async throws -> [FavAlbumItem] { favoriteItems }

    func albumItems(_ albumID: String, control: LTRunControl) async throws -> [FavAlbumItem] {
        switch albumID {
        case Self.sharedAlbum.id:
            return sharedItems
        default:
            let ids = Set(lock.withLock { albumMembers[albumID] ?? [] })
            return favoriteItems.filter { ids.contains($0.id) }
        }
    }

    func libraryItems(inSeconds seconds: [Int64], excluding: Set<String>, control: LTRunControl) async throws -> [FavAlbumItem] {
        burstNeighbours
    }

    func permissions(for albumID: String) async -> (add: Bool, remove: Bool) {
        albumID == Self.ownAlbum.id ? (true, true) : (false, false)
    }

    func add(_ ids: [String], to albumID: String) async throws -> [String] {
        lock.withLock {
            var members = albumMembers[albumID] ?? []
            let fresh = ids.filter { !members.contains($0) }
            members.append(contentsOf: fresh)
            albumMembers[albumID] = members
            return fresh
        }
    }

    func remove(_ ids: [String], from albumID: String) async throws {
        let out = Set(ids)
        lock.withLock { albumMembers[albumID]?.removeAll { out.contains($0) } }
    }

    func findAlbum(title: String) async -> String? {
        lock.withLock { albumMembers.keys.contains("helper|" + title) ? "helper|" + title : nil }
    }

    func createAlbum(title: String) async throws -> String {
        lock.withLock {
            albumMembers["helper|" + title] = albumMembers["helper|" + title] ?? []
            return "helper|" + title
        }
    }

    func members(of albumID: String) async -> [String] {
        lock.withLock { albumMembers[albumID] ?? [] }
    }
}
