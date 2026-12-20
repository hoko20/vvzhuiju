import SwiftUI

struct HomeView: View {
    @ObservedObject private var registry = SourceRegistry.shared
    @ObservedObject private var history = HistoryStore.shared
    @EnvironmentObject private var settings: AppSettings

    @State private var path = NavigationPath()
    @State private var category: SourceCategory?
    @State private var items: [Drama] = []
    @State private var page = 1
    @State private var loading = false
    @State private var loadingMore = false
    @State private var error: String?
    @State private var showSearch = false

    private var source: (any VideoSource)? { registry.current }

    private var loadKey: String {
        "\(registry.currentID)|\(category?.id ?? "-")"
    }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                AppColor.bg.ignoresSafeArea()
                VStack(spacing: 0) {
                    header
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14, pinnedViews: []) {
                            categoryBar
                            if page == 1 && !history.items.isEmpty && error == nil && !loading {
                                recentStrip
                            }
                            content
                        }
                        .padding(.bottom, 24)
                    }
                    .refreshable { await reload() }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Drama.self) { drama in
                DetailView(drama: drama)
            }
            .sheet(isPresented: $showSearch) {
                SearchView()
                    .environmentObject(settings)
            }
            .task {
                if registry.sources.isEmpty {
                    loading = true
                    await registry.refresh()
                    loading = false
                } else {
                    Task { await registry.refresh() }
                }
                await registry.loadCustomCategories()
                resetCategoryIfNeeded()
                if items.isEmpty { await reload() }
            }
            .onChange(of: registry.categoriesVersion) { _, _ in
                resetCategoryIfNeeded()
                Task { await reload() }
            }
            .onChange(of: registry.currentID) { _, _ in
                category = registry.current?.categories.first
                items = []
                page = 1
                error = nil
                Task { await reload() }
            }
        }
    }

    // MARK: - 头部

    private var header: some View {
        HStack(spacing: 8) {
            Text("追剧")
                .font(.system(size: 26, weight: .heavy))
                .foregroundStyle(AppColor.text)
            Text(AppInfo.version)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(AppColor.sub)
                .padding(.top, 6)
            Spacer()
            sourceMenu
            Button {
                showSearch = true
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(AppColor.text)
                    .frame(width: 36, height: 36)
                    .glassChip()
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 8)
    }

    private var sourceMenu: some View {
        Menu {
            ForEach(registry.sections) { section in
                Section(header: Text(section.id)) {
                    ForEach(section.sources) { item in
                        Button {
                            registry.select(item.id)
                        } label: {
                            if item.id == registry.currentID {
                                Label(item.source.name, systemImage: "checkmark")
                            } else {
                                Text(item.source.name)
                            }
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(source?.name ?? "选择源")
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
            }
            .foregroundStyle(AppColor.text)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .glassChip()
        }
    }

    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(source?.categories ?? []) { c in
                    ChipButton(title: c.name, selected: category?.id == c.id) {
                        category = c
                        items = []
                        page = 1
                        error = nil
                        Task { await reload() }
                    }
                }
                if (source?.categories.isEmpty ?? true) {
                    Text(registry.isRefreshing ? "正在获取源配置…" : "这个源没有分类")
                        .font(.footnote)
                        .foregroundStyle(AppColor.sub)
                        .padding(.vertical, 6)
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.bottom, 4)
    }

    private var recentStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: "继续观看")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(history.items.prefix(10)) { entry in
                        Button {
                            path.append(entry.drama)
                        } label: {
                            HStack(spacing: 8) {
                                RemoteImage(url: entry.drama.pic)
                                    .frame(width: 42, height: 60)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(entry.drama.name)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(AppColor.text)
                                        .lineLimit(1)
                                    Text(entry.episodeLabel)
                                        .font(.system(size: 10))
                                        .foregroundStyle(AppColor.sub)
                                    ProgressView(value: entry.progress)
                                        .tint(AppColor.accent)
                                        .frame(width: 96)
                                }
                            }
                            .padding(8)
                            .background(AppColor.card, in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if loading && items.isEmpty {
            LazyVGrid(columns: gridColumns, spacing: 14) {
                ForEach(0..<6, id: \.self) { _ in
                    PosterSkeleton().aspectRatio(2.0 / 3.0, contentMode: .fit)
                }
            }
            .padding(.horizontal, 16)
        } else if let error, items.isEmpty {
            ErrorBox(message: error) {
                Task { await reload() }
            }
        } else if items.isEmpty {
            EmptyHint(text: registry.sources.isEmpty ? "还没有数据源，去「我的 → 数据源」刷新或添加" : "这个分类暂时没有内容",
                      icon: "film")
        } else {
            LazyVGrid(columns: gridColumns, spacing: 14) {
                ForEach(items) { drama in
                    PosterCard(drama: drama) {
                        path.append(drama)
                    }
                    .onAppear {
                        if drama.id == items.last?.id { Task { await loadMore() } }
                    }
                }
            }
            .padding(.horizontal, 16)

            if loadingMore {
                LoadingHint(text: "正在加载更多…")
            }
        }
    }

    private var gridColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 108, maximum: 150), spacing: 12, alignment: .top)]
    }

    // MARK: - 数据

    private func resetCategoryIfNeeded() {
        let current = category?.id
        if current == nil || !(source?.categories.contains(where: { $0.id == current }) ?? false) {
            category = source?.categories.first
        }
    }

    private func reload() async {
        guard let source, !loading else { return }
        loading = true
        error = nil
        page = 1
        defer { loading = false }
        do {
            let cid = category?.id ?? ""
            let list = try await source.list(categoryId: cid, page: 1)
            items = list
            if list.isEmpty && !(source.categories.isEmpty) {
                error = nil
            }
        } catch {
            self.error = error.localizedDescription
            if items.isEmpty { items = [] }
        }
    }

    private func loadMore() async {
        guard let source, !loading, !loadingMore else { return }
        loadingMore = true
        let next = page + 1
        defer { loadingMore = false }
        do {
            let list = try await source.list(categoryId: category?.id ?? "", page: next)
            if list.isEmpty { return }
            let existing = Set(items.map(\.id))
            items.append(contentsOf: list.filter { !existing.contains($0.id) })
            page = next
        } catch {
            // 翻页失败不打断当前内容
        }
    }
}