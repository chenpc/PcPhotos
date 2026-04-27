import SwiftUI

struct SidebarView: View {
    @EnvironmentObject var library: PhotoLibrary
    @Binding var selection: AlbumSelection

    var body: some View {
        List(selection: $selection) {
            Section("資料庫") {
                Label("所有照片", systemImage: "photo.on.rectangle.angled")
                    .tag(AlbumSelection.allPhotos)
            }
            if !library.sidebarRoots.isEmpty {
                Section("我的相簿") {
                    OutlineGroup(
                        library.sidebarRoots,
                        id: \.id,
                        children: \.children
                    ) { node in
                        SidebarNodeRow(node: node)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("PcPhotos")
        .frame(minWidth: 220)
    }
}

private struct SidebarNodeRow: View {
    let node: PhotoLibrary.SidebarNode

    var body: some View {
        switch node.kind {
        case .folder:
            Label(node.title, systemImage: "folder")
                .tag(AlbumSelection.folder(node.id))
        case .album(let count):
            HStack {
                Label(node.title, systemImage: "rectangle.stack")
                Spacer()
                Text("\(count)")
                    .foregroundStyle(.secondary)
                    .font(.caption)
                    .monospacedDigit()
            }
            .tag(AlbumSelection.album(node.id))
        }
    }
}
