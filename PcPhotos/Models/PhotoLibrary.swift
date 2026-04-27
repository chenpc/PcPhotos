import Photos
import SwiftUI

@MainActor
final class PhotoLibrary: ObservableObject {
    @Published var authorizationStatus: PHAuthorizationStatus = .notDetermined
    @Published var sections: [PhotoSection] = []
    @Published var flatAssets: [PHAsset] = []
    @Published var sidebarRoots: [SidebarNode] = []
    @Published var albumsByID: [String: AlbumItem] = [:]
    @Published var parentByID: [String: String] = [:]

    struct PhotoSection: Identifiable {
        let id: Date
        let title: String
        let assets: [PHAsset]
    }

    struct AlbumItem: Identifiable, Hashable {
        let id: String
        let title: String
        let count: Int
        let collection: PHAssetCollection

        static func == (lhs: AlbumItem, rhs: AlbumItem) -> Bool { lhs.id == rhs.id }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    struct SidebarNode: Identifiable, Hashable {
        let id: String
        let title: String
        let kind: Kind
        let children: [SidebarNode]?

        enum Kind: Hashable {
            case album(count: Int)
            case folder
        }

        static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
        func hash(into hasher: inout Hasher) { hasher.combine(id) }
    }

    private static let dayHeaderFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .full
        f.timeStyle = .none
        return f
    }()

    func requestAuthorizationAndLoad() async {
        let cached = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        let status: PHAuthorizationStatus
        if cached == .notDetermined {
            status = await withCheckedContinuation { cont in
                PHPhotoLibrary.requestAuthorization(for: .readWrite) { cont.resume(returning: $0) }
            }
        } else {
            status = cached
        }
        self.authorizationStatus = status
        guard status == .authorized || status == .limited else { return }
        loadSidebar()
        loadAllPhotos()
    }

    func childrenOfFolder(id: String) -> [SidebarNode] {
        func walk(_ nodes: [SidebarNode]) -> [SidebarNode]? {
            for node in nodes {
                if node.id == id { return node.children ?? [] }
                if let kids = node.children, let result = walk(kids) { return result }
            }
            return nil
        }
        return walk(sidebarRoots) ?? []
    }

    func folderTitle(id: String) -> String? {
        func walk(_ nodes: [SidebarNode]) -> String? {
            for node in nodes {
                if node.id == id { return node.title }
                if let kids = node.children, let result = walk(kids) { return result }
            }
            return nil
        }
        return walk(sidebarRoots)
    }

    func coverAsset(for albumID: String) -> PHAsset? {
        guard let item = albumsByID[albumID] else { return nil }
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        opts.fetchLimit = 1
        return PHAsset.fetchAssets(in: item.collection, options: opts).firstObject
    }

    func findAsset(byID id: String) -> PHAsset? {
        PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
    }

    func loadAllPhotos() {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let result = PHAsset.fetchAssets(with: options)
        rebuildSections(from: result)
    }

    func loadAlbum(byID id: String) {
        guard let item = albumsByID[id] else { return }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let result = PHAsset.fetchAssets(in: item.collection, options: options)
        rebuildSections(from: result)
    }

    private func rebuildSections(from result: PHFetchResult<PHAsset>) {
        var buckets: [Date: [PHAsset]] = [:]
        let calendar = Calendar.current
        result.enumerateObjects { asset, _, _ in
            let day = calendar.startOfDay(for: asset.creationDate ?? .distantPast)
            buckets[day, default: []].append(asset)
        }
        let built = buckets.keys.sorted(by: >).map { date in
            PhotoSection(
                id: date,
                title: Self.dayHeaderFormatter.string(from: date),
                assets: buckets[date] ?? []
            )
        }
        self.sections = built
        self.flatAssets = built.flatMap { $0.assets }
    }

    private func loadSidebar() {
        var lookup: [String: AlbumItem] = [:]
        var parents: [String: String] = [:]
        let top = collectAll(PHCollectionList.fetchTopLevelUserCollections(with: nil))
        let roots = top.compactMap {
            makeNode(for: $0, lookup: &lookup, parents: &parents, parentID: nil)
        }
        self.albumsByID = lookup
        self.parentByID = parents
        self.sidebarRoots = roots.sorted {
            $0.title.localizedCompare($1.title) == .orderedAscending
        }
    }

    private func makeNode(
        for collection: PHCollection,
        lookup: inout [String: AlbumItem],
        parents: inout [String: String],
        parentID: String?
    ) -> SidebarNode? {
        if let album = collection as? PHAssetCollection {
            let count = PHAsset.fetchAssets(in: album, options: nil).count
            guard count > 0 else { return nil }
            let id = album.localIdentifier
            if let parentID { parents[id] = parentID }
            lookup[id] = AlbumItem(
                id: id,
                title: album.localizedTitle ?? "Untitled",
                count: count,
                collection: album
            )
            return SidebarNode(
                id: id,
                title: album.localizedTitle ?? "Untitled",
                kind: .album(count: count),
                children: nil
            )
        }
        if let folder = collection as? PHCollectionList {
            let id = folder.localIdentifier
            if let parentID { parents[id] = parentID }
            let children = collectAll(PHCollection.fetchCollections(in: folder, options: nil))
            let kids = children.compactMap {
                makeNode(for: $0, lookup: &lookup, parents: &parents, parentID: id)
            }
            guard !kids.isEmpty else { return nil }
            return SidebarNode(
                id: id,
                title: folder.localizedTitle ?? "Untitled",
                kind: .folder,
                children: kids.sorted {
                    $0.title.localizedCompare($1.title) == .orderedAscending
                }
            )
        }
        return nil
    }

    private func collectAll<T: PHObject>(_ result: PHFetchResult<T>) -> [T] {
        var arr: [T] = []
        result.enumerateObjects { obj, _, _ in arr.append(obj) }
        return arr
    }
}
