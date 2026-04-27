import SwiftUI
import Photos
import ImageIO
import CoreLocation

struct PhotoInspectorView: View {
    let asset: PHAsset?
    let exif: [String: Any]?
    let fileSize: Int64?
    let isHDR: Bool

    var body: some View {
        Form {
            fileSection
            cameraSection
            exposureSection
            lensSpecSection
            locationSection
        }
        .formStyle(.grouped)
        .frame(minWidth: 260)
    }

    // MARK: - Sections

    @ViewBuilder
    private var fileSection: some View {
        Section("檔案") {
            if let asset {
                LabeledContent("尺寸", value: "\(asset.pixelWidth) × \(asset.pixelHeight)")
                if let date = asset.creationDate {
                    LabeledContent("拍攝", value: date.formatted(date: .abbreviated, time: .standard))
                }
                if let mod = asset.modificationDate, mod != asset.creationDate {
                    LabeledContent("修改", value: mod.formatted(date: .abbreviated, time: .shortened))
                }
                if asset.mediaType == .video {
                    LabeledContent("時長", value: formatDuration(asset.duration))
                }
                LabeledContent("類型", value: typeString(for: asset))
                if asset.isFavorite {
                    LabeledContent("收藏") { Image(systemName: "star.fill").foregroundStyle(.yellow) }
                }
            }
            if let fileSize {
                LabeledContent("大小", value: ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file))
            }
            if let depth = exifValue("Depth") as? Int {
                LabeledContent("色深", value: "\(depth)-bit")
            }
            if let profile = exifValue("ProfileName") as? String {
                LabeledContent("色彩描述檔", value: profile)
            }
            if isHDR {
                LabeledContent("動態範圍") {
                    Text("HDR")
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 3))
                }
            }
        }
    }

    @ViewBuilder
    private var cameraSection: some View {
        let make = tiff("Make") as? String
        let model = tiff("Model") as? String
        let lens = exifSub("LensModel") as? String
        let sw = tiff("Software") as? String
        let hasContent = make != nil || model != nil || lens != nil || sw != nil
        if hasContent {
            Section("相機") {
                if let make { LabeledContent("廠牌", value: make) }
                if let model { LabeledContent("型號", value: model) }
                if let lens { LabeledContent("鏡頭", value: lens) }
                if let sw { LabeledContent("軟體", value: sw) }
            }
        }
    }

    @ViewBuilder
    private var exposureSection: some View {
        let aperture = exifSub("FNumber") as? Double
        let shutter = exifSub("ExposureTime") as? Double
        let iso = (exifSub("ISOSpeedRatings") as? [Int])?.first
        let focal = exifSub("FocalLength") as? Double
        let focal35 = exifSub("FocalLenIn35mmFilm") as? Int
        let bias = exifSub("ExposureBiasValue") as? Double
        let prog = exifSub("ExposureProgram") as? Int
        let meter = exifSub("MeteringMode") as? Int
        let flash = exifSub("Flash") as? Int
        let hasContent = aperture != nil || shutter != nil || iso != nil
            || focal != nil || bias != nil || prog != nil
        if hasContent {
            Section("曝光") {
                if let aperture { LabeledContent("光圈", value: String(format: "f/%.1f", aperture)) }
                if let shutter { LabeledContent("快門", value: formatShutter(shutter)) }
                if let iso { LabeledContent("ISO", value: "\(iso)") }
                if let focal {
                    if let focal35 {
                        LabeledContent("焦距", value: String(format: "%.0fmm（35mm 等效 %dmm）", focal, focal35))
                    } else {
                        LabeledContent("焦距", value: String(format: "%.0fmm", focal))
                    }
                }
                if let bias { LabeledContent("曝光補償", value: String(format: "%+.1f EV", bias)) }
                if let prog { LabeledContent("曝光模式", value: programName(prog)) }
                if let meter { LabeledContent("測光", value: meteringName(meter)) }
                if let flash { LabeledContent("閃光", value: flashName(flash)) }
            }
        }
    }

    @ViewBuilder
    private var lensSpecSection: some View {
        if let spec = exifSub("LensSpecification") as? [Double], spec.count >= 4 {
            Section("鏡頭規格") {
                LabeledContent("焦段", value: String(format: "%.0f–%.0fmm", spec[0], spec[1]))
                if spec[2] > 0 && spec[3] > 0 {
                    if spec[2] == spec[3] {
                        LabeledContent("最大光圈", value: String(format: "f/%.1f", spec[2]))
                    } else {
                        LabeledContent("最大光圈", value: String(format: "f/%.1f–%.1f", spec[2], spec[3]))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var locationSection: some View {
        if let location = asset?.location {
            Section("位置") {
                let c = location.coordinate
                LabeledContent("座標", value: String(format: "%.4f, %.4f", c.latitude, c.longitude))
                if location.altitude != 0 {
                    LabeledContent("海拔", value: String(format: "%.0f m", location.altitude))
                }
            }
        } else if let gps = exif?["{GPS}"] as? [String: Any],
                  let lat = gps["Latitude"] as? Double, let lon = gps["Longitude"] as? Double {
            Section("位置") {
                LabeledContent("座標", value: String(format: "%.4f, %.4f", lat, lon))
            }
        }
    }

    // MARK: - EXIF lookup helpers

    private func exifValue(_ key: String) -> Any? { exif?[key] }
    private func tiff(_ key: String) -> Any? { (exif?["{TIFF}"] as? [String: Any])?[key] }
    private func exifSub(_ key: String) -> Any? { (exif?["{Exif}"] as? [String: Any])?[key] }

    // MARK: - Formatters

    private func typeString(for asset: PHAsset) -> String {
        var parts: [String] = []
        switch asset.mediaType {
        case .image: parts.append("照片")
        case .video: parts.append("影片")
        case .audio: parts.append("音訊")
        default: parts.append("未知")
        }
        if asset.mediaSubtypes.contains(.photoLive) { parts.append("Live") }
        if asset.mediaSubtypes.contains(.photoPanorama) { parts.append("全景") }
        if asset.mediaSubtypes.contains(.photoScreenshot) { parts.append("截圖") }
        if asset.mediaSubtypes.contains(.videoTimelapse) { parts.append("Timelapse") }
        if asset.mediaSubtypes.contains(.videoHighFrameRate) { parts.append("高幀率") }
        return parts.joined(separator: " ‧ ")
    }

    private func formatDuration(_ d: TimeInterval) -> String {
        let total = Int(d.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s)
                     : String(format: "%d:%02d", m, s)
    }

    private func formatShutter(_ t: Double) -> String {
        if t >= 1 { return String(format: "%.1fs", t) }
        let denom = Int((1.0 / t).rounded())
        return "1/\(denom)s"
    }

    private func programName(_ v: Int) -> String {
        switch v {
        case 1: return "手動"
        case 2: return "Program AE"
        case 3: return "光圈優先"
        case 4: return "快門優先"
        case 5: return "Creative"
        case 6: return "Action"
        case 7: return "人像"
        case 8: return "風景"
        default: return "—"
        }
    }

    private func meteringName(_ v: Int) -> String {
        switch v {
        case 1: return "平均"
        case 2: return "中央加權"
        case 3: return "點測光"
        case 4: return "多點測光"
        case 5: return "矩陣測光"
        case 6: return "局部"
        default: return "—"
        }
    }

    private func flashName(_ v: Int) -> String {
        let fired = (v & 0x01) != 0
        return fired ? "已擊發" : "未擊發"
    }
}
