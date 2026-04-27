import SwiftUI
import Photos
import AVFoundation
import ImageIO

struct PhotoDetailView: View {
    let initialID: String
    let allIDs: [String]

    @EnvironmentObject var library: PhotoLibrary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isFullScreen) private var isFullScreen
    @State private var currentID: String
    @State private var asset: PHAsset?
    @State private var image: NSImage?
    @State private var imageIsHDR: Bool = false
    @State private var livePhoto: PHLivePhoto?
    @State private var imageRequestID: PHImageRequestID?
    @State private var livePhotoRequestID: PHImageRequestID?
    @State private var exif: [String: Any]?
    @State private var fileSize: Int64?
    @State private var showInspector: Bool = false
    @State private var videoRequestID: PHImageRequestID?
    @State private var videoURL: URL?
    @State private var videoController = VideoController()
    @FocusState private var isFocused: Bool

    init(initialID: String, allIDs: [String]) {
        self.initialID = initialID
        self.allIDs = allIDs
        _currentID = State(initialValue: initialID)
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                Color.black
                content
                if videoURL != nil && !isFullScreen {
                    VideoControlBar(controller: videoController)
                        .padding(.bottom, 14)
                        .padding(.horizontal, 24)
                }
            }
            if let asset, !isFullScreen {
                metaBar(asset: asset)
            }
        }
        .ignoresSafeArea(isFullScreen ? .all : [])
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onAppear {
            isFocused = true
            resolve()
        }
        .onChange(of: currentID) { _, _ in resolve() }
        .onDisappear { teardownAll() }
        .onKeyPress(.leftArrow) { move(-1) }
        .onKeyPress(.rightArrow) { move(1) }
        .onKeyPress(.upArrow) { move(-1) }
        .onKeyPress(.downArrow) { move(1) }
        .onKeyPress(.space) { togglePlay() }
        .onKeyPress(.escape) { dismiss(); return .handled }
        .onKeyPress("f") { toggleFullScreen() }
        .onKeyPress("i") { showInspector.toggle(); return .handled }
        .inspector(isPresented: $showInspector) {
            PhotoInspectorView(
                asset: asset,
                exif: exif,
                fileSize: fileSize,
                isHDR: imageIsHDR || (asset?.mediaSubtypes.contains(.photoHDR) ?? false)
            )
            .inspectorColumnWidth(min: 260, ideal: 300, max: 380)
        }
    }

    @ViewBuilder
    private var content: some View {
        if let path = videoURL?.path {
            SpectrumVideoView(path: path, controller: videoController)
        } else if let livePhoto {
            LivePhotoView(livePhoto: livePhoto)
                .aspectRatio(livePhoto.size, contentMode: .fit)
                .padding(8)
        } else if let image {
            HDRImageView(image: image, dynamicRange: imageIsHDR ? .high : .standard)
                .aspectRatio(image.size, contentMode: .fit)
                .padding(8)
        } else {
            ProgressView()
                .controlSize(.large)
                .tint(.white)
        }
    }

    private func metaBar(asset: PHAsset) -> some View {
        HStack(spacing: 16) {
            if let date = asset.creationDate {
                Label(date.formatted(date: .abbreviated, time: .shortened), systemImage: "calendar")
            }
            Label("\(asset.pixelWidth) × \(asset.pixelHeight)", systemImage: "ruler")
            if asset.mediaType == .video {
                Label(formatDuration(asset.duration), systemImage: "video")
            }
            if let badge = hdrBadge(asset: asset) {
                Text(badge)
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 3))
                    .foregroundStyle(.primary)
            }
            if videoController.gyroAvailable {
                Label("Gyro", systemImage: "gyroscope")
                    .foregroundStyle(.green)
            }
            Spacer()
            if let idx = allIDs.firstIndex(of: currentID) {
                Text("\(idx + 1) / \(allIDs.count)")
                    .monospacedDigit()
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial)
    }

    private func hdrBadge(asset: PHAsset) -> String? {
        if asset.mediaType == .video {
            return videoController.hdrType
        }
        if imageIsHDR || asset.mediaSubtypes.contains(.photoHDR) {
            return "HDR"
        }
        return nil
    }

    private func formatDuration(_ d: TimeInterval) -> String {
        let total = Int(d.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func move(_ delta: Int) -> KeyPress.Result {
        guard let idx = allIDs.firstIndex(of: currentID) else { return .ignored }
        let target = max(0, min(allIDs.count - 1, idx + delta))
        guard target != idx else { return .handled }
        currentID = allIDs[target]
        return .handled
    }

    private func togglePlay() -> KeyPress.Result {
        guard videoURL != nil else { return .ignored }
        videoController.togglePlayPause()
        return .handled
    }

    private func toggleFullScreen() -> KeyPress.Result {
        guard let window = NSApp.keyWindow else { return .ignored }
        window.toggleFullScreen(nil)
        return .handled
    }

    private func resolve() {
        cancelPending()
        teardownVideo()
        imageIsHDR = false
        livePhoto = nil
        exif = nil
        fileSize = nil

        asset = library.findAsset(byID: currentID)
        guard let asset else { return }

        if asset.mediaType == .video {
            image = nil
            Self.imageManager.stopCachingImagesForAllAssets()
            requestVideoAsset(for: asset)
        } else if asset.mediaSubtypes.contains(.photoLive) {
            requestStill(for: asset, hdrUpgrade: false)
            requestLivePhoto(for: asset)
        } else {
            requestStill(for: asset, hdrUpgrade: true)
            prefetchNeighbors()
        }
    }

    private func cancelPending() {
        if let id = imageRequestID {
            Self.imageManager.cancelImageRequest(id)
            imageRequestID = nil
        }
        if let id = videoRequestID {
            PHImageManager.default().cancelImageRequest(id)
            videoRequestID = nil
        }
        if let id = livePhotoRequestID {
            PHImageManager.default().cancelImageRequest(id)
            livePhotoRequestID = nil
        }
    }

    private func requestLivePhoto(for asset: PHAsset) {
        let requested = currentID
        let opts = PHLivePhotoRequestOptions()
        opts.deliveryMode = .opportunistic
        opts.isNetworkAccessAllowed = true
        livePhotoRequestID = PHImageManager.default().requestLivePhoto(
            for: asset,
            targetSize: Self.targetSize,
            contentMode: .aspectFit,
            options: opts
        ) { lp, info in
            guard requested == currentID, let lp else { return }
            // Filter out degraded delivery (we want the final live photo)
            let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
            self.livePhoto = lp
            if !degraded {
                // final delivery — swap in. (We accept degraded too — better than blank.)
            }
        }
    }

    private func teardownVideo() {
        videoController.reset()
        videoURL = nil
    }

    private func teardownAll() {
        cancelPending()
        videoController.stopPolling()
        videoURL = nil
        Self.imageManager.stopCachingImagesForAllAssets()
    }

    private func requestStill(for asset: PHAsset, hdrUpgrade: Bool) {
        let requested = currentID
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.isNetworkAccessAllowed = true
        options.resizeMode = .fast
        imageRequestID = Self.imageManager.requestImage(
            for: asset,
            targetSize: Self.targetSize,
            contentMode: .aspectFit,
            options: options
        ) { img, _ in
            guard requested == currentID, let img else { return }
            self.image = img
        }

        guard hdrUpgrade else { return }

        // HDR / RAW upgrade: load original file URL off the main thread so
        // HEIC gain-map / RAW sub-image decoding doesn't compete with video
        // playback or block UI.
        Task { @MainActor in
            let editOpts = PHContentEditingInputRequestOptions()
            editOpts.isNetworkAccessAllowed = true
            let input: PHContentEditingInput? = await withCheckedContinuation { cont in
                asset.requestContentEditingInput(with: editOpts) { input, _ in
                    cont.resume(returning: input)
                }
            }
            guard requested == self.currentID,
                  let url = input?.fullSizeImageURL else { return }
            let decoded = await Task.detached(priority: .userInitiated) { () -> (NSImage, Bool, [String: Any]?, Int64?)? in
                guard let img = Self.loadImage(at: url) else { return nil }
                let isHDR = Self.detectHDR(at: url)
                let props = Self.loadExif(at: url)
                let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? Int64
                return (img, isHDR, props, size)
            }.value
            guard requested == self.currentID, let (img, isHDR, props, size) = decoded else { return }
            self.image = img
            self.imageIsHDR = isHDR
            self.exif = props
            self.fileSize = size
        }
    }

    private static func loadExif(at url: URL) -> [String: Any]? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any]
        else { return nil }
        return props
    }

    private static let rawExtensions: Set<String> = [
        "arw", "cr2", "cr3", "crw", "nef", "nrw", "raf", "rw2", "rwl",
        "orf", "pef", "srw", "dng", "iiq", "3fr", "fff", "mrw", "x3f",
        "kdc", "erf", "mef", "raw"
    ]

    private static func isCameraRaw(_ url: URL) -> Bool {
        rawExtensions.contains(url.pathExtension.lowercased())
    }

    private static func loadImage(at url: URL) -> NSImage? {
        if isCameraRaw(url) {
            return loadCameraRaw(url: url)
        }
        return NSImage(contentsOf: url)
    }

    /// For camera RAW, prefer the embedded camera-baked JPEG preview over Apple's
    /// RAW decode (which often differs from the camera's intended look).
    private static func loadCameraRaw(url: URL) -> NSImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let count = CGImageSourceGetCount(src)
        if count > 1 {
            for i in 1..<count {
                if let cg = CGImageSourceCreateImageAtIndex(src, i, nil),
                   cg.width > 1000 {
                    return NSImage(cgImage: cg,
                                   size: NSSize(width: cg.width, height: cg.height))
                }
            }
        }
        // Fallback to ImageIO thumbnail if no large sub-image
        let opts: [CFString: Any] = [
            kCGImageSourceThumbnailMaxPixelSize: 4096,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) {
            return NSImage(cgImage: cg,
                           size: NSSize(width: cg.width, height: cg.height))
        }
        return nil
    }

    private static func detectHDR(at url: URL) -> Bool {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
        // HEIC gain map (iPhone 12+ HDR photos)
        if CGImageSourceCopyAuxiliaryDataInfoAtIndex(src, 0, kCGImageAuxiliaryDataTypeHDRGainMap) != nil {
            return true
        }
        // ISO 21496-1 gain map (newer ISO HDR), if available on this OS
        if #available(macOS 15.0, *) {
            if CGImageSourceCopyAuxiliaryDataInfoAtIndex(src, 0, kCGImageAuxiliaryDataTypeISOGainMap) != nil {
                return true
            }
        }
        // Direct PQ/HLG image (e.g. iPhone Pro RAW HDR exports)
        if let cg = CGImageSourceCreateImageAtIndex(src, 0, nil),
           let cs = cg.colorSpace,
           let name = cs.name as String?,
           name.contains("HLG") || name.contains("PQ") || name.contains("2100") {
            return true
        }
        return false
    }

    private func requestVideoAsset(for asset: PHAsset) {
        let requested = currentID
        // Show a still poster while video loads (skip HDR/RAW upgrade — would
        // compete with video decode on the main thread).
        requestStill(for: asset, hdrUpgrade: false)

        let options = PHVideoRequestOptions()
        options.deliveryMode = .automatic
        options.isNetworkAccessAllowed = true
        videoRequestID = PHImageManager.default().requestAVAsset(
            forVideo: asset,
            options: options
        ) { avasset, _, _ in
            guard let url = (avasset as? AVURLAsset)?.url else { return }
            DispatchQueue.main.async {
                guard requested == self.currentID else { return }
                self.videoURL = url
                self.image = nil
                let fps = max(asset.duration > 0 ? Double(asset.pixelWidth) : 30, 30) // fallback
                self.videoController.startGyroStab(videoPath: url.path, fps: fps)
            }
        }
    }

    private func prefetchNeighbors() {
        guard let idx = allIDs.firstIndex(of: currentID) else { return }
        let span = 2
        let lo = max(0, idx - span)
        let hi = min(allIDs.count - 1, idx + span)
        let neighborIDs = (lo...hi).filter { $0 != idx }.map { allIDs[$0] }
        let neighbors = neighborIDs.compactMap { library.findAsset(byID: $0) }
            .filter { $0.mediaType == .image }
        guard !neighbors.isEmpty else { return }
        let opts = PHImageRequestOptions()
        opts.deliveryMode = .opportunistic
        opts.resizeMode = .fast
        opts.isNetworkAccessAllowed = true
        Self.imageManager.startCachingImages(
            for: neighbors,
            targetSize: Self.targetSize,
            contentMode: .aspectFit,
            options: opts
        )
    }

    private static let imageManager = PHCachingImageManager()
    private static let targetSize: CGSize = {
        let screen = NSScreen.main
        let size = screen?.frame.size ?? CGSize(width: 1920, height: 1080)
        let scale = screen?.backingScaleFactor ?? 2
        return CGSize(width: size.width * scale, height: size.height * scale)
    }()
}
