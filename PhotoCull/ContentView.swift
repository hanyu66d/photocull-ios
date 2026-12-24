import SwiftUI

struct ContentView: View {
    @EnvironmentObject var vm: PhotoCullViewModel
    @State private var reviewMode: ReviewMode = .grid
    @State private var swipeIndex: Int = 0
    @State private var dragOffset: CGSize = .zero

    enum ReviewMode: String, CaseIterable {
        case grid = "批量网格"
        case swipe = "左滑右滑精筛"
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

                VStack(spacing: 12) {
                    headerCard
                    filterStrip

                    if vm.isScanning {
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

                if !vm.markedPhotos.isEmpty && !vm.isScanning {
                    floatingDeleteBar
                }
            }
            .navigationTitle("废片秒清 · PhotoCull")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Picker("模式", selection: $reviewMode) {
                        ForEach(ReviewMode.allCases, id: \.self) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 170)
                }
            }
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("iPhone 端侧 AI 相册瘦身")
                        .font(.headline.bold())
                        .foregroundStyle(.white)
                    Text(vm.scanStatusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    Task { await vm.requestAccessAndScan(limit: 200) }
                } label: {
                    Label(vm.photos.isEmpty ? "开始扫描" : "重新扫描", systemImage: "sparkles")
                        .font(.subheadline.bold())
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color.blue.gradient, in: Capsule())
                        .foregroundStyle(.white)
                }
                .disabled(vm.isScanning)
            }

            if let msg = vm.lastDeletedSummary {
                Text(msg)
                    .font(.caption.bold())
                    .foregroundStyle(.green)
            }
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private var filterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(CullFilter.allCases) { f in
                    let active = vm.selectedFilter == f
                    Button {
                        vm.selectedFilter = f
                        swipeIndex = 0
                    } label: {
                        Text(f.rawValue)
                            .font(.caption.bold())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(active ? Color.orange : Color.white.opacity(0.08), in: Capsule())
                            .foregroundStyle(active ? .black : .white)
                    }
                }
            }
        }
    }

    private var scanningView: some View {
        VStack(spacing: 16) {
            Spacer()
            ProgressView(value: vm.scanProgress)
                .tint(.orange)
                .scaleEffect(1.1)
                .padding(.horizontal, 36)
            Text(String(format: "离线神经网络分析中 %.0f%%", vm.scanProgress * 100))
                .font(.headline)
            Text("照片全程不离机，仅在 iPhone 本地进行模糊、闭眼与相似连拍计算")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
    }

    private var emptyStartView: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "photo.stack.fill")
                .font(.system(size: 56))
                .foregroundStyle(.orange.gradient)
            Text("一键找出相册里的废片与连拍重复")
                .font(.title3.bold())
            Text("支持自动识别：模糊虚焦 · 严重过暗/过曝 · 人像闭眼 · 相似连拍择优 · 手机截图\n所有删除仅移入系统「最近删除」，30 天内随时反悔")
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
                        Image(uiImage: item.thumbnail)
                            .resizable()
                            .scaledToFill()
                            .frame(height: 118)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(item.markedForDeletion ? Color.red : (item.isClusterBest ? Color.green : Color.clear), lineWidth: 2.5)
                            )

                        // Selection check badge
                        Image(systemName: item.markedForDeletion ? "trash.circle.fill" : "checkmark.circle.fill")
                            .font(.title3)
                            .foregroundStyle(item.markedForDeletion ? .red : .green)
                            .background(Circle().fill(.black.opacity(0.65)))
                            .padding(6)

                        // Bottom issue / best tag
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
            .padding(.bottom, 86)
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
                Text("第 \(swipeIndex + 1) / \(list.count) 张 · 左滑标记删除 / 右滑保留")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)

                ZStack(alignment: .bottomLeading) {
                    Image(uiImage: item.thumbnail)
                        .resizable()
                        .scaledToFill()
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
                Spacer(minLength: 70)
            }
        }
    }

    private var floatingDeleteBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("已勾选 \(vm.markedPhotos.count) 张废片")
                    .font(.subheadline.bold())
                Text("预计释放 \(PhotoCullViewModel.formatBytes(vm.estimatedSavedBytes)) · 移入最近删除")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.85))
            }
            Spacer()
            Button {
                Task { await vm.deleteMarkedPhotos() }
            } label: {
                Text("一键清理")
                    .font(.subheadline.bold())
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(.white, in: Capsule())
                    .foregroundStyle(.red)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(Color.red.gradient, in: RoundedRectangle(cornerRadius: 18))
        .shadow(color: .red.opacity(0.4), radius: 12, y: 6)
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }
}
