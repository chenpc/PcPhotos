import SwiftUI
import Photos

struct FolderContentView: View {
    @EnvironmentObject var library: PhotoLibrary
    let folderID: String
    let onSelect: (PhotoLibrary.SidebarNode) -> Void
    let onEscape: () -> Bool

    @FocusState private var isFocused: Bool

    private let columns = [GridItem(.adaptive(minimum: 180), spacing: 16)]

    var body: some View {
        let children = library.childrenOfFolder(id: folderID)
        Group {
            if children.isEmpty {
                ContentUnavailableView("空資料夾", systemImage: "folder")
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 20) {
                        ForEach(children) { node in
                            TileView(node: node)
                                .contentShape(Rectangle())
                                .onTapGesture(count: 2) { onSelect(node) }
                        }
                    }
                    .padding(20)
                }
            }
        }
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onAppear { isFocused = true }
        .onKeyPress(.escape) { onEscape() ? .handled : .ignored }
    }
}

private struct TileView: View {
    @EnvironmentObject var library: PhotoLibrary
    let node: PhotoLibrary.SidebarNode

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            cover
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(.separator, lineWidth: 0.5)
                )
            Text(node.title)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
            Text(subtitle)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    @ViewBuilder
    private var cover: some View {
        switch node.kind {
        case .album:
            if let cover = library.coverAsset(for: node.id) {
                CoverThumbnail(asset: cover)
            } else {
                placeholder(systemImage: "photo")
            }
        case .folder:
            placeholder(systemImage: "folder.fill")
        }
    }

    private func placeholder(systemImage: String) -> some View {
        ZStack {
            Color(nsColor: .quaternaryLabelColor)
            Image(systemName: systemImage)
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
        }
    }

    private var subtitle: String {
        switch node.kind {
        case .album(let count): return "\(count) 張"
        case .folder:
            let kids = library.childrenOfFolder(id: node.id)
            return "\(kids.count) 個項目"
        }
    }
}

private struct CoverThumbnail: View {
    let asset: PHAsset
    @State private var image: NSImage?
    @State private var requestID: PHImageRequestID?

    private static let manager = PHCachingImageManager()

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(nsColor: .quaternaryLabelColor)
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                }
            }
            .onAppear { load(size: geo.size) }
            .onDisappear {
                if let id = requestID { Self.manager.cancelImageRequest(id) }
            }
        }
    }

    private func load(size: CGSize) {
        guard size.width > 0 else { return }
        let opts = PHImageRequestOptions()
        opts.deliveryMode = .opportunistic
        opts.resizeMode = .fast
        opts.isNetworkAccessAllowed = true
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        requestID = Self.manager.requestImage(
            for: asset,
            targetSize: target,
            contentMode: .aspectFill,
            options: opts
        ) { img, _ in
            if let img { self.image = img }
        }
    }
}
