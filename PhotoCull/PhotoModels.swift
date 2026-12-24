import Foundation
import Photos
import SwiftUI
import UIKit

enum Theme {
    static let bgGradient = LinearGradient(
        colors: [
            Color(red: 0.03, green: 0.05, blue: 0.11),
            Color(red: 0.05, green: 0.09, blue: 0.19),
            Color(red: 0.07, green: 0.13, blue: 0.25)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
    static let cyan = Color(red: 0.22, green: 0.78, blue: 0.96)
    static let indigo = Color(red: 0.39, green: 0.41, blue: 0.96)
    static let keepGreen = Color(red: 0.16, green: 0.84, blue: 0.60)
    static let deleteCoral = Color(red: 0.96, green: 0.27, blue: 0.42)
    static let amber = Color(red: 0.98, green: 0.73, blue: 0.18)

    static let primaryGradient = LinearGradient(
        colors: [indigo, cyan],
        startPoint: .leading,
        endPoint: .trailing
    )
    static let dangerGradient = LinearGradient(
        colors: [Color(red: 0.91, green: 0.18, blue: 0.36), Color(red: 0.98, green: 0.38, blue: 0.44)],
        startPoint: .leading,
        endPoint: .trailing
    )
}

enum Haptics {
    static func light() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    static func medium() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    static func warning() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }
}

enum PhotoIssueTag: String, CaseIterable, Identifiable, Hashable {
    case blurry = "模糊虚焦"
    case dark = "严重欠曝"
    case overexposed = "严重过曝"
    case eyesClosed = "人像闭眼"
    case similarBurst = "相似连拍"
    case screenshot = "手机截图"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .blurry: return "camera.metering.unknown"
        case .dark: return "moon.fill"
        case .overexposed: return "sun.max.fill"
        case .eyesClosed: return "eye.slash.fill"
        case .similarBurst: return "square.stack.3d.down.right.fill"
        case .screenshot: return "iphone"
        }
    }

    var tint: Color {
        switch self {
        case .blurry: return Theme.amber
        case .dark: return Color(red: 0.52, green: 0.55, blue: 0.98)
        case .overexposed: return .yellow
        case .eyesClosed: return Color(red: 0.96, green: 0.44, blue: 0.71)
        case .similarBurst: return Theme.cyan
        case .screenshot: return Color(red: 0.75, green: 0.52, blue: 0.99)
        }
    }
}

enum ScanScope: Int, CaseIterable, Identifiable {
    case recent200 = 200
    case recent1000 = 1000
    case recent3000 = 3000
    case allPhotos = 0

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .recent200: return "最近 200 张"
        case .recent1000: return "最近 1,000 张"
        case .recent3000: return "最近 3,000 张"
        case .allPhotos: return "全相册无上限"
        }
    }

    var shortBadge: String {
        switch self {
        case .recent200: return "极速体验 · 约3秒"
        case .recent1000: return "日常推荐 · 约12秒"
        case .recent3000: return "季度大扫除"
        case .allPhotos: return "彻底盘点整机"
        }
    }
}

enum SensitivityPreset: String, CaseIterable, Identifiable {
    case gentle = "保守防误删"
    case balanced = "智能均衡"
    case strict = "深度清理"

    var id: String { rawValue }

    var blurCutoff: Double {
        switch self {
        case .gentle: return 22.0
        case .balanced: return 30.0
        case .strict: return 38.0
        }
    }

    var subtitle: String {
        switch self {
        case .gentle: return "仅标记明显虚焦手抖的照片"
        case .balanced: return "兼顾画质与空间释放（推荐）"
        case .strict: return "严抓轻微失焦与细节发软照片"
        }
    }
}

struct PhotoQualityMetrics: Sendable {
    let sharpness: Double
    let brightness: Double
    let darkClipRatio: Double
    let brightClipRatio: Double
    let faceCount: Int
    let eyesClosedSuspected: Bool
    let faceQuality: Float?
}

struct AnalyzedPhoto: Identifiable {
    let id: String
    let asset: PHAsset
    let fileSizeBytes: Int64
    let creationDate: Date
    let isFavorite: Bool
    let pixelWidth: Int
    let pixelHeight: Int
    let metrics: PhotoQualityMetrics
    var tags: Set<PhotoIssueTag>
    var clusterId: Int?
    var isClusterBest: Bool = false
    var markedForDeletion: Bool

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy/MM/dd HH:mm"
        return f
    }()

    var formattedDate: String {
        if creationDate == .distantPast { return "未知时间" }
        return Self.dateFormatter.string(from: creationDate)
    }

    var resolutionText: String {
        "\(pixelWidth)×\(pixelHeight)"
    }

    var primaryDeleteCategory: DeleteCategory {
        if tags.contains(.screenshot) { return .screenshot }
        if tags.contains(.eyesClosed) { return .eyesClosed }
        if tags.contains(.similarBurst) { return .similarBurst }
        if tags.contains(.blurry) { return .blurry }
        if tags.contains(.dark) { return .dark }
        if tags.contains(.overexposed) { return .overexposed }
        return .manual
    }

    var overallScore: Double {
        var score = metrics.sharpness * 0.65
        let exposurePenalty = abs(metrics.brightness - 128.0) * 0.25
        score -= exposurePenalty
        if metrics.eyesClosedSuspected { score -= 35 }
        if let fq = metrics.faceQuality { score += Double(fq) * 25 }
        if tags.contains(.screenshot) { score -= 20 }
        if isFavorite { score += 18 }
        return max(0, min(100, score))
    }

    var humanDiagnosis: String {
        if isFavorite && !markedForDeletion {
            return "❤️ 系统「个人收藏」照片，已自动开启免误删保护"
        }
        if isClusterBest {
            return "👑 连拍组内综合画质最优（清晰度 \(Int(metrics.sharpness)) 分），建议保留此张"
        }
        if tags.contains(.eyesClosed) {
            return "👁️ 检测到人物双眼闭合，建议查看同组连拍是否有睁眼成片"
        }
        if tags.contains(.similarBurst) {
            return "🔁 与相邻时刻连拍高度相似，且综合清晰度低于同组最佳照片"
        }
        if tags.contains(.blurry) {
            return "🌀 焦点发虚或快门抖动拖影（清晰度 \(Int(metrics.sharpness))/100）"
        }
        if tags.contains(.dark) {
            return "🌑 大面积死黑欠曝（亮度均值 \(Int(metrics.brightness))/255）"
        }
        if tags.contains(.overexposed) {
            return "☀️ 高光严重溢出过曝（高光丢失 \(Int(metrics.brightClipRatio * 100))%）"
        }
        if tags.contains(.screenshot) {
            return "📱 手机屏幕截图（默认不自动勾选，避免误删票据与聊天记录）"
        }
        return "✨ 对焦清晰、曝光自然（清晰度 \(Int(metrics.sharpness))/100），建议保留"
    }
}

enum DeleteCategory: String, CaseIterable, Identifiable {
    case blurry = "模糊虚焦"
    case similarBurst = "相似连拍重复"
    case eyesClosed = "人像闭眼"
    case dark = "严重欠曝"
    case overexposed = "严重过曝"
    case screenshot = "手机截图"
    case manual = "手动额外勾选"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .blurry: return "camera.metering.unknown"
        case .similarBurst: return "square.stack.3d.down.right.fill"
        case .eyesClosed: return "eye.slash.fill"
        case .dark: return "moon.fill"
        case .overexposed: return "sun.max.fill"
        case .screenshot: return "iphone"
        case .manual: return "hand.tap.fill"
        }
    }

    var tint: Color {
        switch self {
        case .blurry: return Theme.amber
        case .similarBurst: return Theme.cyan
        case .eyesClosed: return Color(red: 0.96, green: 0.44, blue: 0.71)
        case .dark: return Color(red: 0.52, green: 0.55, blue: 0.98)
        case .overexposed: return .yellow
        case .screenshot: return Color(red: 0.75, green: 0.52, blue: 0.99)
        case .manual: return .gray
        }
    }
}

struct DeleteCategorySummary: Identifiable {
    let category: DeleteCategory
    let count: Int
    let bytes: Int64
    let photos: [AnalyzedPhoto]
    var id: String { category.id }
}

struct SimilarCluster: Identifiable {
    let id: Int
    let photoIds: [String]
    var bestPhotoId: String
}

enum CullFilter: String, CaseIterable, Identifiable {
    case allBad = "全部问题"
    case selectedToDelete = "已选待删"
    case similar = "相似连拍"
    case blurry = "模糊虚焦"
    case eyesClosed = "人像闭眼"
    case exposure = "曝光异常"
    case screenshot = "手机截图"
    case keep = "优质保留"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .allBad: return "sparkles"
        case .selectedToDelete: return "trash.fill"
        case .similar: return "square.on.square.dashed"
        case .blurry: return "camera.metering.unknown"
        case .eyesClosed: return "eye.slash.fill"
        case .exposure: return "sun.max.trianglebadge.exclamationmark.fill"
        case .screenshot: return "iphone"
        case .keep: return "checkmark.seal.fill"
        }
    }
}

struct SwipeHistoryEntry {
    let photoId: String
    let wasMarked: Bool
    let index: Int
}
