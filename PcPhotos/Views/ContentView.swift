import SwiftUI
import Photos
import AppKit

enum AlbumSelection: Hashable {
    case allPhotos
    case album(String)
    case folder(String)
}

struct AssetRef: Hashable {
    let id: String
}

private struct IsFullScreenKey: EnvironmentKey {
    static let defaultValue: Bool = false
}
extension EnvironmentValues {
    var isFullScreen: Bool {
        get { self[IsFullScreenKey.self] }
        set { self[IsFullScreenKey.self] = newValue }
    }
}

struct ContentView: View {
    @EnvironmentObject var library: PhotoLibrary
    @State private var selection: AlbumSelection = .allPhotos
    @State private var assetPath: [AssetRef] = []
    @State private var focusedID: String?
    @State private var isFullScreen: Bool = false
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(selection: $selection)
        } detail: {
            NavigationStack(path: $assetPath) {
                detailRoot
                    .navigationTitle(detailTitle)
                    .navigationDestination(for: AssetRef.self) { ref in
                        PhotoDetailView(
                            initialID: ref.id,
                            allIDs: library.flatAssets.map(\.localIdentifier)
                        )
                    }
            }
        }
        .onChange(of: selection) { _, newValue in
            assetPath.removeAll()
            focusedID = nil
            switch newValue {
            case .allPhotos:
                library.loadAllPhotos()
            case .album(let id):
                library.loadAlbum(byID: id)
            case .folder:
                break
            }
        }
        .environment(\.isFullScreen, isFullScreen)
        .toolbar(isFullScreen ? .hidden : .visible, for: .windowToolbar)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willEnterFullScreenNotification)) { notification in
            if let window = notification.object as? NSWindow {
                window.styleMask.insert(.fullSizeContentView)
                window.titlebarAppearsTransparent = true
                window.titleVisibility = .hidden
                window.toolbar?.isVisible = false
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { _ in
            isFullScreen = true
            columnVisibility = .detailOnly
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) { notification in
            if let window = notification.object as? NSWindow {
                window.styleMask.remove(.fullSizeContentView)
                window.titlebarAppearsTransparent = false
                window.titleVisibility = .visible
                window.toolbar?.isVisible = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { _ in
            isFullScreen = false
            columnVisibility = .all
        }
    }

    @ViewBuilder
    private var detailRoot: some View {
        switch library.authorizationStatus {
        case .authorized, .limited:
            switch selection {
            case .allPhotos, .album:
                PhotoGridView(focusedID: $focusedID, onOpen: openAsset, onEscape: goUp)
            case .folder(let id):
                FolderContentView(folderID: id, onSelect: selectChild, onEscape: goUp)
            }
        case .denied, .restricted:
            ContentUnavailableView(
                "沒有相簿存取權限",
                systemImage: "lock.shield",
                description: Text("請至 系統設定 → 隱私權與安全性 → 照片 開啟 PcPhotos 存取權")
            )
        case .notDetermined:
            ProgressView("請求權限中…")
        @unknown default:
            EmptyView()
        }
    }

    private func openAsset(_ asset: PHAsset) {
        focusedID = asset.localIdentifier
        assetPath.append(AssetRef(id: asset.localIdentifier))
    }

    private func selectChild(_ node: PhotoLibrary.SidebarNode) {
        switch node.kind {
        case .album: selection = .album(node.id)
        case .folder: selection = .folder(node.id)
        }
    }

    private func goUp() -> Bool {
        let id: String
        switch selection {
        case .allPhotos: return false
        case .album(let i): id = i
        case .folder(let i): id = i
        }
        if let parent = library.parentByID[id] {
            selection = .folder(parent)
        } else {
            selection = .allPhotos
        }
        return true
    }

    private var detailTitle: String {
        switch selection {
        case .allPhotos: return "所有照片"
        case .album(let id): return library.albumsByID[id]?.title ?? "相簿"
        case .folder(let id): return library.folderTitle(id: id) ?? "資料夾"
        }
    }
}
