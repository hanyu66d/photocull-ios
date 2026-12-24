import Photos
import SwiftUI
import UIKit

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
                Color.white.opacity(0.06)
                    .overlay(ProgressView().tint(Theme.cyan).scaleEffect(0.7))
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
    @State private var showSettingsSheet: Bool = false
    @State private var inspectingPhoto: AnalyzedPhoto?

    enum ReviewMode: String, CaseIterable {
        case grid = "网格批选"
        case swipe = "滑卡精筛"
        case burst = "连拍择优"

        var icon: String {
            switch self {
            case .grid: return "square.grid.3x3.fill"
            case .swipe: return "rectangle.portrait.on.rectangle.portrait.angled.fill"
            case .burst: return "square.stack.3d.down.right.fill"
            }
        }
    }

    private let columns = [
        GridItem(.flexible(), spacing: 9),
        GridItem(.flexible(), spacing: 9),
        GridItem(.flexible(), spacing: 9)
    ]

    var body: some View {
        ZStack(alignment: .bottom) {
            Theme.bgGradient.ignoresSafeArea()

            VStack(spacing: 10) {
                topBrandBar

                if vm.isScanning && vm.photos.isEmpty {
                    scanningHeroView
                } else if vm.photos.isEmpty {
                    welcomeHeroView
                } else {
                    activeWorkspaceHeader

                    if reviewMode != .burst {
                        filterStrip
                    }

                    if reviewMode == .grid {
                        if !vm.filteredPhotos.isEmpty {
                            selectionActionBar
                        }
                        gridGalleryView
                    } else if reviewMode == .swipe {
                        swipeDeckView
                    } else {
                        BurstCompareListView { photo in
                            inspectingPhoto = photo
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)

            if !vm.markedPhotos.isEmpty && !vm.photos.isEmpty {
                floatingDeleteBar
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: vm.markedPhotos.count)
        .onAppear {
            vm.refreshAuthStatus()
        }
        .sheet(isPresented: $showDeleteSheet) {
            DeleteBreakdownSheet(showSheet: $showDeleteSheet)
                .environmentObject(vm)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showSettingsSheet) {
            SensitivitySettingsSheet()
                .environmentObject(vm)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(item: $inspectingPhoto) { target in
            PhotoDetailInspectorSheet(
                initialPhotoId: target.id,
                contextIds: (reviewMode == .burst ? vm.photos : vm.filteredPhotos).map(\.id)
            )
            .environmentObject(vm)
        }
    }

    // MARK: - 顶部品牌与全局设置栏
    private var topBrandBar: some View {
        HStack(spacing: 10) {
            Image("BrandLogo")
                .resizable()
                .scaledToFill()
                .frame(width: 34, height: 34)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(Theme.cyan.opacity(0.45), lineWidth: 1)
                )
                .shadow(color: Theme.cyan.opacity(0.35), radius: 6)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text("photo_clean")
                        .font(.system(size: 18, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                    Text("AI 离线版")
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Theme.cyan.opacity(0.18), in: Capsule())
                        .foregroundStyle(Theme.cyan)
                }
                Text("端侧隐私护航 · 零上传智能清相册")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.55))
            }

            Spacer()

            Button {
                showSettingsSheet = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "slider.horizontal.3")
                    Text("守护设置")
                }
                .font(.caption.bold())
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(Color.white.opacity(0.10), in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 1))
                .foregroundStyle(.white)
            }
        }
    }

    // MARK: - 首次进入人性化欢迎页
    private var welcomeHeroView: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 18) {
                Spacer(minLength: 10)

                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [Theme.cyan.opacity(0.32), Theme.indigo.opacity(0.12), .clear],
                                center: .center,
                                startRadius: 10,
                                endRadius: 88
                            )
                        )
                        .frame(width: 170, height: 170)

                    Image("BrandLogo")
                        .resizable()
                        .scaledToFill()
                        .frame(width: 96, height: 96)
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .stroke(Theme.cyan.opacity(0.6), lineWidth: 1.5)
                        )
                        .shadow(color: Theme.cyan.opacity(0.4), radius: 16, y: 6)
                }

                VStack(spacing: 6) {
                    Text("轻松腾出相册空间，绝不误删珍贵回忆")
                        .font(.title3.bold())
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white)

                    Text("所有图像识别均在您的 iPhone 芯片本地完成，不联网、不上传任何一张照片")
                        .font(.caption)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white.opacity(0.65))
                        .padding(.horizontal, 12)
                }

                // 三大人性化安心承诺卡
                VStack(spacing: 10) {
                    humaneFeatureRow(
                        icon: "heart.text.square.fill",
                        tint: Color(red: 0.98, green: 0.44, blue: 0.62),
                        title: "珍贵照片免误删保护",
                        desc: "自动跳过系统「❤️ 个人收藏」；手机截图单独归类，默认不乱勾防删票据凭证"
                    )
                    humaneFeatureRow(
                        icon: "sparkles.rectangle.stack.fill",
                        tint: Theme.cyan,
                        title: "连拍自动择优 + 双指放大复核",
                        desc: "相似连拍自动留最清晰一张；任意照片可双指高清放大查验人脸闭眼与对焦"
                    )
                    humaneFeatureRow(
                        icon: "shield.checkered",
                        tint: Theme.keepGreen,
                        title: "删前分类缩略图核对 · 30天可反悔",
                        desc: "清理前逐类展示照片清单，仅移入系统相册「最近删除」，随时可找回"
                    )
                }
                .padding(14)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(Color.white.opacity(0.09), lineWidth: 1)
                )

                // 拇指友好：直观选择扫描范围卡片
                VStack(alignment: .leading, spacing: 8) {
                    Text("选择本次扫描范围")
                        .font(.caption.bold())
                        .foregroundStyle(.white.opacity(0.75))

                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(ScanScope.allCases) { scope in
                            let selected = vm.selectedScope == scope
                            Button {
                                vm.selectedScope = scope
                                Haptics.light()
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text(scope.title)
                                            .font(.subheadline.bold())
                                        Spacer()
                                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(selected ? Theme.cyan : .white.opacity(0.3))
                                    }
                                    Text(scope.shortBadge)
                                        .font(.system(size: 11))
                                        .foregroundStyle(selected ? Theme.cyan : .white.opacity(0.55))
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(
                                    selected ? Theme.cyan.opacity(0.16) : Color.white.opacity(0.05),
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .stroke(selected ? Theme.cyan : Color.white.opacity(0.08), lineWidth: selected ? 1.5 : 1)
                                )
                                .foregroundStyle(.white)
                            }
                        }
                    }
                }

                if vm.authStatus == .denied || vm.authStatus == .restricted {
                    VStack(spacing: 8) {
                        Text("需要相册读写权限才能在本地为您筛查废片")
                            .font(.caption.bold())
                            .foregroundStyle(Theme.amber)
                        Button {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        } label: {
                            Label("前往系统设置开启照片权限", systemImage: "gearshape.fill")
                                .font(.subheadline.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(Theme.amber, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .foregroundStyle(.black)
                        }
                    }
                } else {
                    Button {
                        Haptics.medium()
                        Task { await vm.requestAccessAndScan() }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "wand.and.stars")
                                .font(.headline)
                            Text("开始智能扫描（\(vm.selectedScope.title)）")
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(Theme.primaryGradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .foregroundStyle(.white)
                        .shadow(color: Theme.cyan.opacity(0.38), radius: 14, y: 6)
                    }
                }

                Spacer(minLength: 24)
            }
        }
    }

    private func humaneFeatureRow(icon: String, tint: Color, title: String, desc: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(tint)
                .frame(width: 30, height: 30)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.bold())
                    .foregroundStyle(.white)
                Text(desc)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.62))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - 首批分析中的环形动画视图
    private var scanningHeroView: some View {
        VStack(spacing: 20) {
            Spacer()
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.1), lineWidth: 10)
                    .frame(width: 132, height: 132)

                Circle()
                    .trim(from: 0, to: max(0.03, vm.scanProgress))
                    .stroke(Theme.primaryGradient, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 132, height: 132)
                    .animation(.easeOut(duration: 0.2), value: vm.scanProgress)

                VStack(spacing: 2) {
                    Text(String(format: "%.0f%%", vm.scanProgress * 100))
                        .font(.system(size: 28, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                    Text("\(vm.scannedCount)/\(max(1, vm.totalToScanCount))")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.cyan)
                }
            }

            Text(vm.scanStatusText)
                .font(.subheadline.bold())
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
                .padding(.horizontal, 16)

            Text("扫描满 30 张后会自动边扫边展示结果，无需干等；您也可以随时暂停先清理已发现的照片")
                .font(.caption)
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.58))
                .padding(.horizontal, 26)

            Button {
                vm.stopScanning()
            } label: {
                Label("暂停扫描并查看当前结果", systemImage: "pause.fill")
                    .font(.caption.bold())
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(Color.white.opacity(0.12), in: Capsule())
                    .foregroundStyle(.white)
            }
            Spacer()
        }
    }

    // MARK: - 扫描后顶部紧凑仪表盘与三模式切换器
    private var activeWorkspaceHeader: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(ScanScope.allCases) { scope in
                        Button {
                            vm.selectedScope = scope
                            Task { await vm.requestAccessAndScan() }
                        } label: {
                            HStack {
                                Text("重新扫描 · \(scope.title)")
                                if vm.selectedScope == scope {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                        Text(vm.selectedScope.title)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.10), in: Capsule())
                    .foregroundStyle(.white)
                }
                .disabled(vm.isScanning)

                if vm.protectedFavoritesCount > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "heart.fill")
                            .foregroundStyle(.pink)
                        Text("已护航 \(vm.protectedFavoritesCount) 张收藏")
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.pink.opacity(0.15), in: Capsule())
                    .foregroundStyle(.pink)
                }

                Spacer()

                if vm.isScanning {
                    Button {
                        vm.stopScanning()
                    } label: {
                        HStack(spacing: 4) {
                            ProgressView().tint(.white).scaleEffect(0.65)
                            Text("停止(\(Int(vm.scanProgress * 100))%)")
                        }
                        .font(.caption.bold())
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Theme.deleteCoral, in: Capsule())
                        .foregroundStyle(.white)
                    }
                } else {
                    Text("已扫 \(vm.photos.count) 张")
                        .font(.caption.bold())
                        .foregroundStyle(.white.opacity(0.6))
                }
            }

            if let msg = vm.lastDeletedSummary {
                HStack(spacing: 6) {
                    Text(msg)
                        .font(.caption.bold())
                        .foregroundStyle(Theme.keepGreen)
                    Spacer()
                    Button {
                        vm.lastDeletedSummary = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.white.opacity(0.4))
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Theme.keepGreen.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            }

            // 三大核心视图切换：网格批选 / 滑卡精筛 / 连拍择优
            HStack(spacing: 6) {
                ForEach(ReviewMode.allCases, id: \.self) { mode in
                    let active = reviewMode == mode
                    Button {
                        reviewMode = mode
                        Haptics.light()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: mode.icon)
                                .font(.system(size: 11, weight: .bold))
                            Text(mode.rawValue)
                                .font(.caption.bold())
                            if mode == .burst && !vm.clusters.isEmpty {
                                Text("\(vm.clusters.count)组")
                                    .font(.system(size: 10, weight: .heavy))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(active ? .black.opacity(0.22) : Theme.cyan.opacity(0.22), in: Capsule())
                                    .foregroundStyle(active ? .white : Theme.cyan)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(
                            active ? AnyShapeStyle(Theme.primaryGradient) : AnyShapeStyle(Color.clear),
                            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                        )
                        .foregroundStyle(active ? .white : .white.opacity(0.68))
                    }
                }
            }
            .padding(4)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    // MARK: - 分类胶囊筛选栏
    private var filterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(CullFilter.allCases) { f in
                    let active = vm.selectedFilter == f
                    let count = vm.photos(for: f).count
                    Button {
                        vm.selectedFilter = f
                        swipeIndex = 0
                        Haptics.light()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: f.symbol)
                                .font(.system(size: 10, weight: .bold))
                            Text("\(f.rawValue) \(count)")
                                .font(.caption.bold())
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(
                            active
                                ? (f == .selectedToDelete ? Theme.deleteCoral : Theme.cyan)
                                : Color.white.opacity(0.07),
                            in: Capsule()
                        )
                        .foregroundStyle(active ? (f == .selectedToDelete ? .white : .black) : .white.opacity(0.85))
                    }
                }
            }
        }
    }

    // MARK: - 当前分类快捷全选 + 点击交互习惯切换栏
    private var selectionActionBar: some View {
        let total = vm.filteredPhotos.count
        let selected = vm.selectedCountInCurrentFilter
        let allSelected = total > 0 && selected == total
        return HStack(spacing: 8) {
            Button {
                vm.gridTapOpensZoom.toggle()
                Haptics.light()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: vm.gridTapOpensZoom ? "arrow.up.left.and.arrow.down.right" : "hand.tap.fill")
                    Text(vm.gridTapOpensZoom ? "点图放大" : "点图直选")
                }
                .font(.system(size: 11, weight: .bold))
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color.white.opacity(0.09), in: Capsule())
                .foregroundStyle(Theme.cyan)
            }

            Text("已勾 \(selected)/\(total)")
                .font(.caption.bold().monospacedDigit())
                .foregroundStyle(.white.opacity(0.65))

            Spacer()

            if selected > 0 && !allSelected {
                Button("取消本类") {
                    vm.deselectAllInCurrentFilter()
                }
                .font(.caption.bold())
                .foregroundStyle(.white.opacity(0.65))
            }

            Button {
                if allSelected {
                    vm.deselectAllInCurrentFilter()
                } else {
                    vm.selectAllInCurrentFilter()
                }
            } label: {
                Label(
                    allSelected ? "取消全选" : "全选本类",
                    systemImage: allSelected ? "xmark.circle" : "checkmark.circle.fill"
                )
                .font(.caption.bold())
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(
                    allSelected ? Color.white.opacity(0.14) : Theme.cyan.opacity(0.20),
                    in: Capsule()
                )
                .foregroundStyle(allSelected ? .white : Theme.cyan)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - 批量网格视图（支持点图放大或点图直选，右上角大热区勾选，右下角放大镜）
    private var gridGalleryView: some View {
        Group {
            if vm.filteredPhotos.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(Theme.keepGreen)
                    Text("「\(vm.selectedFilter.rawValue)」分类下暂无照片")
                        .font(.subheadline.bold())
                        .foregroundStyle(.white.opacity(0.8))
                    Text("您可以切换上方其他分类标签继续查看")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.5))
                    Spacer()
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 9) {
                        ForEach(vm.filteredPhotos) { item in
                            gridTile(for: item)
                        }
                    }
                    .padding(.bottom, 98)
                }
            }
        }
    }

    private func gridTile(for item: AnalyzedPhoto) -> some View {
        ZStack {
            AssetThumbnailView(asset: item.asset, size: CGSize(width: 260, height: 260))
                .frame(height: 122)
                .frame(maxWidth: .infinity)
                .clipped()
                .overlay(
                    item.markedForDeletion
                        ? Theme.deleteCoral.opacity(0.22)
                        : Color.clear
                )
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .stroke(
                            item.markedForDeletion
                                ? Theme.deleteCoral
                                : (item.isClusterBest ? Theme.keepGreen : Color.white.opacity(0.08)),
                            lineWidth: item.markedForDeletion || item.isClusterBest ? 2.5 : 1
                        )
                )
                .contentShape(Rectangle())
                .onTapGesture {
                    if vm.gridTapOpensZoom {
                        inspectingPhoto = item
                    } else {
                        vm.toggleMark(photoId: item.id)
                    }
                }

            // 顶部左右角标：左侧收藏保护/连拍最佳，右侧 40x40 大触控区勾选按钮
            VStack {
                HStack(alignment: .top) {
                    if item.isFavorite {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(5)
                            .background(Color.pink.opacity(0.9), in: Circle())
                            .padding(6)
                    } else if item.isClusterBest {
                        Text("👑最佳")
                            .font(.system(size: 9.5, weight: .heavy))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Theme.keepGreen, in: Capsule())
                            .foregroundStyle(.black)
                            .padding(6)
                    } else {
                        Spacer().frame(width: 1)
                    }

                    Spacer()

                    Button {
                        vm.toggleMark(photoId: item.id)
                    } label: {
                        Image(systemName: item.markedForDeletion ? "trash.circle.fill" : "checkmark.circle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(item.markedForDeletion ? Theme.deleteCoral : Theme.keepGreen)
                            .background(Circle().fill(.black.opacity(0.68)).padding(2))
                            .frame(width: 38, height: 38)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                // 底部问题标签 + 放大镜高清查验按钮
                HStack(spacing: 4) {
                    if let firstTag = item.tags.first {
                        Text(firstTag.rawValue)
                            .font(.system(size: 9.5, weight: .bold))
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(firstTag.tint.opacity(0.92), in: Capsule())
                            .foregroundStyle(.black)
                    } else {
                        Text("清晰 \(Int(item.metrics.sharpness))")
                            .font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(.black.opacity(0.65), in: Capsule())
                            .foregroundStyle(.white)
                    }

                    Spacer(minLength: 2)

                    Button {
                        Haptics.light()
                        inspectingPhoto = item
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(.black.opacity(0.68), in: Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 5)
            }
        }
        .frame(height: 122)
    }

    // MARK: - 左滑右滑精筛模式（带动态印章、一键撤回上一张、高清放大）
    private var swipeDeckView: some View {
        let list = vm.filteredPhotos
        return VStack(spacing: 12) {
            if list.isEmpty || swipeIndex >= list.count {
                Spacer()
                Image(systemName: "sparkles")
                    .font(.system(size: 46))
                    .foregroundStyle(Theme.cyan)
                Text(list.isEmpty ? "当前分类没有待审阅照片" : "本组 \(list.count) 张照片已全部精筛完毕！")
                    .font(.headline)
                    .foregroundStyle(.white)

                HStack(spacing: 12) {
                    if !vm.swipeHistory.isEmpty {
                        Button {
                            if let prev = vm.popLastSwipe() {
                                swipeIndex = min(prev, max(0, list.count - 1))
                            }
                        } label: {
                            Label("撤回上一张", systemImage: "arrow.uturn.backward")
                                .font(.subheadline.bold())
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .background(Color.white.opacity(0.12), in: Capsule())
                                .foregroundStyle(.white)
                        }
                    }
                    if !list.isEmpty {
                        Button {
                            swipeIndex = 0
                        } label: {
                            Label("从头再看一遍", systemImage: "arrow.counterclockwise")
                                .font(.subheadline.bold())
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .background(Theme.primaryGradient, in: Capsule())
                                .foregroundStyle(.white)
                        }
                    }
                }
                Spacer()
            } else {
                let item = list[swipeIndex]

                // 顶部进度条与「撤回上一张」按钮
                HStack {
                    Text("第 \(swipeIndex + 1) / \(list.count) 张 · 左滑待删 / 右滑保留")
                        .font(.caption.bold())
                        .foregroundStyle(.white.opacity(0.7))
                    Spacer()
                    Button {
                        if let prev = vm.popLastSwipe() {
                            swipeIndex = min(prev, list.count - 1)
                        }
                    } label: {
                        Label("上一张", systemImage: "arrow.uturn.backward")
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.white.opacity(vm.swipeHistory.isEmpty ? 0.04 : 0.14), in: Capsule())
                            .foregroundStyle(vm.swipeHistory.isEmpty ? .white.opacity(0.3) : Theme.cyan)
                    }
                    .disabled(vm.swipeHistory.isEmpty)
                }

                ZStack {
                    AssetThumbnailView(asset: item.asset, size: CGSize(width: 960, height: 960))
                        .frame(maxWidth: .infinity, maxHeight: 370)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .stroke(Color.white.opacity(0.15), lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.45), radius: 14, y: 8)

                    // 拖动实时动态印章
                    if dragOffset.width < -25 {
                        Text("🗑️ 移入待删")
                            .font(.title2.weight(.heavy))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(Theme.deleteCoral.opacity(0.92), in: RoundedRectangle(cornerRadius: 12))
                            .foregroundStyle(.white)
                            .rotationEffect(.degrees(12))
                            .opacity(min(1.0, Double(-dragOffset.width) / 95.0))
                    } else if dragOffset.width > 25 {
                        Text("💚 留作珍藏")
                            .font(.title2.weight(.heavy))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(Theme.keepGreen.opacity(0.92), in: RoundedRectangle(cornerRadius: 12))
                            .foregroundStyle(.black)
                            .rotationEffect(.degrees(-12))
                            .opacity(min(1.0, Double(dragOffset.width) / 95.0))
                    }

                    // 顶部高清放大与当前状态角标
                    VStack {
                        HStack {
                            Label(
                                item.markedForDeletion ? "当前：待删" : "当前：保留",
                                systemImage: item.markedForDeletion ? "trash.fill" : "checkmark.seal.fill"
                            )
                            .font(.caption.bold())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.black.opacity(0.68), in: Capsule())
                            .foregroundStyle(item.markedForDeletion ? Theme.deleteCoral : Theme.keepGreen)

                            Spacer()

                            Button {
                                inspectingPhoto = item
                            } label: {
                                Label("高清放大", systemImage: "plus.magnifyingglass")
                                    .font(.caption.bold())
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(.black.opacity(0.68), in: Capsule())
                                    .foregroundStyle(.white)
                            }
                        }
                        .padding(12)

                        Spacer()

                        // 底部人性化诊断说明卡
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                if item.isFavorite {
                                    Label("系统收藏", systemImage: "heart.fill")
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color.pink, in: Capsule())
                                        .foregroundStyle(.white)
                                }
                                ForEach(Array(item.tags), id: \.self) { t in
                                    Label(t.rawValue, systemImage: t.symbol)
                                        .font(.caption2.bold())
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(t.tint, in: Capsule())
                                        .foregroundStyle(.black)
                                }
                            }
                            Text(item.humanDiagnosis)
                                .font(.caption.bold())
                                .foregroundStyle(.white)
                            Text("\(item.formattedDate) · \(item.resolutionText) · \(PhotoCullViewModel.formatBytes(item.fileSizeBytes))")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.72))
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            LinearGradient(
                                colors: [.clear, .black.opacity(0.82), .black.opacity(0.92)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                }
                .frame(maxHeight: 370)
                .offset(x: dragOffset.width, y: dragOffset.height * 0.12)
                .rotationEffect(.degrees(Double(dragOffset.width / 22)))
                .gesture(
                    DragGesture()
                        .onChanged { v in dragOffset = v.translation }
                        .onEnded { v in
                            if v.translation.width < -85 {
                                vm.recordSwipeDecision(photo: item, delete: true, currentIndex: swipeIndex)
                                swipeIndex += 1
                            } else if v.translation.width > 85 {
                                vm.recordSwipeDecision(photo: item, delete: false, currentIndex: swipeIndex)
                                swipeIndex += 1
                            }
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.76)) {
                                dragOffset = .zero
                            }
                        }
                )

                HStack(spacing: 18) {
                    Button {
                        vm.recordSwipeDecision(photo: item, delete: true, currentIndex: swipeIndex)
                        swipeIndex += 1
                    } label: {
                        Label("标为待删", systemImage: "trash.fill")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(Theme.dangerGradient, in: Capsule())
                            .foregroundStyle(.white)
                    }

                    Button {
                        vm.recordSwipeDecision(photo: item, delete: false, currentIndex: swipeIndex)
                        swipeIndex += 1
                    } label: {
                        Label("保留成片", systemImage: "heart.fill")
                            .font(.subheadline.bold())
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(Theme.keepGreen, in: Capsule())
                            .foregroundStyle(.black)
                    }
                }
                Spacer(minLength: 82)
            }
        }
    }

    // MARK: - 底部悬浮清理胶囊栏
    private var floatingDeleteBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.caption.bold())
                    Text("待清理 \(vm.markedPhotos.count) 张 · 释放 \(PhotoCullViewModel.formatBytes(vm.estimatedSavedBytes))")
                        .font(.subheadline.bold())
                }
                .foregroundStyle(.white)

                Text("点击先按分类核对缩略图清单，安全移入「最近删除」")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.86))
            }

            Spacer(minLength: 4)

            Button {
                Haptics.medium()
                showDeleteSheet = true
            } label: {
                Text("核对并清理")
                    .font(.subheadline.bold())
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.white, in: Capsule())
                    .foregroundStyle(Theme.deleteCoral)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Theme.dangerGradient, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: Theme.deleteCoral.opacity(0.45), radius: 14, y: 6)
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }
}
