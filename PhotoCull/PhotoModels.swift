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

struct PhotoQualityMetrics: Sendable {
    let sharpness: Double       // 0...100 (Laplacian variance normalized)
    let brightness: Double      // 0...255 mean luma
    let darkClipRatio: Double   // 0...1 fraction of near-black pixels
    let brightClipRatio: Double // 0...1 fraction of blown-out white pixels
    let faceCount: Int
    let eyesClosedSuspected: Bool
    let faceQuality: Float?     // 0...1 from VNDetectFaceCaptureQualityRequest
}

struct AnalyzedPhoto: Identifiable {
    let id: String // PHAsset.localIdentifier
    let asset: PHAsset
    let thumbnail: UIImage
    let fileSizeBytes: Int64
    let creationDate: Date
    let metrics: PhotoQualityMetrics
    var tags: Set<PhotoIssueTag>
    var clusterId: Int?
    var isClusterBest: Bool = false
    var markedForDeletion: Bool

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

struct SimilarCluster: Identifiable {
    let id: Int
    let photoIds: [String]
    let bestPhotoId: String
}

enum CullFilter: String, CaseIterable, Identifiable {
    case allBad = "全部废片"
    case blurry = "模糊虚焦"
    case exposure = "曝光异常"
    case similar = "相似连拍"
    case eyesClosed = "闭眼人像"
    case screenshot = "截图杂图"
    case keep = "优质保留"

    var id: String { rawValue }
}
