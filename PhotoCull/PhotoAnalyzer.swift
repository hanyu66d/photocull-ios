import Accelerate
import CoreImage
import Foundation
import Photos
import UIKit
import Vision

/// 100% 端侧离线相册废片识别引擎（Apple Vision + Accelerate vDSP + PhotoKit）
actor PhotoAnalyzer {
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let imageManager = PHCachingImageManager()

    struct AnalysisOutput {
        let metrics: PhotoQualityMetrics
        let featurePrint: VNFeaturePrintObservation?
    }

    func analyze(image: UIImage, isScreenshot: Bool) -> AnalysisOutput {
        guard let cgImage = image.cgImage else {
            return AnalysisOutput(
                metrics: PhotoQualityMetrics(
                    sharpness: 50,
                    brightness: 128,
                    darkClipRatio: 0,
                    brightClipRatio: 0,
                    faceCount: 0,
                    eyesClosedSuspected: false,
                    faceQuality: nil
                ),
                featurePrint: nil
            )
        }

        let (sharpness, brightness, darkRatio, brightRatio) = computePixelMetrics(cgImage: cgImage)
        let visionRes = runVisionRequests(cgImage: cgImage, skipFace: isScreenshot)

        let metrics = PhotoQualityMetrics(
            sharpness: sharpness,
            brightness: brightness,
            darkClipRatio: darkRatio,
            brightClipRatio: brightRatio,
            faceCount: visionRes.faceCount,
            eyesClosedSuspected: visionRes.eyesClosed,
            faceQuality: visionRes.faceQuality
        )
        return AnalysisOutput(metrics: metrics, featurePrint: visionRes.featurePrint)
    }

    /// 计算拉普拉斯方差（清晰度）与亮度直方图（过暗/过曝占比）
    private func computePixelMetrics(cgImage: CGImage) -> (Double, Double, Double, Double) {
        let width = 160
        let height = 160
        var gray = [UInt8](repeating: 0, count: width * height)

        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &gray,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return (50, 128, 0, 0)
        }

        ctx.interpolationQuality = .medium
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        let count = width * height
        var sumLuma: Double = 0
        var darkCount = 0
        var brightCount = 0
        for px in gray {
            sumLuma += Double(px)
            if px < 28 { darkCount += 1 }
            if px > 236 { brightCount += 1 }
        }
        let meanLuma = sumLuma / Double(count)
        let darkRatio = Double(darkCount) / Double(count)
        let brightRatio = Double(brightCount) / Double(count)

        // 3x3 Laplacian variance for blur detection
        var lapSum: Double = 0
        var lapSqSum: Double = 0
        let innerCount = (width - 2) * (height - 2)
        for y in 1..<(height - 1) {
            let row = y * width
            for x in 1..<(width - 1) {
                let c = Int(gray[row + x])
                let lap = -4 * c
                    + Int(gray[row + x - 1])
                    + Int(gray[row + x + 1])
                    + Int(gray[row - width + x])
                    + Int(gray[row + width + x])
                let v = Double(lap)
                lapSum += v
                lapSqSum += v * v
            }
        }
        let meanLap = lapSum / Double(innerCount)
        let variance = max(0, (lapSqSum / Double(innerCount)) - meanLap * meanLap)
        // Map typical phone thumbnail Laplacian variance (~20..1200) to 0..100 score
        let sharpness = min(100.0, (sqrt(variance) / 28.0) * 100.0)
        return (sharpness, meanLuma, darkRatio, brightRatio)
    }

    private struct VisionSummary {
        let featurePrint: VNFeaturePrintObservation?
        let faceCount: Int
        let eyesClosed: Bool
        let faceQuality: Float?
    }

    /// Apple Vision：视觉特征指纹（相似连拍聚类）+ 人脸质量与闭眼检测
    private func runVisionRequests(cgImage: CGImage, skipFace: Bool) -> VisionSummary {
        let fpReq = VNGenerateImageFeaturePrintRequest()
        let faceQualityReq = VNDetectFaceCaptureQualityRequest()
        let faceLandmarksReq = VNDetectFaceLandmarksRequest()

        let requests: [VNRequest] = skipFace ? [fpReq] : [fpReq, faceQualityReq, faceLandmarksReq]
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try? handler.perform(requests)

        let fp = fpReq.results?.first as? VNFeaturePrintObservation
        let qualityFaces = faceQualityReq.results ?? []
        let landmarkFaces = faceLandmarksReq.results ?? []

        var avgQuality: Float? = nil
        if !qualityFaces.isEmpty {
            let vals = qualityFaces.compactMap { $0.faceCaptureQuality }
            if !vals.isEmpty {
                avgQuality = vals.reduce(0, +) / Float(vals.count)
            }
        }

        // Eye Aspect Ratio (EAR) check for accidental blinking
        var eyesClosed = false
        for face in landmarkFaces {
            guard let landmarks = face.landmarks,
                  let leftEye = landmarks.leftEye,
                  let rightEye = landmarks.rightEye else { continue }
            let leftEAR = eyeOpenRatio(points: leftEye.normalizedPoints)
            let rightEAR = eyeOpenRatio(points: rightEye.normalizedPoints)
            if leftEAR < 0.16 && rightEAR < 0.16 {
                eyesClosed = true
                break
            }
        }

        return VisionSummary(
            featurePrint: fp,
            faceCount: max(qualityFaces.count, landmarkFaces.count),
            eyesClosed: eyesClosed,
            faceQuality: avgQuality
        )
    }

    private func eyeOpenRatio(points: [CGPoint]) -> CGFloat {
        guard points.count >= 4 else { return 0.3 }
        let xs = points.map(\.x)
        let ys = points.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(),
              let minY = ys.min(), let maxY = ys.max(),
              maxX > minX else { return 0.3 }
        return (maxY - minY) / (maxX - minX)
    }

    /// 利用 Vision 特征向量距离对时间临近（±120秒内）的连拍照片自动聚类
    func clusterSimilarPhotos(
        items: [(id: String, date: Date, fp: VNFeaturePrintObservation?)],
        distanceThreshold: Float = 0.42,
        timeWindowSeconds: TimeInterval = 120
    ) -> [[String]] {
        var visited = Set<Int>()
        var clusters: [[String]] = []

        for i in 0..<items.count {
            if visited.contains(i) { continue }
            guard let fpI = items[i].fp else { continue }
            var group = [i]
            visited.insert(i)

            for j in (i + 1)..<items.count {
                if visited.contains(j) { continue }
                if abs(items[j].date.timeIntervalSince(items[i].date)) > timeWindowSeconds {
                    break // Photos are sorted by creationDate descending
                }
                guard let fpJ = items[j].fp else { continue }
                var dist: Float = 99
                try? fpI.computeDistance(&dist, to: fpJ)
                if dist <= distanceThreshold {
                    group.append(j)
                    visited.insert(j)
                }
            }

            if group.count >= 2 {
                clusters.append(group.map { items[$0].id })
            }
        }
        return clusters
    }

    func fetchThumbnail(for asset: PHAsset, targetSize: CGSize = CGSize(width: 360, height: 360)) async -> UIImage? {
        await withCheckedContinuation { cont in
            let opts = PHImageRequestOptions()
            opts.deliveryMode = .highQualityFormat
            opts.resizeMode = .fast
            opts.isNetworkAccessAllowed = true
            var resumed = false
            imageManager.requestImage(for: asset, targetSize: targetSize, contentMode: .aspectFill, options: opts) { img, _ in
                guard !resumed else { return }
                resumed = true
                cont.resume(returning: img)
            }
        }
    }

    nonisolated static func estimateAssetFileSize(_ asset: PHAsset) -> Int64 {
        let resources = PHAssetResource.assetResources(for: asset)
        if let first = resources.first,
           let size = first.value(forKey: "fileSize") as? Int64, size > 0 {
            return size
        }
        return Int64(asset.pixelWidth * asset.pixelHeight) / 4
    }
}
