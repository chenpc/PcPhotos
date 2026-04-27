import Darwin
import Foundation
import QuartzCore

final class GyroCore: @unchecked Sendable {

    private typealias FnLoad           = @convention(c) (UnsafePointer<CChar>, UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> UnsafeMutableRawPointer?
    private typealias FnCancelLoad     = @convention(c) () -> Void
    private typealias FnLoadProgress   = @convention(c) () -> Double
    private typealias FnGetParams      = @convention(c) (UnsafeMutableRawPointer, UnsafeMutableRawPointer) -> Int32
    private typealias FnGetFrame    = @convention(c) (UnsafeMutableRawPointer, UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias FnGetFrameTs  = @convention(c) (UnsafeMutableRawPointer, Double, UnsafeMutablePointer<Float>) -> Int32
    private typealias FnGetLens     = @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<UInt8>, Int32) -> Int32
    private typealias FnFree        = @convention(c) (UnsafeMutableRawPointer) -> Void

    private(set) var frameCount:  Int    = 0
    private(set) var rowCount:    Int    = 1
    private(set) var gyroFx:      Float  = 0
    private(set) var gyroFy:      Float  = 0
    private(set) var gyroCx:      Float  = 0
    private(set) var gyroCy:      Float  = 0
    private(set) var gyroVideoW:  Float  = 0
    private(set) var gyroVideoH:  Float  = 0
    private(set) var gyroFps:     Double = 30
    private(set) var distortionK: [Float] = [Float](repeating: 0, count: 12)
    private(set) var distortionModel: Int32 = 0
    private(set) var rLimit:      Float  = 0
    private(set) var lensProfileName: String = ""

    private var _isReady  = false
    private let readyLock = NSLock()
    var isReady: Bool {
        readyLock.lock(); defer { readyLock.unlock() }; return _isReady
    }

    private let coreLock = NSLock()

    private let ioQueue   = DispatchQueue(label: "com.pcphotos.gyrocore.init",
                                          qos: .userInteractive)
    private var libHandle:   UnsafeMutableRawPointer?
    private var coreHandle:  UnsafeMutableRawPointer?
    private var fnLoad:          FnLoad?
    private var fnCancelLoad:    FnCancelLoad?
    private var fnLoadProgress:  FnLoadProgress?
    private var fnGetParams:     FnGetParams?
    private var fnGetFrame:    FnGetFrame?
    private var fnGetFrameTs:  FnGetFrameTs?
    private var fnGetLens:     FnGetLens?
    private var fnFree:        FnFree?

    private(set) var lastFetchMs: Double = 0

    private var rawBuf:  [Float] = []
    private var matsBuf: [Float] = []
    private var cachedFrameIdx: Int = -1
    private(set) var frameFx: Float = 0
    private(set) var frameFy: Float = 0
    private(set) var frameCx: Float = 0
    private(set) var frameCy: Float = 0
    private(set) var frameK: [Float] = [0, 0, 0, 0]
    private(set) var frameFov: Float = 1.0
    private(set) var fovMin: Float = 1.0
    private(set) var fovMax: Float = 1.0
    private var fovHistory: [Float] = []
    private(set) var lensCorrectionAmount: Float = 1.0

    private static let searchPaths: [String] = {
        var paths: [String] = []
        if let resPath = Bundle.main.resourcePath {
            paths.append("\(resPath)/lib/libgyrocore_c.dylib")
        }
        let execDir = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().path
        let repoRoot = URL(fileURLWithPath: execDir).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().path
        paths.append("\(repoRoot)/gyro-wrapper/target/release/libgyrocore_c.dylib")
        paths.append("\(NSHomeDirectory())/my_photo/MyPhoto/gyro-wrapper/target/release/libgyrocore_c.dylib")
        paths.append("\(NSHomeDirectory())/gyroflow/target/release/libgyrocore_c.dylib")
        return paths
    }()

    static var dylibPath: String? {
        searchPaths.first { FileManager.default.fileExists(atPath: $0) }
    }

    static var dylibFound: Bool { dylibPath != nil }

    static func readoutMs(for fps: Double) -> Double {
        if fps >= 100 { return 8.0 }
        if fps >= 50  { return 15.0 }
        return 20.0
    }

    /// Look up Gyroflow.app's camera_presets dir (lens DB) if installed.
    static var lensDbDir: String? {
        let candidates = [
            "/Applications/Gyroflow.app/Contents/Resources/camera_presets",
            "\(Bundle.main.resourcePath ?? "")/camera_presets",
        ]
        return candidates.first { FileManager.default.fileExists(atPath: $0) }
    }

    deinit {
        if coreHandle != nil || libHandle != nil {
            if let handle = coreHandle, let fn = fnFree { fn(handle) }
            coreHandle = nil
            if let lib = libHandle { dlclose(lib) }
            libHandle = nil
        }
    }

    func start(videoPath: String,
               lensPath:  String? = nil,
               config:    GyroConfig = GyroConfig(),
               onReady:   @Sendable @escaping () -> Void,
               onError:   @Sendable @escaping (String) -> Void) {
        guard let dylibPath = Self.dylibPath else {
            onError("libgyrocore_c.dylib not found")
            return
        }
        guard let lib = dlopen(dylibPath, RTLD_NOW | RTLD_LOCAL) else {
            onError("dlopen failed: \(String(cString: dlerror()))  (\(dylibPath))")
            return
        }
        libHandle = lib

        guard let s1 = dlsym(lib, "gyrocore_load"),
              let s2 = dlsym(lib, "gyrocore_get_params"),
              let s3 = dlsym(lib, "gyrocore_get_frame"),
              let s4 = dlsym(lib, "gyrocore_free") else {
            dlclose(lib); libHandle = nil
            onError("dlsym failed: gyrocore_* symbols not found")
            return
        }
        fnLoad      = unsafeBitCast(s1, to: FnLoad.self)
        fnGetParams = unsafeBitCast(s2, to: FnGetParams.self)
        fnGetFrame  = unsafeBitCast(s3, to: FnGetFrame.self)
        fnFree      = unsafeBitCast(s4, to: FnFree.self)
        if let sCancel = dlsym(lib, "gyrocore_cancel_load") {
            fnCancelLoad = unsafeBitCast(sCancel, to: FnCancelLoad.self)
        }
        if let sProg = dlsym(lib, "gyrocore_load_progress") {
            fnLoadProgress = unsafeBitCast(sProg, to: FnLoadProgress.self)
        }
        if let s5ts = dlsym(lib, "gyrocore_get_frame_at_ts") {
            fnGetFrameTs = unsafeBitCast(s5ts, to: FnGetFrameTs.self)
        }
        if let s5 = dlsym(lib, "gyrocore_get_lens_info") {
            fnGetLens = unsafeBitCast(s5, to: FnGetLens.self)
        }

        var cfg = config
        if cfg.lensDbDir == nil {
            cfg.lensDbDir = Self.lensDbDir
        }

        ioQueue.async { [weak self] in
            self?.loadCore(videoPath: videoPath, lensPath: lensPath, config: cfg,
                           onReady: onReady, onError: onError)
        }
    }

    var loadProgress: Double { fnLoadProgress?() ?? -1.0 }

    private func loadCore(videoPath: String,
                          lensPath:  String?,
                          config:    GyroConfig,
                          onReady:   @Sendable @escaping () -> Void,
                          onError:   @Sendable @escaping (String) -> Void) {
        guard let fn = fnLoad else { DispatchQueue.main.async { onError("loadCore: fnLoad missing") }; return }

        let lensDesc = lensPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "none"
        lensProfileName = lensDesc
        let configJSON: String
        do {
            let data = try JSONEncoder().encode(config)
            configJSON = String(data: data, encoding: .utf8) ?? "{}"
        } catch {
            configJSON = "{}"
        }
        Log.gyro.debug("Loading \(URL(fileURLWithPath: videoPath).lastPathComponent, privacy: .public)  lens=\(lensDesc, privacy: .public)")
        let handle: UnsafeMutableRawPointer?
        if let lp = lensPath {
            handle = videoPath.withCString { vp in lp.withCString { lpp in configJSON.withCString { cj in fn(vp, lpp, cj) } } }
        } else {
            handle = videoPath.withCString { vp in configJSON.withCString { cj in fn(vp, nil, cj) } }
        }
        guard let handle else {
            Log.gyro.warning("gyrocore_load returned nil for \(URL(fileURLWithPath: videoPath).lastPathComponent, privacy: .public) — no embedded gyro data?")
            DispatchQueue.main.async { onError("gyrocore_load failed (no gyro data?)") }
            return
        }
        coreHandle = handle

        var buf = Data(count: 96)
        let rc = buf.withUnsafeMutableBytes { ptr in
            fnGetParams?(handle, ptr.baseAddress!) ?? -1
        }
        guard rc == 0 else { DispatchQueue.main.async { onError("gyrocore_get_params failed") }; return }

        frameCount = Int(buf.withUnsafeBytes { $0.load(fromByteOffset:  0, as: UInt32.self) })
        rowCount   = Int(buf.withUnsafeBytes { $0.load(fromByteOffset:  4, as: UInt32.self) })
        gyroVideoW = Float(buf.withUnsafeBytes { $0.load(fromByteOffset:  8, as: UInt32.self) })
        gyroVideoH = Float(buf.withUnsafeBytes { $0.load(fromByteOffset: 12, as: UInt32.self) })
        gyroFps    = buf.withUnsafeBytes { $0.load(fromByteOffset: 16, as: Float64.self) }
        gyroFx     = buf.withUnsafeBytes { $0.load(fromByteOffset: 24, as: Float32.self) }
        gyroFy     = buf.withUnsafeBytes { $0.load(fromByteOffset: 28, as: Float32.self) }
        gyroCx     = buf.withUnsafeBytes { $0.load(fromByteOffset: 32, as: Float32.self) }
        gyroCy     = buf.withUnsafeBytes { $0.load(fromByteOffset: 36, as: Float32.self) }
        buf.withUnsafeBytes { ptr in
            for i in 0..<12 {
                distortionK[i] = ptr.load(fromByteOffset: 40 + i * 4, as: Float32.self)
            }
        }
        distortionModel = buf.withUnsafeBytes { $0.load(fromByteOffset: 88, as: Int32.self) }
        rLimit          = buf.withUnsafeBytes { $0.load(fromByteOffset: 92, as: Float32.self) }

        lensCorrectionAmount = Float(config.lensCorrectionAmount)

        if let fn = fnGetLens, let h = coreHandle {
            var lbuf = [UInt8](repeating: 0, count: 256)
            let len = fn(h, &lbuf, 256)
            if len > 0, let str = String(bytes: lbuf.prefix(Int(len)), encoding: .utf8) {
                lensProfileName = str
            }
        }
        Log.gyro.debug("lens_profile: \(self.lensProfileName, privacy: .public)")

        rawBuf  = [Float](repeating: 0, count: rowCount * 14 + 9)
        matsBuf = [Float](repeating: 0, count: Int(gyroVideoH) * 16)
        cachedFrameIdx = -1

        guard frameCount > 0 else {
            Log.gyro.warning("gyrocore_load succeeded but frameCount=0")
            if let handle = coreHandle, let fn = fnFree { fn(handle) }
            coreHandle = nil
            DispatchQueue.main.async { onError("No gyro data (0 frames)") }
            return
        }

        readyLock.lock(); _isReady = true; readyLock.unlock()
        Log.gyro.info("Ready: \(self.frameCount) frames x \(self.rowCount) rows  \(Int(self.gyroVideoW))x\(Int(self.gyroVideoH))@\(String(format:"%.3f",self.gyroFps))fps")
        DispatchQueue.main.async { onReady() }
    }

    func computeMatrix(frameIdx: Int) -> (UnsafeBufferPointer<Float>, Bool)? {
        guard isReady else { return nil }
        coreLock.lock(); defer { coreLock.unlock() }
        guard let handle = coreHandle, let fn = fnGetFrame else { return nil }

        if frameIdx == cachedFrameIdx {
            lastFetchMs = 0
            return matsBuf.withUnsafeBufferPointer { ($0, false) }
        }

        let expectedLen = rowCount * 14 + 9
        let t0 = CACurrentMediaTime()
        let result = rawBuf.withUnsafeMutableBufferPointer {
            fn(handle, UInt32(frameIdx), $0.baseAddress!)
        }
        lastFetchMs = (CACurrentMediaTime() - t0) * 1000
        guard result == Int32(expectedLen) else {
            Log.gyro.error("computeMatrix frameIdx=\(frameIdx): expected \(expectedLen) got \(result)")
            return nil
        }

        extractAndExpand()
        cachedFrameIdx = frameIdx
        return matsBuf.withUnsafeBufferPointer { ($0, true) }
    }

    func computeMatrixAtTime(timeSec: Double) -> (UnsafeBufferPointer<Float>, Bool)? {
        guard isReady else { return nil }
        coreLock.lock(); defer { coreLock.unlock() }
        guard let handle = coreHandle else { return nil }

        let fi = max(0, min(Int((timeSec * gyroFps).rounded()), frameCount - 1))

        if fi == cachedFrameIdx {
            lastFetchMs = 0
            return matsBuf.withUnsafeBufferPointer { ($0, false) }
        }

        let expectedLen = rowCount * 14 + 9
        let t0 = CACurrentMediaTime()
        let result: Int32
        if let fnTs = fnGetFrameTs {
            result = rawBuf.withUnsafeMutableBufferPointer {
                fnTs(handle, timeSec, $0.baseAddress!)
            }
        } else if let fn = fnGetFrame {
            result = rawBuf.withUnsafeMutableBufferPointer {
                fn(handle, UInt32(fi), $0.baseAddress!)
            }
        } else {
            return nil
        }
        lastFetchMs = (CACurrentMediaTime() - t0) * 1000
        guard result == Int32(expectedLen) else {
            Log.gyro.error("computeMatrixAtTime ts=\(String(format:"%.3f",timeSec))s: expected \(expectedLen) got \(result)")
            return nil
        }

        extractAndExpand()
        cachedFrameIdx = fi
        return matsBuf.withUnsafeBufferPointer { ($0, true) }
    }

    private func extractAndExpand() {
        let pfBase = rowCount * 14
        frameFx = rawBuf[pfBase]
        frameFy = rawBuf[pfBase + 1]
        frameCx = rawBuf[pfBase + 2]
        frameCy = rawBuf[pfBase + 3]
        frameK[0] = rawBuf[pfBase + 4]
        frameK[1] = rawBuf[pfBase + 5]
        frameK[2] = rawBuf[pfBase + 6]
        frameK[3] = rawBuf[pfBase + 7]
        frameFov = rawBuf[pfBase + 8]

        fovHistory.append(frameFov)
        if fovHistory.count > 120 { fovHistory.removeFirst() }
        fovMin = fovHistory.min() ?? frameFov
        fovMax = fovHistory.max() ?? frameFov

        let vH = Int(gyroVideoH)
        rawBuf.withUnsafeBufferPointer { raw in
        matsBuf.withUnsafeMutableBufferPointer { mats in
            let rp = raw.baseAddress!
            let mp = mats.baseAddress!
            let rc = rowCount
            for y in 0..<vH {
                let r = rc == 1 ? 0 : min(y &* rc / max(vH, 1), rc &- 1)
                let sp = rp + r &* 14
                let dp = mp + y &* 16
                dp[0]  = sp[0]; dp[1]  = sp[1]; dp[2]  = sp[2]; dp[3]  = sp[9]
                dp[4]  = sp[3]; dp[5]  = sp[4]; dp[6]  = sp[5]; dp[7]  = sp[10]
                dp[8]  = sp[6]; dp[9]  = sp[7]; dp[10] = sp[8]; dp[11] = sp[11]
                dp[12] = sp[12]; dp[13] = sp[13]; dp[14] = 0; dp[15] = 0
            }
        }}
    }

    func stop() {
        Log.debug(Log.gyro, "stop() — cancelling & cleanup")
        readyLock.lock(); _isReady = false; readyLock.unlock()
        fnCancelLoad?()
        ioQueue.async { [self] in
            coreLock.lock()
            if let handle = coreHandle, let fn = fnFree { fn(handle) }
            coreHandle = nil
            coreLock.unlock()
            if let lib = libHandle { dlclose(lib) }
            libHandle = nil
        }
    }
}

extension GyroCore: GyroCoreProvider {}
