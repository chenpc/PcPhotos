import SwiftUI

@Observable
final class VideoController: @unchecked Sendable {
    var isPlaying: Bool = false
    var currentTime: Double = 0
    var duration: Double = 0
    private(set) var hdrType: String? = nil   // "HLG" / "HDR10" / "DV", nil = SDR

    private(set) var gyroAvailable: Bool = false
    private(set) var gyroStabEnabled: Bool = false
    private(set) var gyroIsLoading: Bool = false
    private(set) var gyroLoadProgress: Double = -1.0
    private(set) var gyroShowLoadingUI: Bool = false
    private(set) var gyroLastError: String? = nil

    private var activeGyroCore: GyroCore?
    private var deferredPlay = false
    private var gyroLoadPending = false
    private var didRewindOnEOF = false
    private weak var nsView: AVFMetalView?

    private let pollQueue = DispatchQueue(label: "com.pcphotos.video.poll", qos: .utility)
    private var isPolling = false

    func reset() {
        stopGyroStab()
        gyroAvailable = false
        gyroLastError = nil
        gyroIsLoading = false
        gyroShowLoadingUI = false
        currentTime = 0
        duration = 0
        isPlaying = false
        hdrType = nil
        didRewindOnEOF = false
    }

    // MARK: - Gyro

    func startGyroStab(videoPath: String, fps: Double,
                       config: GyroConfig = GyroConfig(),
                       lensPath: String? = nil) {
        Log.debug(Log.gyro, "startGyroStab path=\(URL(fileURLWithPath: videoPath).lastPathComponent) fps=\(String(format:"%.2f",fps))")
        stopGyroStab()
        if let v = nsView {
            if isPlaying {
                v.setPause(true)
                deferredPlay = true
            }
            v.waitingForGyro = true
        }
        gyroLoadPending = true
        gyroLastError = nil
        gyroIsLoading = true
        gyroShowLoadingUI = false
        var cfg = config
        if cfg.readoutMs <= 0 { cfg.readoutMs = GyroCore.readoutMs(for: fps) }
        let core = GyroCore()
        activeGyroCore = core

        Task { @MainActor [weak self] in
            while let self, self.gyroIsLoading, self.activeGyroCore === core {
                let p = core.loadProgress
                self.gyroLoadProgress = p
                if p > 0 { self.gyroShowLoadingUI = true }
                try? await Task.sleep(for: .milliseconds(150))
            }
            self?.gyroLoadProgress = -1.0
        }

        core.start(
            videoPath: videoPath,
            lensPath: lensPath,
            config: cfg,
            onReady: { [weak self] in
                guard let self, self.activeGyroCore === core else { return }
                self.gyroLoadPending = false
                self.gyroIsLoading = false
                self.gyroShowLoadingUI = false
                self.gyroLoadProgress = -1.0
                self.gyroStabEnabled = true
                self.gyroAvailable = true
                self.nsView?.loadGyroCore(core)
                if self.deferredPlay {
                    self.deferredPlay = false
                    self.nsView?.setPause(false)
                }
            },
            onError: { [weak self] msg in
                guard let self, self.activeGyroCore === core else { return }
                self.gyroLoadPending = false
                self.gyroIsLoading = false
                self.gyroShowLoadingUI = false
                self.gyroLoadProgress = -1.0
                self.gyroLastError = msg
                self.gyroAvailable = false
                self.activeGyroCore = nil
                self.nsView?.waitingForGyro = false
                if self.deferredPlay {
                    self.deferredPlay = false
                    self.nsView?.setPause(false)
                }
            }
        )
    }

    func stopGyroStab() {
        deferredPlay = false
        gyroLoadPending = false
        gyroStabEnabled = false
        nsView?.loadGyroCore(nil)
        activeGyroCore?.stop()
        activeGyroCore = nil
    }

    /// Toggle whether the loaded gyro core is applied. Keeps the core
    /// in memory so the user can flip it back on without re-loading.
    func setGyroEnabled(_ enabled: Bool) {
        guard let core = activeGyroCore else { return }
        gyroStabEnabled = enabled
        nsView?.loadGyroCore(enabled ? core : nil)
    }

    // MARK: - Polling

    func startPolling(view: AVFMetalView) {
        guard nsView !== view else { return }
        nsView = view
        if gyroLoadPending {
            view.waitingForGyro = true
        }
        if gyroStabEnabled, let core = activeGyroCore {
            view.loadGyroCore(core)
        }
        view.setPause(!isPlaying)
        view.setVolume(volume)
        view.setMute(isMuted)
        view.startDisplayLink()
        isPolling = true
        schedulePoll()
    }

    private func schedulePoll() {
        pollQueue.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.doPoll()
        }
    }

    private func doPoll() {
        guard isPolling, let v = nsView else {
            isPolling = false
            return
        }
        let d       = v.videoDuration
        let eof     = v.isEOFReached
        let ct      = eof ? 0.0 : v.currentTime
        let playing = eof ? false : !v.isPaused
        let info    = v.videoInfo
        let hdr: String? = info.isDolbyVision ? "DV"
                         : info.isHLG ? "HLG"
                         : info.isHDR ? "HDR10"
                         : nil

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if d > 0 { self.duration = d }
            if eof {
                self.currentTime = 0
                self.isPlaying = false
                if !self.didRewindOnEOF {
                    self.didRewindOnEOF = true
                    v.seek(to: 0)
                    v.setPause(true)
                }
            } else {
                self.didRewindOnEOF = false
                self.currentTime = ct
                self.isPlaying = playing
            }
            self.hdrType = hdr
        }

        schedulePoll()
    }

    func stopPolling() {
        isPolling = false
        nsView?.stopDisplayLink()
        stopGyroStab()
        nsView = nil
    }

    func togglePlayPause() {
        didRewindOnEOF = false
        isPlaying.toggle()
        if isPlaying && activeGyroCore != nil && !gyroStabEnabled {
            deferredPlay = true
            return
        }
        deferredPlay = false
        nsView?.setPause(!isPlaying)
    }

    func seek(to seconds: Double) {
        didRewindOnEOF = false
        currentTime = seconds
        nsView?.seek(to: seconds)
    }

    var volume: Float = 1.0 {
        didSet { nsView?.setVolume(volume) }
    }
    var isMuted: Bool = false {
        didSet { nsView?.setMute(isMuted) }
    }
    func toggleMute() { isMuted.toggle() }
}
