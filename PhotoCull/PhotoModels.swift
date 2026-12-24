import Foundation
import Photos
import SwiftUI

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
        case .blurry: return .orange
        case .dark: return .indigo
        case .overexposed: return .yellow
        case .eyesClosed: return .pink
        case .similarBurst: return .cyan
        case .screenshot: return .purple
        }
    }
}

enum ScanScope: Int, CaseIterable, Identifiable {
    case recent200 = 200
    case recent1000 = 1000
    case recent3000 = 3000
    case allPhotos = 0 // 0 = PHFetchOptions unlimited

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .recent200: return "最近 200 张"
        case .recent1000: return "最近 1,000 张"
        case .recent3000: return "最近 3,000 张"
        case .allPhotos: return "全部相册(无上限)"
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

/// 轻量照片元数据模型：不再常驻 UIImage，支持扫描上万张照片不爆内存
struct AnalyzedPhoto: Identifiable {
    let id: String // PHAsset.localIdentifier
    let asset: PHAsset
    let fileSizeBytes: Int64
    let creationDate: Date
    let metrics: PhotoQualityMetrics
    var tags: Set<PhotoIssueTag>
    var clusterId: Int?
    var isClusterBest: Bool = false
    var markedForDeletion: Bool

    /// 主分类归属（用于删除前分类统计，保证各分类张数相加严格等于待删总数）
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
        return max(0, min(100, score))
    }
}

enum DeleteCategory: String, CaseIterable, Identifiable {
    case blurry = "模糊虚焦"
    case similarBurst = "相似连拍重复"
    case dark = "严重欠曝"
    case overexposed = "严重过曝"
    case eyesClosed = "人像闭眼"
    case screenshot = "手机截图"
    case manual = "手动额外勾选"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .blurry: return "camera.metering.unknown"
        case .similarBurst: return "square.stack.3d.down.right.fill"
        case .dark: return "moon.fill"
        case .overexposed: return "sun.max.fill"
        case .eyesClosed: return "eye.slash.fill"
        case .screenshot: return "iphone"
        case .manual: return "hand.tap.fill"
        }
    }

    var tint: Color {
        switch self {
        case .blurry: return .orange
        case .similarBurst: return .cyan
        case .dark: return .indigo
        case .overexposed: return .yellow
        case .eyesClosed: return .pink
        case .screenshot: return .purple
        case .manual: return .gray
        }
    }
}

struct DeleteCategorySummary: Identifiable {
    let category: DeleteCategory
    let count: Int
    let bytes: Int64
    var id: String { category.id }
}

struct SimilarCluster: Identifiable {
    let id: Int
    let photoIds: [String]
    let bestPhotoId: String
}

enum CullFilter: String, CaseIterable, Identifiable {
    case allBad = "全部废片"
    case selectedToDelete = "已选待删"
    case blurry = "模糊虚焦"
    case exposure = "曝光异常"
    case similar = "相似连拍"
    case eyesClosed = "闭眼人像"
    case screenshot = "截图杂图"
    case keep = "优质保留"

    var id: String { rawValue }
}
