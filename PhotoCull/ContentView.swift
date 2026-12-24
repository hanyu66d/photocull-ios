import Photos
import SwiftUI

/// 按需懒加载缩略图组件：仅渲染屏幕可见项，支持上万张大相册丝滑滚动不爆内存
struct AssetThumbnailView: View {
    let asset: PHAsset
    let size: CGSize
    @State private var image: UIImage?

    private static let sharedManager = PHCachingImageManager()

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Color.white.opacity(0.08)
                    .overlay(ProgressView().scaleEffect(0.7))
            }
        }
        .task(id: asset.localIdentifier) {
            guard image == nil else { return }
            let opts = PHImageRequestOptions()
            opts.deliveryMode = .opportunistic
            opts.resizeMode = .fast
            opts.isNetworkAccessAllowed = true
            Self.sharedManager.requestImage(
                for: asset,
                targetSize: size,
                contentMode: .aspectFill,
                options: opts
            ) { img, _ in
                if let img {
                    Task { @MainActor in
                        self.image = img
                    }
                }
            }
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var vm: PhotoCullViewModel
    @State private var reviewMode: ReviewMode = .grid
    @State private var swipeIndex: Int = 0
    @State private var dragOffset: CGSize = .zero
    @State private var showDeleteSheet: Bool = false

    enum ReviewMode: String, CaseIterable {
        case grid = "批量网格"
        case swipe = "左滑右滑"
    }

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                Color(red: 0.05, green: 0.06, blue: 0.09).ignoresSafeArea()

                VStack(spacing: 10) {
                    headerCard
                    filterStrip

                    if !vm.photos.isEmpty && !vm.filteredPhotos.isEmpty {
                        selectionActionBar
                    }

                    if vm.isScanning && vm.photos.isEmpty {
                        scanningView
                    } else if vm.photos.isEmpty {
                        emptyStartView
                    } else if reviewMode == .grid {
                        gridGalleryView
                    } else {
                        swipeDeckView
                    }
                }
                .padding(.horizontal, 14)

                if !vm.markedPhotos.isEmpty {
                    floatingDeleteBar
                }
            }
            .navigationTitle("废片秒清 v0.3")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Picker("模式", selection: $reviewMode) {
                        ForEach(ReviewMode.allCases, id: \.self) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 156)
                }
            }
            .sheet(isPresented: $showDeleteSheet) {
                DeleteBreakdownSheet(showSheet: $showDeleteSheet)
                    .environmentObject(vm)
                    .presentationDetents([.medium, .large])
            }
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(ScanScope.allCases) { scope in
                        Button {
                            vm.selectedScope = scope
                        } label: {
                            HStack {
                                Text(scope.title)
                                if vm.selectedScope == scope {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "photo.on.rectangle.angled")
                        Text(vm.selectedScope.title)
                            .font(.caption.bold())
                        Image(systemName: "chevron.down")
                            .font(.caption2)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.12), in: Capsule())
                    .foregroundStyle(.white)
                }
                .disabled(vm.isScanning)

                Spacer()

                if vm.isScanning {
                    Button {
                        vm.stopScanning()
                    } label: {
                        Label("停止扫描", systemImage: "stop.fill")
                            .font(.caption.bold())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Color.red.gradient, in: Capsule())
                            .foregroundStyle(.white)
                    }
                } else {
                    Button {
                        Task { await vm.requestAccessAndScan() }
                    } label: {
                        Label(vm.photos.isEmpty ? "开始扫描" : "重新扫描", systemImage: "sparkles")
                            .font(.caption.bold())
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(Color.blue.gradient, in: Capsule())
                            .foregroundStyle(.white)
                    }
                }
            }

            Text(vm.scanStatusText)
                .font(.caption)
                .foregroundStyle(.secondary)

            if vm.isScanning {
                ProgressView(value: vm.scanProgress)
                    .tint(.orange)
            }

            if let msg = vm.lastDeletedSummary {
                Text(msg)
                    .font(.caption.bold())
                    .foregroundStyle(.green)
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private var filterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(CullFilter.allCases) { f in
                    let active = vm.selectedFilter == f
                    let count = vm.photos(for: f).count
                    Button {
                        vm.selectedFilter = f
                        swipeIndex = 0
                    } label: {
                        Text("\(f.rawValue)(\(count))")
                            .font(.caption.bold())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                active
                                    ? (f == .selectedToDelete ? Color.red : Color.orange)
                                    : Color.white.opacity(0.08),
                                in: Capsule()
                            )
                            .foregroundStyle(active ? (f == .selectedToDelete ? .white : .black) : .white)
                    }
                }
            }
        }
    }

    private var selectionActionBar: some View {
        let total = vm.filteredPhotos.count
        let selected = vm.selectedCountInCurrentFilter
        let allSelected = total > 0 && selected == total
        return HStack(spacing: 10) {
            Text("\(vm.selectedFilter.rawValue)：已选 \(selected) / \(total) 张")
                .font(.caption.bold())
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                if allSelected {
                    vm.deselectAllInCurrentFilter()
                } else {
                    vm.selectAllInCurrentFilter()
                }
            } label: {
                Label(allSelected ? "取消全选" : "全选本类", systemImage: allSelected ? "xmark.circle" : "checkmark.circle.fill")
                    .font(.caption.bold())
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(allSelected ? Color.white.opacity(0.14) : Color.orange.opacity(0.22), in: Capsule())
                    .foregroundStyle(allSelected ? .white : .orange)
            }
            if selected > 0 && !allSelected {
                Button("清空本类勾选") {
                    vm.deselectAllInCurrentFilter()
                }
                .font(.caption.bold())
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
    }

    private var scanningView: some View {
        VStack(spacing: 16) {
            Spacer()
            ProgressView(value: vm.scanProgress)
                .tint(.orange)
                .padding(.horizontal, 36)
            Text(String(format: "端侧离线分析中 %.0f%%", vm.scanProgress * 100))
                .font(.headline)
            Text("采用低内存懒加载架构，可安全扫描上万张照片，也可随时点右上角「停止扫描」先清理已检出废片")
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 24)
            Spacer()
        }
    }

    private var emptyStartView: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "photo.stack.fill")
                .font(.system(size: 56))
                .foregroundStyle(.orange.gradient)
            Text("全相册智能废片筛选")
                .font(.title3.bold())
            Text("顶部可切换扫描范围（最高支持「全部相册无上限」）\n删除前会清晰展示每一类待删照片的张数与体积，安全移入系统「最近删除」")
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 24)
            Spacer()
        }
    }

    private var gridGalleryView: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(vm.filteredPhotos) { item in
                    ZStack(alignment: .topTrailing) {
                        AssetThumbnailView(asset: item.asset, size: CGSize(width: 240, height: 240))
                            .frame(height: 118)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(item.markedForDeletion ? Color.red : (item.isClusterBest ? Color.green : Color.clear), lineWidth: 2.5)
                            )

                        Image(systemName: item.markedForDeletion ? "trash.circle.fill" : "checkmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(item.markedForDeletion ? .red : .green)
                            .background(Circle().fill(.black.opacity(0.65)))
                            .padding(6)

                        VStack {
                            Spacer()
                            HStack(spacing: 4) {
                                if item.isClusterBest {
                                    Text("👑最佳")
                                        .font(.system(size: 10, weight: .bold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.green.opacity(0.88), in: Capsule())
                                        .foregroundStyle(.black)
                                } else if let firstTag = item.tags.first {
                                    Text(firstTag.rawValue)
                                        .font(.system(size: 10, weight: .bold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(firstTag.tint.opacity(0.9), in: Capsule())
                                        .foregroundStyle(.black)
                                }
                                Spacer()
                                Text("锐\(Int(item.metrics.sharpness))")
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(.black.opacity(0.7), in: Capsule())
                                    .foregroundStyle(.white)
                            }
                            .padding(5)
                        }
                    }
                    .onTapGesture {
                        vm.toggleMark(photoId: item.id)
                    }
                }
            }
            .padding(.bottom, 90)
        }
    }

    private var swipeDeckView: some View {
        let list = vm.filteredPhotos
        return VStack(spacing: 14) {
            if list.isEmpty || swipeIndex >= list.count {
                Spacer()
                Text("当前分类已全部精筛完毕 ✅")
                    .font(.headline)
                Button("重新浏览本组") { swipeIndex = 0 }
                    .buttonStyle(.borderedProminent)
                Spacer()
            } else {
                let item = list[swipeIndex]
                Text("第 \(swipeIndex + 1) / \(list.count) 张 · 左滑标废片 / 右滑保留")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)

                ZStack(alignment: .bottomLeading) {
                    AssetThumbnailView(asset: item.asset, size: CGSize(width: 720, height: 720))
                        .frame(maxWidth: .infinity, maxHeight: 380)
                        .clipShape(RoundedRectangle(cornerRadius: 22))
                        .shadow(radius: 12)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            ForEach(Array(item.tags), id: \.self) { t in
                                Label(t.rawValue, systemImage: t.symbol)
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(t.tint, in: Capsule())
                                    .foregroundStyle(.black)
                            }
                        }
                        Text(String(format: "清晰度 %.0f/100 · 亮度 %.0f · 体积 %@", item.metrics.sharpness, item.metrics.brightness, PhotoCullViewModel.formatBytes(item.fileSizeBytes)))
                            .font(.caption.monospaced())
                            .foregroundStyle(.white)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
                    .clipShape(RoundedRectangle(cornerRadius: 22))
                }
                .offset(x: dragOffset.width, y: dragOffset.height * 0.15)
                .rotationEffect(.degrees(Double(dragOffset.width / 22)))
                .gesture(
                    DragGesture()
                        .onChanged { v in dragOffset = v.translation }
                        .onEnded { v in
                            if v.translation.width < -90 {
                                vm.setDecision(photoId: item.id, delete: true)
                                swipeIndex += 1
                            } else if v.translation.width > 90 {
                                vm.setDecision(photoId: item.id, delete: false)
                                swipeIndex += 1
                            }
                            withAnimation(.spring()) { dragOffset = .zero }
                        }
                )

                HStack(spacing: 28) {
                    Button {
                        vm.setDecision(photoId: item.id, delete: true)
                        swipeIndex += 1
                    } label: {
                        Label("标为废片", systemImage: "trash.fill")
                            .font(.subheadline.bold())
                            .padding(.horizontal, 22)
                            .padding(.vertical, 12)
                            .background(Color.red.gradient, in: Capsule())
                            .foregroundStyle(.white)
                    }

                    Button {
                        vm.setDecision(photoId: item.id, delete: false)
                        swipeIndex += 1
                    } label: {
                        Label("保留成片", systemImage: "heart.fill")
                            .font(.subheadline.bold())
                            .padding(.horizontal, 22)
                            .padding(.vertical, 12)
                            .background(Color.green.gradient, in: Capsule())
                            .foregroundStyle(.black)
                    }
                }
                Spacer(minLength: 74)
            }
        }
    }

    private var floatingDeleteBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("已勾选 \(vm.markedPhotos.count) 张待删照片")
                    .font(.subheadline.bold())
                Text("预计释放 \(PhotoCullViewModel.formatBytes(vm.estimatedSavedBytes)) · 点击核对分类清单")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.88))
            }
            Spacer()
            Button {
                showDeleteSheet = true
            } label: {
                Text("查看清单并清理")
                    .font(.subheadline.bold())
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.white, in: Capsule())
                    .foregroundStyle(.red)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.red.gradient, in: RoundedRectangle(cornerRadius: 18))
        .shadow(color: .red.opacity(0.4), radius: 12, y: 6)
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }
}

/// 删除前分类明细确认弹窗：清楚展示每类待删照片张数与空间，并支持按分类一键撤回不删
struct DeleteBreakdownSheet: View {
    @EnvironmentObject var vm: PhotoCullViewModel
    @Binding var showSheet: Bool

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("将要移入「最近删除」共 \(vm.markedPhotos.count) 张")
                                .font(.headline)
                            Text("预计释放 \(PhotoCullViewModel.formatBytes(vm.estimatedSavedBytes)) 空间（30 天内可在系统相册恢复）")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "trash.slash.circle.fill")
                            .font(.largeTitle)
                            .foregroundStyle(.red)
                    }
                    .padding(.vertical, 4)
                }

                Section("将要删除的照片分类明细（可单独取消某类）") {
                    if vm.deleteCategoryBreakdown.isEmpty {
                        Text("当前没有勾选任何待删照片")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(vm.deleteCategoryBreakdown) { row in
                            HStack(spacing: 12) {
                                Image(systemName: row.category.symbol)
                                    .font(.title3)
                                    .foregroundStyle(row.category.tint)
                                    .frame(width: 28)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.category.rawValue)
                                        .font(.subheadline.bold())
                                    Text("预计释放 \(PhotoCullViewModel.formatBytes(row.bytes))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }

                                Spacer()

                                Text("\(row.count) 张")
                                    .font(.subheadline.bold().monospacedDigit())
                                    .foregroundStyle(.red)

                                Button("不删此类") {
                                    vm.unmarkCategory(row.category)
                                    if vm.markedPhotos.isEmpty {
                                        showSheet = false
                                    }
                                }
                                .font(.caption.bold())
                                .buttonStyle(.bordered)
                                .tint(.gray)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
            .navigationTitle("删除分类核对")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showSheet = false }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    showSheet = false
                    Task { await vm.deleteMarkedPhotos() }
                } label: {
                    Text("确认移入「最近删除」（共 \(vm.markedPhotos.count) 张）")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(vm.markedPhotos.isEmpty ? Color.gray : Color.red, in: RoundedRectangle(cornerRadius: 14))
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
