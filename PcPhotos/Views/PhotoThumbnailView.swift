import SwiftUI
import Photos

struct PhotoThumbnailView: View {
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
                if asset.mediaType == .video {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            Image(systemName: "video.fill")
                                .foregroundStyle(.white)
                                .padding(4)
                                .background(.black.opacity(0.5), in: Circle())
                                .padding(4)
                        }
                    }
                }
            }
            .onAppear { load(targetSize: geo.size) }
            .onDisappear { cancel() }
        }
    }

    private func load(targetSize size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        requestID = Self.manager.requestImage(
            for: asset,
            targetSize: target,
            contentMode: .aspectFill,
            options: options
        ) { img, _ in
            if let img { self.image = img }
        }
    }

    private func cancel() {
        if let id = requestID { Self.manager.cancelImageRequest(id) }
        requestID = nil
    }
}
