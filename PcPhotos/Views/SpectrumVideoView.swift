import SwiftUI

struct SpectrumVideoView: NSViewRepresentable {
    let path: String
    let controller: VideoController

    func makeNSView(context: Context) -> AVFMetalView {
        let view = AVFMetalView()
        view.load(path: path)
        controller.startPolling(view: view)
        return view
    }

    func updateNSView(_ nsView: AVFMetalView, context: Context) {
        controller.startPolling(view: nsView)
    }

    static func dismantleNSView(_ nsView: AVFMetalView, coordinator: ()) {
        nsView.stop()
    }
}
