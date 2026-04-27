import SwiftUI
import Photos

struct PhotoGridView: View {
    @EnvironmentObject var library: PhotoLibrary
    @Binding var focusedID: String?
    let onOpen: (PHAsset) -> Void
    let onEscape: () -> Bool

    @FocusState private var isFocused: Bool
    @State private var contentWidth: CGFloat = 0

    private static let cellMinSize: CGFloat = 130
    private static let spacing: CGFloat = 2
    private static let horizontalPadding: CGFloat = 8

    private var columnCount: Int {
        let usable = contentWidth - 2 * Self.horizontalPadding
        guard usable > 0 else { return 1 }
        return max(1, Int((usable + Self.spacing) / (Self.cellMinSize + Self.spacing)))
    }

    var body: some View {
        if library.sections.isEmpty {
            ContentUnavailableView("沒有照片", systemImage: "photo.stack")
        } else {
            gridScroll
        }
    }

    private var gridScroll: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16, pinnedViews: [.sectionHeaders]) {
                        ForEach(library.sections) { section in
                            Section {
                                let columns = Array(
                                    repeating: GridItem(.flexible(), spacing: Self.spacing),
                                    count: columnCount
                                )
                                LazyVGrid(columns: columns, spacing: Self.spacing) {
                                    ForEach(section.assets, id: \.localIdentifier) { asset in
                                        cell(asset)
                                    }
                                }
                                .padding(.horizontal, Self.horizontalPadding)
                            } header: {
                                Text(section.title)
                                    .font(.headline)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(.bar)
                            }
                        }
                    }
                }
                .focusable()
                .focused($isFocused)
                .focusEffectDisabled()
                .onAppear {
                    contentWidth = geo.size.width
                    isFocused = true
                }
                .onChange(of: geo.size.width) { _, w in contentWidth = w }
                .onKeyPress(.leftArrow) { move(-1, proxy: proxy) }
                .onKeyPress(.rightArrow) { move(1, proxy: proxy) }
                .onKeyPress(.upArrow) { move(-columnCount, proxy: proxy) }
                .onKeyPress(.downArrow) { move(columnCount, proxy: proxy) }
                .onKeyPress(.return) { openFocused() }
                .onKeyPress(.space) { openFocused() }
                .onKeyPress(.escape) { onEscape() ? .handled : .ignored }
            }
        }
    }

    private func cell(_ asset: PHAsset) -> some View {
        PhotoThumbnailView(asset: asset)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if focusedID == asset.localIdentifier {
                    Rectangle()
                        .strokeBorder(Color.accentColor, lineWidth: 3)
                }
            }
            .id(asset.localIdentifier)
            .contentShape(Rectangle())
            .gesture(
                TapGesture(count: 2)
                    .onEnded {
                        focusedID = asset.localIdentifier
                        isFocused = true
                        onOpen(asset)
                    }
                    .exclusively(before:
                        TapGesture(count: 1).onEnded {
                            focusedID = asset.localIdentifier
                            isFocused = true
                        }
                    )
            )
    }

    private func move(_ delta: Int, proxy: ScrollViewProxy) -> KeyPress.Result {
        let assets = library.flatAssets
        guard !assets.isEmpty else { return .ignored }
        let current = focusedID
            .flatMap { id in assets.firstIndex(where: { $0.localIdentifier == id }) }
            ?? 0
        let target = max(0, min(assets.count - 1, current + delta))
        let newID = assets[target].localIdentifier
        focusedID = newID
        withAnimation(.easeOut(duration: 0.1)) {
            proxy.scrollTo(newID, anchor: .center)
        }
        return .handled
    }

    private func openFocused() -> KeyPress.Result {
        guard let id = focusedID,
              let asset = library.findAsset(byID: id) else { return .ignored }
        onOpen(asset)
        return .handled
    }
}
