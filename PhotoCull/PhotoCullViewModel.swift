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
    @Published var scannedCount: Int = 0
    @Published var totalToScanCount: Int = 0
    @Published var scanStatusText = "100% 端侧离线识别模糊、闭眼与相似连拍，自动护航系统收藏照片"
    @Published var selectedScope: ScanScope = .recent1000
    @Published var selectedFilter: CullFilter = .allBad

    // 人性化守护偏好设置（持久化保存在本地）
    @Published var blurThreshold: Double = UserDefaults.standard.object(forKey: "pc_blur") as? Double ?? 30.0 {
        didSet {
            UserDefaults.standard.set(blurThreshold, forKey: "pc_blur")
        }
    }
    @Published var protectFavorites: Bool = UserDefaults.standard.object(forKey: "pc_fav") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(protectFavorites, forKey: "pc_fav")
        }
    }
    @Published var autoSelectScreenshots: Bool = UserDefaults.standard.object(forKey: "pc_shot") as? Bool ?? false {
        didSet {
            UserDefaults.standard.set(autoSelectScreenshots, forKey: "pc_shot")
        }
    }
    @Published var gridTapOpensZoom: Bool = UserDefaults.standard.object(forKey: "pc_zoom_tap") as? Bool ?? false {
        didSet {
            UserDefaults.standard.set(gridTapOpensZoom, forKey: "pc_zoom_tap")
        }
    }

    @Published var lastDeletedSummary: String?
    @Published var swipeHistory: [SwipeHistoryEntry] = []

    private let analyzer = PhotoAnalyzer()
    private var cancelRequested = false
    private var manualOverriddenIds = Set<String>()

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

    var badPhotosCount: Int {
        photos.filter { !$0.tags.isEmpty }.count
    }

    var protectedFavoritesCount: Int {
        photos.filter { $0.isFavorite && !$0.tags.isEmpty && !$0.markedForDeletion }.count
    }

    var selectedCountInCurrentFilter: Int {
        filteredPhotos.filter(\.markedForDeletion).count
    }

    func selectAllInCurrentFilter() {
        let targetIds = Set(filteredPhotos.map(\.id))
        for idx in photos.indices where targetIds.contains(photos[idx].id) {
            // 在「优质保留」之外点全选时，若开启了收藏保护且非强制在「已选待删」页，仍保护❤️收藏照（除非当前就是在截图或单项分类想要全选非收藏照）
            if protectFavorites && photos[idx].isFavorite { continue }
            // 连拍组中的「最佳保留」不随普通全选误删，防止整组连拍被删光！
            if photos[idx].isClusterBest && selectedFilter == .similar { continue }
            photos[idx].markedForDeletion = true
            manualOverriddenIds.insert(photos[idx].id)
        }
        Haptics.medium()
    }

    func deselectAllInCurrentFilter() {
        let targetIds = Set(filteredPhotos.map(\.id))
        for idx in photos.indices where targetIds.contains(photos[idx].id) {
            photos[idx].markedForDeletion = false
            manualOverriddenIds.insert(photos[idx].id)
        }
        Haptics.light()
    }

    var markedPhotos: [AnalyzedPhoto] {
        photos.filter(\.markedForDeletion)
    }

    var estimatedSavedBytes: Int64 {
        markedPhotos.reduce(0) { $0 + $1.fileSizeBytes }
    }

    var deleteCategoryBreakdown: [DeleteCategorySummary] {
        var grouped: [DeleteCategory: [AnalyzedPhoto]] = [:]
        for item in markedPhotos {
            grouped[item.primaryDeleteCategory, default: []].append(item)
        }
        return DeleteCategory.allCases.compactMap { cat in
            guard let items = grouped[cat], !items.isEmpty else { return nil }
            let totalBytes = items.reduce(0) { $0 + $1.fileSizeBytes }
            return DeleteCategorySummary(category: cat, count: items.count, bytes: totalBytes, photos: items)
        }
    }

    func stopScanning() {
        cancelRequested = true
        Haptics.warning()
    }

    func refreshAuthStatus() {
        authStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    func requestAccessAndScan() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        authStatus = status
        guard status == .authorized || status == .limited else {
            scanStatusText = "尚未开启相册访问权限，请点击下方按钮前往系统设置授权。"
            return
        }
        await scanPhotos(limit: selectedScope.rawValue)
    }

    private func computeDefaultMark(tags: Set<PhotoIssueTag>, isFavorite: Bool, isClusterBest: Bool) -> Bool {
        if protectFavorites && isFavorite { return false }
        if isClusterBest {
            // 连拍最佳照除非本身严重闭眼/重度糊，否则保留
            let fatalTags: Set<PhotoIssueTag> = [.blurry, .eyesClosed, .dark, .overexposed]
            return !tags.intersection(fatalTags).isEmpty
        }
        if tags.isEmpty { return false }
        if tags == [.screenshot] {
            return autoSelectScreenshots
        }
        return true
    }

    private func buildTags(metrics: PhotoQualityMetrics, isScreenshot: Bool, isClusterDuplicate: Bool) -> Set<PhotoIssueTag> {
        var tags = Set<PhotoIssueTag>()
        if isScreenshot { tags.insert(.screenshot) }
        if metrics.sharpness < blurThreshold && !isScreenshot { tags.insert(.blurry) }
        let isTrueDarkFail =
            (metrics.brightness < 48 && (metrics.darkClipRatio > 0.55 || metrics.sharpness < 45))
            || metrics.darkClipRatio > 0.72
        if isTrueDarkFail { tags.insert(.dark) }
        if metrics.brightness > 218 || metrics.brightClipRatio > 0.40 { tags.insert(.overexposed) }
        if metrics.eyesClosedSuspected { tags.insert(.eyesClosed) }
        if isClusterDuplicate { tags.insert(.similarBurst) }
        return tags
    }

    /// 无需重新扫描相册，毫秒级根据新灵敏度与保护开关实时重算标签和勾选状态！
    func recalculateTagsAndSelections(resetManualOverrides: Bool = false) {
        if resetManualOverrides {
            manualOverriddenIds.removeAll()
        }
        for idx in photos.indices {
            let p = photos[idx]
            let isShot = p.asset.mediaSubtypes.contains(.photoScreenshot)
            let isDup = p.clusterId != nil && !p.isClusterBest
            let newTags = buildTags(metrics: p.metrics, isScreenshot: isShot, isClusterDuplicate: isDup)
            photos[idx].tags = newTags
            if !manualOverriddenIds.contains(p.id) {
                photos[idx].markedForDeletion = computeDefaultMark(
                    tags: newTags,
                    isFavorite: p.isFavorite,
                    isClusterBest: p.isClusterBest
                )
            }
        }
        Haptics.light()
    }

    func scanPhotos(limit: Int) async {
        guard !isScanning else { return }
        isScanning = true
        cancelRequested = false
        scanProgress = 0
        scannedCount = 0
        totalToScanCount = 0
        lastDeletedSummary = nil
        swipeHistory = []
        manualOverriddenIds = []
        photos = []
        clusters = []

        let fetchOpts = PHFetchOptions()
        fetchOpts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        fetchOpts.fetchLimit = limit
        let fetched = PHAsset.fetchAssets(with: .image, options: fetchOpts)
        let total = fetched.count
        totalToScanCount = total

        guard total > 0 else {
            isScanning = false
            scanStatusText = "相册中暂无可分析的照片。"
            return
        }

        var analyzed: [AnalyzedPhoto] = []
        analyzed.reserveCapacity(total)
        var fpItems: [(id: String, date: Date, fp: VNFeaturePrintObservation?)] = []
        fpItems.reserveCapacity(total)

        for idx in 0..<total {
            if cancelRequested { break }
            let asset = fetched.object(at: idx)
            scannedCount = idx + 1
            scanProgress = Double(idx + 1) / Double(total)
            if idx % 8 == 0 || idx == total - 1 {
                let badNow = analyzed.filter { !$0.tags.isEmpty }.count
                scanStatusText = "正在离线分析 \(idx + 1) / \(total) 张 · 已发现 \(badNow) 张可优化照片"
            }

            guard let img = await analyzer.fetchAnalysisImage(for: asset) else { continue }
            let isShot = asset.mediaSubtypes.contains(.photoScreenshot)
            let result = await analyzer.analyze(image: img, isScreenshot: isShot)

            let tags = buildTags(metrics: result.metrics, isScreenshot: isShot, isClusterDuplicate: false)
            let fav = asset.isFavorite
            let item = AnalyzedPhoto(
                id: asset.localIdentifier,
                asset: asset,
                fileSizeBytes: PhotoAnalyzer.estimateAssetFileSize(asset),
                creationDate: asset.creationDate ?? .distantPast,
                isFavorite: fav,
                pixelWidth: asset.pixelWidth,
                pixelHeight: asset.pixelHeight,
                metrics: result.metrics,
                tags: tags,
                clusterId: nil,
                isClusterBest: false,
                markedForDeletion: computeDefaultMark(tags: tags, isFavorite: fav, isClusterBest: false)
            )
            analyzed.append(item)
            fpItems.append((asset.localIdentifier, item.creationDate, result.featurePrint))

            if analyzed.count % 30 == 0 {
                photos = analyzed
                await Task.yield()
            }
        }

        scanStatusText = "正在对 \(analyzed.count) 张照片做连拍相似度聚类与最佳成片择优..."
        let rawClusters = await analyzer.clusterSimilarPhotos(items: fpItems)
        var builtClusters: [SimilarCluster] = []

        for (cIdx, idGroup) in rawClusters.enumerated() {
            let indices = idGroup.compactMap { id in analyzed.firstIndex(where: { $0.id == id }) }
            guard let bestIdx = indices.max(by: { analyzed[$0].overallScore < analyzed[$1].overallScore }) else { continue }
            for i in indices {
                analyzed[i].clusterId = cIdx
                if i == bestIdx {
                    analyzed[i].isClusterBest = true
                    analyzed[i].tags.remove(.similarBurst)
                    analyzed[i].markedForDeletion = computeDefaultMark(
                        tags: analyzed[i].tags,
                        isFavorite: analyzed[i].isFavorite,
                        isClusterBest: true
                    )
                } else {
                    analyzed[i].isClusterBest = false
                    analyzed[i].tags.insert(.similarBurst)
                    analyzed[i].markedForDeletion = computeDefaultMark(
                        tags: analyzed[i].tags,
                        isFavorite: analyzed[i].isFavorite,
                        isClusterBest: false
                    )
                }
            }
            builtClusters.append(SimilarCluster(id: cIdx, photoIds: idGroup, bestPhotoId: analyzed[bestIdx].id))
        }

        photos = analyzed
        clusters = builtClusters
        isScanning = false
        let badCount = analyzed.filter { !$0.tags.isEmpty }.count
        let prefix = cancelRequested ? "已暂停扫描：" : "智能体检完成："
        scanStatusText = "\(prefix)共分析 \(analyzed.count) 张，筛出 \(badCount) 张待优化（含 \(builtClusters.count) 组相似连拍）"
        Haptics.success()
    }

    func toggleMark(photoId: String) {
        guard let idx = photos.firstIndex(where: { $0.id == photoId }) else { return }
        photos[idx].markedForDeletion.toggle()
        manualOverriddenIds.insert(photoId)
        Haptics.light()
    }

    func setDecision(photoId: String, delete: Bool) {
        guard let idx = photos.firstIndex(where: { $0.id == photoId }) else { return }
        photos[idx].markedForDeletion = delete
        manualOverriddenIds.insert(photoId)
        Haptics.light()
    }

    func recordSwipeDecision(photo: AnalyzedPhoto, delete: Bool, currentIndex: Int) {
        swipeHistory.append(SwipeHistoryEntry(photoId: photo.id, wasMarked: photo.markedForDeletion, index: currentIndex))
        setDecision(photoId: photo.id, delete: delete)
    }

    func popLastSwipe() -> Int? {
        guard let last = swipeHistory.popLast() else { return nil }
        if let idx = photos.firstIndex(where: { $0.id == last.photoId }) {
            photos[idx].markedForDeletion = last.wasMarked
        }
        Haptics.medium()
        return last.index
    }

    // MARK: - 连拍组人性化择优操作
    func photosInCluster(_ cluster: SimilarCluster) -> [AnalyzedPhoto] {
        cluster.photoIds.compactMap { id in photos.first(where: { $0.id == id }) }
    }

    func promoteClusterBest(clusterId: Int, bestPhotoId: String) {
        guard let cPos = clusters.firstIndex(where: { $0.id == clusterId }) else { return }
        clusters[cPos].bestPhotoId = bestPhotoId
        for id in clusters[cPos].photoIds {
            guard let idx = photos.firstIndex(where: { $0.id == id }) else { continue }
            if id == bestPhotoId {
                photos[idx].isClusterBest = true
                photos[idx].tags.remove(.similarBurst)
                photos[idx].markedForDeletion = false
            } else {
                photos[idx].isClusterBest = false
                photos[idx].tags.insert(.similarBurst)
                if !(protectFavorites && photos[idx].isFavorite) {
                    photos[idx].markedForDeletion = true
                }
            }
            manualOverriddenIds.insert(id)
        }
        Haptics.medium()
    }

    func keepEntireCluster(clusterId: Int) {
        guard let cluster = clusters.first(where: { $0.id == clusterId }) else { return }
        for id in cluster.photoIds {
            guard let idx = photos.firstIndex(where: { $0.id == id }) else { continue }
            photos[idx].markedForDeletion = false
            manualOverriddenIds.insert(id)
        }
        Haptics.light()
    }

    func applyBestOnlyForAllClusters() {
        for cluster in clusters {
            promoteClusterBest(clusterId: cluster.id, bestPhotoId: cluster.bestPhotoId)
        }
        Haptics.success()
    }

    func unmarkCategory(_ category: DeleteCategory) {
        for idx in photos.indices {
            if photos[idx].markedForDeletion && photos[idx].primaryDeleteCategory == category {
                photos[idx].markedForDeletion = false
                manualOverriddenIds.insert(photos[idx].id)
            }
        }
        Haptics.medium()
    }

    func deleteMarkedPhotos() async {
        let targets = markedPhotos
        guard !targets.isEmpty else { return }
        let breakdownText = deleteCategoryBreakdown
            .map { "\($0.category.rawValue)\($0.count)张" }
            .joined(separator: "、")
        let assets = targets.map(\.asset) as NSArray
        let freedText = Self.formatBytes(estimatedSavedBytes)

        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(assets)
            }
            let deletedIds = Set(targets.map(\.id))
            photos.removeAll { deletedIds.contains($0.id) }
            // 同步清理已不足 2 张的连拍组
            clusters = clusters.compactMap { c in
                let remain = c.photoIds.filter { !deletedIds.contains($0) }
                guard remain.count >= 2 else { return nil }
                let best = remain.contains(c.bestPhotoId) ? c.bestPhotoId : remain[0]
                return SimilarCluster(id: c.id, photoIds: remain, bestPhotoId: best)
            }
            swipeHistory.removeAll()
            lastDeletedSummary = "✅ 已安全移入「最近删除」共 \(targets.count) 张（\(breakdownText)），腾出 \(freedText) 空间"
            Haptics.success()
        } catch {
            lastDeletedSummary = "已取消清理或未完成系统确认"
        }
    }

    static func formatBytes(_ bytes: Int64) -> String {
        let mb = Double(bytes) / (1024 * 1024)
        if mb < 0.1 && bytes > 0 { return "<0.1 MB" }
        return mb >= 1024 ? String(format: "%.2f GB", mb / 1024) : String(format: "%.1f MB", mb)
    }
}
