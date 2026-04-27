import SwiftUI
import PhotosUI
import Photos

struct LivePhotoView: NSViewRepresentable {
    let livePhoto: PHLivePhoto
    var muted: Bool = false
    var autoPlayOnAppear: Bool = true

    func makeNSView(context: Context) -> PHLivePhotoView {
        let view = PHLivePhotoView()
        view.livePhoto = livePhoto
        view.contentMode = .aspectFit
        view.isMuted = muted
        if autoPlayOnAppear {
            // Tiny delay so the view has a frame before kicking off motion.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak view] in
                view?.startPlayback(with: .full)
            }
        }
        return view
    }

    func updateNSView(_ nsView: PHLivePhotoView, context: Context) {
        if nsView.livePhoto !== livePhoto {
            nsView.livePhoto = livePhoto
            if autoPlayOnAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak nsView] in
                    nsView?.startPlayback(with: .full)
                }
            }
        }
        nsView.isMuted = muted
    }

    static func dismantleNSView(_ nsView: PHLivePhotoView, coordinator: ()) {
        nsView.stopPlayback()
        nsView.livePhoto = nil
    }
}
