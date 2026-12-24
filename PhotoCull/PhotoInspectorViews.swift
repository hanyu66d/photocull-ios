import Photos
import SwiftUI
import UIKit

// MARK: - 1. 相似连拍并排择优视图（一键换最佳 / 整组保留）
struct BurstCompareListView: View {
    @EnvironmentObject var vm: PhotoCullViewModel
    let onInspect: (AnalyzedPhoto) -> Void

    var body: some View {
        if vm.clusters.isEmpty {
            VStack(spacing: 12) {
                Spacer()
                Image(systemName: "square.stack.3d.down.right.fill")
                    .font(.system(size: 46))
                    .foregroundStyle(Theme.cyan)
                Text("本次扫描未发现重复的相似连拍组")
                    .font(.subheadline.bold())
                    .foregroundStyle(.white)
                Text("如果相册较大，可以切换顶部扫描范围至「最近 3,000 张」或「全相册无上限」")
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.55))
                    .padding(.horizontal, 28)
                Spacer()
            }
        } else {
            ScrollView {
                VStack(spacing: 14) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("共识别出 \(vm.clusters.count) 组相似连拍")
                                .font(.subheadline.bold())
                                .foregroundStyle(.white)
                            Text("AI 已为您自动挑选每组最清晰且不闭眼的一张保留，点击任意照片可换选或放大对比")
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.6))
                        }
                        Spacer()
                        Button {
                            vm.applyBestOnlyForAllClusters()
                        } label: {
                            Text("全部仅留最佳")
                                .font(.caption.bold())
                                .padding(.horizontal, 11)
                                .padding(.vertical, 7)
                                .background(Theme.cyan.opacity(0.2), in: Capsule())
                                .foregroundStyle(Theme.cyan)
                        }
                    }
                    .padding(12)
                    .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                    ForEach(Array(vm.clusters.enumerated()), id: \.element.id) { idx, cluster in
                        let groupPhotos = vm.photosInCluster(cluster)
                        if groupPhotos.count >= 2 {
                            burstClusterCard(index: idx + 1, cluster: cluster, items: groupPhotos)
                        }
                    }
                }
                .padding(.bottom, 98)
            }
        }
    }

    private func burstClusterCard(index: Int, cluster: SimilarCluster, items: [AnalyzedPhoto]) -> some View {
        let deletingCount = items.filter(\.markedForDeletion).count
        let savedBytes = items.filter(\.markedForDeletion).reduce(0) { $0 + $1.fileSizeBytes }

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 6) {
                    Text("连拍组 #\(index)")
                        .font(.subheadline.bold())
                        .foregroundStyle(.white)
                    Text("留 \(items.count - deletingCount) 删 \(deletingCount)")
                        .font(.system(size: 11, weight: .bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(Theme.cyan.opacity(0.18), in: Capsule())
                        .foregroundStyle(Theme.cyan)
                    if savedBytes > 0 {
                        Text("省 \(PhotoCullViewModel.formatBytes(savedBytes))")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }
                Spacer()
                Button("整组全留") {
                    vm.keepEntireCluster(clusterId: cluster.id)
                }
                .font(.caption.bold())
                .foregroundStyle(Theme.keepGreen)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(items) { photo in
                        let isBest = photo.id == cluster.bestPhotoId
                        VStack(spacing: 6) {
                            ZStack(alignment: .topTrailing) {
                                AssetThumbnailView(asset: photo.asset, size: CGSize(width: 340, height: 340))
                                    .frame(width: 136, height: 162)
                                    .clipped()
                                    .overlay(photo.markedForDeletion ? Theme.deleteCoral.opacity(0.20) : Color.clear)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .stroke(
                                                isBest ? Theme.keepGreen : (photo.markedForDeletion ? Theme.deleteCoral : Color.white.opacity(0.15)),
                                                lineWidth: isBest || photo.markedForDeletion ? 2.5 : 1
                                            )
                                    )
                                    .onTapGesture {
                                        onInspect(photo)
                                    }

                                VStack(alignment: .trailing) {
                                    HStack {
                                        if isBest {
                                            Text("👑 最佳保留")
                                                .font(.system(size: 10, weight: .heavy))
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 3)
                                                .background(Theme.keepGreen, in: Capsule())
                                                .foregroundStyle(.black)
                                        } else if photo.isFavorite {
                                            Text("❤️ 收藏")
                                                .font(.system(size: 10, weight: .bold))
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 3)
                                                .background(Color.pink, in: Capsule())
                                                .foregroundStyle(.white)
                                        }
                                        Spacer()
                                        Button {
                                            vm.toggleMark(photoId: photo.id)
                                        } label: {
                                            Image(systemName: photo.markedForDeletion ? "trash.circle.fill" : "checkmark.circle.fill")
                                                .font(.title3)
                                                .foregroundStyle(photo.markedForDeletion ? Theme.deleteCoral : Theme.keepGreen)
                                                .background(Circle().fill(.black.opacity(0.68)))
                                        }
                                    }
                                    Spacer()
                                    HStack {
                                        Text("清晰 \(Int(photo.metrics.sharpness))")
                                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(.black.opacity(0.68), in: Capsule())
                                            .foregroundStyle(.white)
                                        Spacer()
                                        Image(systemName: "magnifyingglass")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(.white)
                                            .padding(5)
                                            .background(.black.opacity(0.68), in: Circle())
                                    }
                                }
                                .padding(7)
                            }
                            .frame(width: 136, height: 162)

                            Button {
                                vm.promoteClusterBest(clusterId: cluster.id, bestPhotoId: photo.id)
                            } label: {
                                Text(isBest ? "已设为保留" : "👑 改留这张")
                                    .font(.system(size: 11, weight: .bold))
                                    .frame(width: 136)
                                    .padding(.vertical, 6)
                                    .background(
                                        isBest ? Theme.keepGreen.opacity(0.20) : Color.white.opacity(0.09),
                                        in: Capsule()
                                    )
                                    .foregroundStyle(isBest ? Theme.keepGreen : .white)
                            }
                            .disabled(isBest && !photo.markedForDeletion)
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.09), lineWidth: 1)
        )
    }
}

// MARK: - 2. 高清全屏双指缩放检视器（双击 2.5x 看闭眼与对焦 + 左右快速切图）
struct PhotoDetailInspectorSheet: View {
    @EnvironmentObject var vm: PhotoCullViewModel
    @Environment(\.dismiss) private var dismiss
    let initialPhotoId: String
    let contextIds: [String]

    @State private var currentId: String = ""
    @State private var hdImage: UIImage?
    @State private var zoomScale: CGFloat = 1.0
    @State private var lastZoomScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var lastPanOffset: CGSize = .zero

    private var activePhoto: AnalyzedPhoto? {
        let targetId = currentId.isEmpty ? initialPhotoId : currentId
        return vm.photos.first(where: { $0.id == targetId })
    }

    private var currentIndex: Int? {
        let targetId = currentId.isEmpty ? initialPhotoId : currentId
        return contextIds.firstIndex(of: targetId)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                if let item = activePhoto {
                    VStack(spacing: 0) {
                        // 高清可缩放画布
                        GeometryReader { geo in
                            ZStack {
                                if let hdImage {
                                    Image(uiImage: hdImage)
                                        .resizable()
                                        .scaledToFit()
                                        .frame(width: geo.size.width, height: geo.size.height)
                                        .scaleEffect(zoomScale)
                                        .offset(panOffset)
                                        .gesture(
                                            MagnificationGesture()
                                                .onChanged { val in
                                                    zoomScale = min(5.0, max(1.0, lastZoomScale * val))
                                                }
                                                .onEnded { _ in
                                                    lastZoomScale = zoomScale
                                                    if zoomScale <= 1.02 {
                                                        resetZoom()
                                                    }
                                                }
                                        )
                                        .simultaneousGesture(
                                            DragGesture()
                                                .onChanged { val in
                                                    guard zoomScale > 1.05 else { return }
                                                    panOffset = CGSize(
                                                        width: lastPanOffset.width + val.translation.width,
                                                        height: lastPanOffset.height + val.translation.height
                                                    )
                                                }
                                                .onEnded { _ in
                                                    lastPanOffset = panOffset
                                                }
                                        )
                                        .onTapGesture(count: 2) {
                                            withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
                                                if zoomScale > 1.2 {
                                                    resetZoom()
                                                } else {
                                                    zoomScale = 2.5
                                                    lastZoomScale = 2.5
                                                }
                                            }
                                            Haptics.light()
                                        }
                                } else {
                                    ProgressView("加载高清原图中...")
                                        .tint(Theme.cyan)
                                        .foregroundStyle(.white)
                                }
                            }
                        }

                        // 底部诊断详情与操作面板
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("💡 双击画面或双指捏合可 2.5x 放大检查眼睛与焦点细节")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.cyan)
                                Spacer()
                                if zoomScale > 1.05 {
                                    Button("还原缩放") {
                                        withAnimation { resetZoom() }
                                    }
                                    .font(.caption2.bold())
                                    .foregroundStyle(.white)
                                }
                            }

                            Text(item.humanDiagnosis)
                                .font(.subheadline.bold())
                                .foregroundStyle(.white)

                            HStack(spacing: 12) {
                                Label("清晰度 \(Int(item.metrics.sharpness))/100", systemImage: "viewfinder")
                                Label("亮度 \(Int(item.metrics.brightness))", systemImage: "sun.max")
                                Label(PhotoCullViewModel.formatBytes(item.fileSizeBytes), systemImage: "internaldrive")
                            }
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.white.opacity(0.72))

                            Text("拍摄于 \(item.formattedDate) · 分辨率 \(item.resolutionText)")
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.5))

                            HStack(spacing: 12) {
                                Button {
                                    stepPhoto(by: -1)
                                } label: {
                                    Image(systemName: "chevron.left")
                                        .font(.headline)
                                        .frame(width: 46, height: 46)
                                        .background(Color.white.opacity(0.12), in: Circle())
                                        .foregroundStyle(.white)
                                }
                                .disabled((currentIndex ?? 0) <= 0)
                                .opacity((currentIndex ?? 0) <= 0 ? 0.35 : 1)

                                Button {
                                    vm.toggleMark(photoId: item.id)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: item.markedForDeletion ? "arrow.uturn.backward.circle.fill" : "trash.fill")
                                        Text(item.markedForDeletion ? "已标待删 · 点击改为保留" : "当前保留 · 点击标为待删")
                                    }
                                    .font(.subheadline.bold())
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 14)
                                    .background(
                                        item.markedForDeletion ? AnyShapeStyle(Theme.keepGreen) : AnyShapeStyle(Theme.dangerGradient),
                                        in: Capsule()
                                    )
                                    .foregroundStyle(item.markedForDeletion ? .black : .white)
                                }

                                Button {
                                    stepPhoto(by: 1)
                                } label: {
                                    Image(systemName: "chevron.right")
                                        .font(.headline)
                                        .frame(width: 46, height: 46)
                                        .background(Color.white.opacity(0.12), in: Circle())
                                        .foregroundStyle(.white)
                                }
                                .disabled((currentIndex ?? contextIds.count) >= contextIds.count - 1)
                                .opacity((currentIndex ?? contextIds.count) >= contextIds.count - 1 ? 0.35 : 1)
                            }
                        }
                        .padding(16)
                        .background(.ultraThinMaterial)
                    }
                    .task(id: item.id) {
                        resetZoom()
                        await loadHighResImage(for: item.asset)
                    }
                }
            }
            .navigationTitle(
                currentIndex != nil
                    ? "高清检视 (\((currentIndex ?? 0) + 1)/\(contextIds.count))"
                    : "高清检视"
            )
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .onAppear {
            currentId = initialPhotoId
        }
    }

    private func resetZoom() {
        zoomScale = 1.0
        lastZoomScale = 1.0
        panOffset = .zero
        lastPanOffset = .zero
    }

    private func stepPhoto(by delta: Int) {
        guard let idx = currentIndex else { return }
        let next = idx + delta
        guard next >= 0 && next < contextIds.count else { return }
        hdImage = nil
        currentId = contextIds[next]
        Haptics.light()
    }

    private func loadHighResImage(for asset: PHAsset) async {
        let opts = PHImageRequestOptions()
        opts.deliveryMode = .opportunistic
        opts.resizeMode = .fast
        opts.isNetworkAccessAllowed = true
        PHImageManager.default().requestImage(
            for: asset,
            targetSize: CGSize(width: 1800, height: 1800),
            contentMode: .aspectFit,
            options: opts
        ) { img, _ in
            if let img {
                Task { @MainActor in
                    self.hdImage = img
                }
            }
        }
    }
}

// MARK: - 3. 灵敏度与人性化守护设置弹窗（无需重扫实时生效！）
struct SensitivitySettingsSheet: View {
    @EnvironmentObject var vm: PhotoCullViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("防误删安全护航（修改后立即生效，无需重扫）") {
                    Toggle(isOn: Binding(
                        get: { vm.protectFavorites },
                        set: { val in
                            vm.protectFavorites = val
                            vm.recalculateTagsAndSelections()
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("❤️ 自动保护「个人收藏」照片")
                                .font(.subheadline.bold())
                            Text("在系统相册点过爱心的照片永不自动勾选待删")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(.pink)

                    Toggle(isOn: Binding(
                        get: { vm.autoSelectScreenshots },
                        set: { val in
                            vm.autoSelectScreenshots = val
                            vm.recalculateTagsAndSelections()
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("📱 扫描时默认勾选手机截图")
                                .font(.subheadline.bold())
                            Text("默认关闭以保护二维码/车票/聊天截图；也可在「手机截图」分类手动全选")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(Theme.cyan)

                    Toggle(isOn: $vm.gridTapOpensZoom) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("🔍 网格点击照片直接打开高清大图")
                                .font(.subheadline.bold())
                            Text("开启后点照片看大图、点右上角图标勾选；关闭时点照片直接极速勾选")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(Theme.cyan)
                }

                Section("模糊虚焦识别灵敏度（当前阈值：\(Int(vm.blurThreshold))）") {
                    HStack(spacing: 8) {
                        ForEach(SensitivityPreset.allCases) { preset in
                            let selected = abs(vm.blurThreshold - preset.blurCutoff) < 2.0
                            Button {
                                vm.blurThreshold = preset.blurCutoff
                                vm.recalculateTagsAndSelections()
                            } label: {
                                VStack(spacing: 3) {
                                    Text(preset.rawValue)
                                        .font(.caption.bold())
                                    Text("阈值 \(Int(preset.blurCutoff))")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(
                                    selected ? Theme.cyan.opacity(0.22) : Color.secondary.opacity(0.12),
                                    in: RoundedRectangle(cornerRadius: 10)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Slider(
                        value: Binding(
                            get: { vm.blurThreshold },
                            set: { val in
                                vm.blurThreshold = val
                                vm.recalculateTagsAndSelections()
                            }
                        ),
                        in: 16...46,
                        step: 1
                    )
                    .tint(Theme.cyan)

                    Text("数值越低越保守（只抓重度糊片），数值越高越严格。调整滑块会实时更新已扫出的废片数量。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    if !vm.photos.isEmpty {
                        Button("重置所有手动勾选为 AI 默认推荐") {
                            vm.recalculateTagsAndSelections(resetManualOverrides: true)
                        }
                        .font(.caption.bold())
                        .foregroundStyle(Theme.cyan)
                    }
                }
            }
            .navigationTitle("守护与灵敏度设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 4. 删除前分类缩略图核对清单（支持单张点选撤回 & 整类撤回）
struct DeleteBreakdownSheet: View {
    @EnvironmentObject var vm: PhotoCullViewModel
    @Binding var showSheet: Bool

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                            .font(.system(size: 34))
                            .foregroundStyle(Theme.keepGreen)

                        VStack(alignment: .leading, spacing: 4) {
                            Text("即将安全清理 \(vm.markedPhotos.count) 张（省 \(PhotoCullViewModel.formatBytes(vm.estimatedSavedBytes))）")
                                .font(.subheadline.bold())
                            Text("点击下方确认后仅移入 iPhone 系统相册「最近删除」，30 天内随时可无损找回；点击任意缩略图可立即把该张剔除不删。")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("待删照片分类与缩略图核对（点单张或整类均可保留）") {
                    if vm.deleteCategoryBreakdown.isEmpty {
                        Text("当前已没有勾选任何待删照片")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(vm.deleteCategoryBreakdown) { row in
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 10) {
                                    Image(systemName: row.category.symbol)
                                        .font(.headline)
                                        .foregroundStyle(row.category.tint)
                                        .frame(width: 26)

                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(row.category.rawValue)
                                            .font(.subheadline.bold())
                                        Text("\(row.count) 张 · 预计释放 \(PhotoCullViewModel.formatBytes(row.bytes))")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }

                                    Spacer()

                                    Button("保留整类") {
                                        vm.unmarkCategory(row.category)
                                        if vm.markedPhotos.isEmpty {
                                            showSheet = false
                                        }
                                    }
                                    .font(.caption.bold())
                                    .buttonStyle(.bordered)
                                    .tint(Theme.keepGreen)
                                }

                                // 横向缩略图快速复核条：点任意一张直接救回不删！
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(row.photos.prefix(24)) { item in
                                            ZStack(alignment: .topTrailing) {
                                                AssetThumbnailView(asset: item.asset, size: CGSize(width: 140, height: 140))
                                                    .frame(width: 64, height: 64)
                                                    .clipped()
                                                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                                                Image(systemName: "xmark.circle.fill")
                                                    .font(.caption)
                                                    .foregroundStyle(.white)
                                                    .background(Circle().fill(Theme.deleteCoral))
                                                    .padding(3)
                                            }
                                            .onTapGesture {
                                                vm.setDecision(photoId: item.id, delete: false)
                                                if vm.markedPhotos.isEmpty {
                                                    showSheet = false
                                                }
                                            }
                                        }
                                        if row.photos.count > 24 {
                                            Text("+\(row.photos.count - 24)张")
                                                .font(.caption2.bold())
                                                .foregroundStyle(.secondary)
                                                .frame(width: 54, height: 64)
                                                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
                                        }
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
            .navigationTitle("清理前最后核对")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("返回修改") { showSheet = false }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    showSheet = false
                    Task { await vm.deleteMarkedPhotos() }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "trash.fill")
                        Text("确认移入「最近删除」（\(vm.markedPhotos.count) 张 · 省 \(PhotoCullViewModel.formatBytes(vm.estimatedSavedBytes))）")
                    }
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(
                        vm.markedPhotos.isEmpty ? AnyShapeStyle(Color.gray) : AnyShapeStyle(Theme.dangerGradient),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )
                    .foregroundStyle(.white)
                }
                .disabled(vm.markedPhotos.isEmpty)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial)
            }
        }
    }
}
