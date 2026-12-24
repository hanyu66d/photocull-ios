import Foundation
import Photos
import SwiftUI
import Vision

@MainActor
final class PhotoCullViewModel: ObservableObject {
    @Published var authStatus: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published var photos: [AnalyzedPhoto] = []
    @Published var clusters: [SimilarCluster] = []
    @Published var isScanning = false
    @Published var scanProgress: Double = 0
    @Published var scanStatusText = "点击开始扫描相册，自动识别模糊、过曝、闭眼与相似连拍废片"
    @Published var selectedFilter: CullFilter = .allBad
    @Published var blurThreshold: Double = 30.0
    @Published var lastDeletedSummary: String?

    private let analyzer = PhotoAnalyzer()

    var filteredPhotos: [AnalyzedPhoto] {
        switch selectedFilter {
        case .allBad:
            return photos.filter { !$0.tags.isEmpty }
        case .blurry:
            return photos.filter { $0.tags.contains(.blurry) }
        case .exposure:
            return photos.filter { $0.tags.contains(.dark) || $0.tags.contains(.overexposed) }
        case .similar:
            return photos.filter { $0.tags.contains(.similarBurst) || $0.isClusterBest }
        case .eyesClosed:
            return photos.filter { $0.tags.contains(.eyesClosed) }
        case .screenshot:
            return photos.filter { $0.tags.contains(.screenshot) }
        case .keep:
            return photos.filter { $0.tags.isEmpty }
        }
    }

    var markedPhotos: [AnalyzedPhoto] {
        photos.filter(\.markedForDeletion)
    }

    var estimatedSavedBytes: Int64 {
        markedPhotos.reduce(0) { $0 + $1.fileSizeBytes }
    }

    func requestAccessAndScan(limit: Int = 200) async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        authStatus = status
        guard status == .authorized || status == .limited else {
            scanStatusText = "未获得相册权限，请在「设置 → 隐私与安全性 → 照片」中开启访问。"
            return
        }
        await scanRecentPhotos(limit: limit)
    }

    func scanRecentPhotos(limit: Int = 200) async {
        guard !isScanning else { return }
        isScanning = true
        scanProgress = 0
        lastDeletedSummary = nil
        photos = []
        clusters = []

        let fetchOpts = PHFetchOptions()
        fetchOpts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        fetchOpts.fetchLimit = limit
        let fetched = PHAsset.fetchAssets(with: .image, options: fetchOpts)
        let total = fetched.count

        guard total > 0 else {
            isScanning = false
            scanStatusText = "相册中暂无可扫描的照片。"
            return
        }

        var analyzed: [AnalyzedPhoto] = []
        var fpItems: [(id: String, date: Date, fp: VNFeaturePrintObservation?)] = []

        for idx in 0..<total {
            let asset = fetched.object(at: idx)
            scanStatusText = "正在端侧分析第 \(idx + 1) / \(total) 张照片..."
            scanProgress = Double(idx + 1) / Double(total)

            guard let thumb = await analyzer.fetchThumbnail(for: asset) else { continue }
            let isShot = asset.mediaSubtypes.contains(.photoScreenshot)
            let result = await analyzer.analyze(image: thumb, isScreenshot: isShot)

            var tags = Set<PhotoIssueTag>()
            if isShot { tags.insert(.screenshot) }
            if result.metrics.sharpness < blurThreshold && !isShot { tags.insert(.blurry) }
            // 保护高锐度夜景照不被误判为欠曝废片
            let isTrueDarkFail =
                (result.metrics.brightness < 48 && (result.metrics.darkClipRatio > 0.55 || result.metrics.sharpness < 45))
                || result.metrics.darkClipRatio > 0.72
            if isTrueDarkFail { tags.insert(.dark) }
            if result.metrics.brightness > 218 || result.metrics.brightClipRatio > 0.40 { tags.insert(.overexposed) }
            if result.metrics.eyesClosedSuspected { tags.insert(.eyesClosed) }

            let item = AnalyzedPhoto(
                id: asset.localIdentifier,
                asset: asset,
                thumbnail: thumb,
                fileSizeBytes: PhotoAnalyzer.estimateAssetFileSize(asset),
                creationDate: asset.creationDate ?? .distantPast,
                metrics: result.metrics,
                tags: tags,
                clusterId: nil,
                isClusterBest: false,
                markedForDeletion: !tags.isEmpty
            )
            analyzed.append(item)
            fpItems.append((asset.localIdentifier, item.creationDate, result.featurePrint))
        }

        // Run Vision FeaturePrint similar-burst clustering
        scanStatusText = "正在聚类相似连拍并挑选每组最佳成片..."
        let rawClusters = await analyzer.clusterSimilarPhotos(items: fpItems)
        var builtClusters: [SimilarCluster] = []

        for (cIdx, idGroup) in rawClusters.enumerated() {
            let indices = idGroup.compactMap { id in analyzed.firstIndex(where: { $0.id == id }) }
            guard let bestIdx = indices.max(by: { analyzed[$0].overallScore < analyzed[$1].overallScore }) else { continue }
            for i in indices {
                analyzed[i].clusterId = cIdx
                if i == bestIdx {
                    analyzed[i].isClusterBest = true
                    analyzed[i].markedForDeletion = !analyzed[i].tags.isEmpty
                } else {
                    analyzed[i].tags.insert(.similarBurst)
                    analyzed[i].markedForDeletion = true
                }
            }
            builtClusters.append(SimilarCluster(id: cIdx, photoIds: idGroup, bestPhotoId: analyzed[bestIdx].id))
        }

        photos = analyzed
        clusters = builtClusters
        isScanning = false
        let badCount = analyzed.filter { !$0.tags.isEmpty }.count
        scanStatusText = "扫描完成：共 \(analyzed.count) 张，智能识别出 \(badCount) 张疑似废片（含 \(builtClusters.count) 组连拍）"
    }

    func toggleMark(photoId: String) {
        guard let idx = photos.firstIndex(where: { $0.id == photoId }) else { return }
        photos[idx].markedForDeletion.toggle()
    }

    func setDecision(photoId: String, delete: Bool) {
        guard let idx = photos.firstIndex(where: { $0.id == photoId }) else { return }
        photos[idx].markedForDeletion = delete
    }

    /// 调用 iOS PhotoKit 原生接口安全移入「最近删除」（30 天内可随时恢复）
    func deleteMarkedPhotos() async {
        let targets = markedPhotos
        guard !targets.isEmpty else { return }
        let assets = targets.map(\.asset) as NSArray
        let freedMB = Double(estimatedSavedBytes) / (1024 * 1024)

        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(assets)
            }
            let deletedIds = Set(targets.map(\.id))
            photos.removeAll { deletedIds.contains($0.id) }
            lastDeletedSummary = String(format: "✅ 已安全移入「最近删除」%d 张照片，释放约 %.1f MB 空间", targets.count, freedMB)
        } catch {
            lastDeletedSummary = "用户取消了系统删除确认或操作失败：\(error.localizedDescription)"
        }
    }

    static func formatBytes(_ bytes: Int64) -> String {
        let mb = Double(bytes) / (1024 * 1024)
        return mb >= 1024 ? String(format: "%.2f GB", mb / 1024) : String(format: "%.1f MB", mb)
    }
}
