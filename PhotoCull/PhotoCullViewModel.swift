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
    @Published var scanStatusText = "选择扫描范围后点击开始，端侧离线识别模糊、过曝、闭眼与连拍废片"
    @Published var selectedScope: ScanScope = .recent1000
    @Published var selectedFilter: CullFilter = .allBad
    @Published var blurThreshold: Double = 30.0
    @Published var lastDeletedSummary: String?

    private let analyzer = PhotoAnalyzer()
    private var cancelRequested = false

    var filteredPhotos: [AnalyzedPhoto] {
        photos(for: selectedFilter)
    }

    func photos(for filter: CullFilter) -> [AnalyzedPhoto] {
        switch filter {
        case .allBad:
            return photos.filter { !$0.tags.isEmpty }
        case .selectedToDelete:
            return photos.filter(\.markedForDeletion)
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

    var selectedCountInCurrentFilter: Int {
        filteredPhotos.filter(\.markedForDeletion).count
    }

    func selectAllInCurrentFilter() {
        let targetIds = Set(filteredPhotos.map(\.id))
        for idx in photos.indices where targetIds.contains(photos[idx].id) {
            photos[idx].markedForDeletion = true
        }
    }

    func deselectAllInCurrentFilter() {
        let targetIds = Set(filteredPhotos.map(\.id))
        for idx in photos.indices where targetIds.contains(photos[idx].id) {
            photos[idx].markedForDeletion = false
        }
    }

    var markedPhotos: [AnalyzedPhoto] {
        photos.filter(\.markedForDeletion)
    }

    var estimatedSavedBytes: Int64 {
        markedPhotos.reduce(0) { $0 + $1.fileSizeBytes }
    }

    /// 删除前按分类汇总待删照片张数与预计释放空间
    var deleteCategoryBreakdown: [DeleteCategorySummary] {
        var counts: [DeleteCategory: Int] = [:]
        var sizes: [DeleteCategory: Int64] = [:]
        for item in markedPhotos {
            let cat = item.primaryDeleteCategory
            counts[cat, default: 0] += 1
            sizes[cat, default: 0] += item.fileSizeBytes
        }
        return DeleteCategory.allCases.compactMap { cat in
            guard let c = counts[cat], c > 0 else { return nil }
            return DeleteCategorySummary(category: cat, count: c, bytes: sizes[cat] ?? 0)
        }
    }

    func stopScanning() {
        cancelRequested = true
    }

    func requestAccessAndScan() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        authStatus = status
        guard status == .authorized || status == .limited else {
            scanStatusText = "未获得相册权限，请在「设置 → 隐私与安全性 → 照片」中开启访问。"
            return
        }
        await scanPhotos(limit: selectedScope.rawValue)
    }

    func scanPhotos(limit: Int) async {
        guard !isScanning else { return }
        isScanning = true
        cancelRequested = false
        scanProgress = 0
        lastDeletedSummary = nil
        photos = []
        clusters = []

        let fetchOpts = PHFetchOptions()
        fetchOpts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        fetchOpts.fetchLimit = limit // 0 表示扫描全部相册，无张数上限
        let fetched = PHAsset.fetchAssets(with: .image, options: fetchOpts)
        let total = fetched.count

        guard total > 0 else {
            isScanning = false
            scanStatusText = "相册中暂无可扫描的照片。"
            return
        }

        var analyzed: [AnalyzedPhoto] = []
        analyzed.reserveCapacity(total)
        var fpItems: [(id: String, date: Date, fp: VNFeaturePrintObservation?)] = []
        fpItems.reserveCapacity(total)

        for idx in 0..<total {
            if cancelRequested { break }
            let asset = fetched.object(at: idx)
            scanProgress = Double(idx + 1) / Double(total)
            if idx % 10 == 0 || idx == total - 1 {
                let badNow = analyzed.filter { !$0.tags.isEmpty }.count
                scanStatusText = "正在分析第 \(idx + 1) / \(total) 张（已检出 \(badNow) 张废片）..."
            }

            guard let img = await analyzer.fetchAnalysisImage(for: asset) else { continue }
            let isShot = asset.mediaSubtypes.contains(.photoScreenshot)
            let result = await analyzer.analyze(image: img, isScreenshot: isShot)

            var tags = Set<PhotoIssueTag>()
            if isShot { tags.insert(.screenshot) }
            if result.metrics.sharpness < blurThreshold && !isShot { tags.insert(.blurry) }
            let isTrueDarkFail =
                (result.metrics.brightness < 48 && (result.metrics.darkClipRatio > 0.55 || result.metrics.sharpness < 45))
                || result.metrics.darkClipRatio > 0.72
            if isTrueDarkFail { tags.insert(.dark) }
            if result.metrics.brightness > 218 || result.metrics.brightClipRatio > 0.40 { tags.insert(.overexposed) }
            if result.metrics.eyesClosedSuspected { tags.insert(.eyesClosed) }

            let item = AnalyzedPhoto(
                id: asset.localIdentifier,
                asset: asset,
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

            // 边扫边刷新，每 40 张同步一次界面
            if analyzed.count % 40 == 0 {
                photos = analyzed
                await Task.yield()
            }
        }

        scanStatusText = "正在对 \(analyzed.count) 张照片进行相似连拍聚类择优..."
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
        let stopPrefix = cancelRequested ? "已提前停止：" : "扫描完成："
        scanStatusText = "\(stopPrefix)共分析 \(analyzed.count) 张，识别出 \(badCount) 张废片（含 \(builtClusters.count) 组连拍）"
    }

    func toggleMark(photoId: String) {
        guard let idx = photos.firstIndex(where: { $0.id == photoId }) else { return }
        photos[idx].markedForDeletion.toggle()
    }

    func setDecision(photoId: String, delete: Bool) {
        guard let idx = photos.firstIndex(where: { $0.id == photoId }) else { return }
        photos[idx].markedForDeletion = delete
    }

    /// 在删除确认弹窗中一键取消勾选某个分类（例如想暂时保留所有截图）
    func unmarkCategory(_ category: DeleteCategory) {
        for idx in photos.indices {
            if photos[idx].markedForDeletion && photos[idx].primaryDeleteCategory == category {
                photos[idx].markedForDeletion = false
            }
        }
    }

    /// 调用 iOS PhotoKit 原生接口安全移入「最近删除」（30 天内可随时恢复）
    func deleteMarkedPhotos() async {
        let targets = markedPhotos
        guard !targets.isEmpty else { return }
        let breakdownText = deleteCategoryBreakdown
            .map { "\($0.category.rawValue)\($0.count)张" }
            .joined(separator: "、")
        let assets = targets.map(\.asset) as NSArray
        let freedMB = Double(estimatedSavedBytes) / (1024 * 1024)

        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(assets)
            }
            let deletedIds = Set(targets.map(\.id))
            photos.removeAll { deletedIds.contains($0.id) }
            lastDeletedSummary = String(
                format: "✅ 已移入「最近删除」共 %d 张（%@），释放约 %.1f MB",
                targets.count,
                breakdownText,
                freedMB
            )
        } catch {
            lastDeletedSummary = "已取消系统删除或操作失败：\(error.localizedDescription)"
        }
    }

    static func formatBytes(_ bytes: Int64) -> String {
        let mb = Double(bytes) / (1024 * 1024)
        return mb >= 1024 ? String(format: "%.2f GB", mb / 1024) : String(format: "%.1f MB", mb)
    }
}
