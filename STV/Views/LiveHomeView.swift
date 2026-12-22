import SwiftUI

/// 直播 Tab：把 `type: "live"` 的插件（含导入的 M3U 频道表）集中在一页里。
///
/// 设计目标：一屏看清「有哪些频道」，点一下就播。
/// - 顶部：来源胶囊（装多个直播源时才出现）+ 分类胶囊（央卫视 / 地方台 / …）
/// - 列表：台标 + 频道名 + 分组，每行整行可点，直接在播放器里起播
/// - 空态：没装直播源时给导入入口，而不是一片空白
struct LiveHomeView: View {
    @ObservedObject private var gate = SourceGate.shared
    @ObservedObject private var store = PluginStore.shared

    @State private var sourceID: String = ""
    @State private var categories: [SiteCategory] = []
    @State private var categoryID: String = ""
    @State private var items: [HGSeries] = []
    @State private var page = 1
    @State private var hasMore = false
    @State private var loading = true
    @State private var loadingMore = false
    @State private var error: String?
    @State private var query = ""
    @State private var searching = false
    @State private var searchTask: Task<Void, Never>?
    @State private var bootGeneration = 0

    /// 只认直播源：live 插件（含 M3U 导入的频道表）。
    private var sources: [DramaSource] {
        Sites.live.filter { !$0.isAdult || gate.unlocked }
    }
    private var source: DramaSource? {
        sources.first { $0.rawValue == sourceID } ?? sources.first
    }
    private var currentCategory: SiteCategory? {
        categories.first { $0.id == categoryID } ?? categories.first
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if !sources.isEmpty {
                chipRows
            }
            Divider().opacity(0.35)
            content
        }
        .background(STVTheme.bg.ignoresSafeArea())
        .task(id: sourceKey) { await bootstrap(force: false) }
        .onDisappear { searchTask?.cancel() }
    }

    private var sourceKey: String {
        "\(source?.rawValue ?? "")#\(gate.revision)#\(store.plugins.count)"
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("直播")
                    .font(.system(size: 28, weight: .heavy))
                    .foregroundStyle(STVTheme.text)
                Text(subtitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(STVTheme.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if !sources.isEmpty {
                Button {
                    withAnimation(DS.select) { searching.toggle() }
                    if !searching { clearSearch() }
                } label: {
                    Image(systemName: searching ? "xmark" : "magnifyingglass")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(STVTheme.text)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(STVTheme.glass))
                }
                .buttonStyle(PressScale())
                .accessibilityLabel(searching ? "关闭搜索" : "搜索频道")

                Button {
                    Task { await bootstrap(force: true) }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(STVTheme.text)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(STVTheme.glass))
                }
                .buttonStyle(PressScale())
                .accessibilityLabel("刷新")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }

    private var subtitle: String {
        if let e = error, items.isEmpty { return e }
        if searching { return "搜索频道" }
        if sources.isEmpty { return "还没有直播源" }
        let name = source?.label ?? ""
        if items.isEmpty { return name }
        return hasMore ? "\(name) · 已载入 \(items.count) 个频道" : "\(name) · \(items.count) 个频道"
    }

    // MARK: - Chips

    private var chipRows: some View {
        VStack(spacing: 8) {
            if searching {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(STVTheme.tertiary)
                    TextField("搜频道，例如 CCTV / 凤凰", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .font(.system(size: 15))
                        .foregroundStyle(STVTheme.text)
                        .onSubmit { runSearch(query) }
                    if !query.isEmpty {
                        Button { query = ""; clearSearch() } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(STVTheme.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 38)
                .background(Capsule().fill(STVTheme.glass))
                .padding(.horizontal, 16)
            } else {
                if sources.count > 1 {
                    chips(items: sources.map { Chip(id: $0.rawValue, title: $0.label) }, selection: source?.rawValue ?? "") { key in
                        sourceID = key
                        categoryID = ""
                        categories = []
                        items = []
                    }
                }
                if categories.count > 1 {
                    chips(items: categories.map { Chip(id: $0.id, title: $0.title) }, selection: currentCategory?.id ?? "") { key in
                        categoryID = key
                        Task { await load(reset: true) }
                    }
                }
            }
        }
        .padding(.bottom, 8)
    }

    private struct Chip: Identifiable { let id: String; let title: String }

    private func chips(items: [Chip], selection: String, tap: @escaping (String) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(items) { chip in
                    let on = chip.id == selection
                    Button { tap(chip.id) } label: {
                        Text(chip.title)
                            .font(.system(size: 13, weight: on ? .semibold : .medium))
                            .foregroundStyle(on ? STVTheme.onAccent : STVTheme.text)
                            .padding(.horizontal, 13)
                            .frame(height: 30)
                            .background(Capsule().fill(on ? STVTheme.accent : STVTheme.glass))
                    }
                    .buttonStyle(PressScale(scale: 0.96))
                }
            }
            .padding(.horizontal, 16)
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if sources.isEmpty {
            emptySources
        } else if loading {
            VStack(spacing: 10) {
                ForEach(0..<8, id: \.self) { _ in rowPlaceholder }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            Spacer(minLength: 0)
        } else if items.isEmpty, let e = error {
            DSEmptyState("频道没加载出来", systemImage: "antenna.radiowaves.left.and.right.slash", message: e, actionTitle: "重试") {
                Task { await load(reset: true) }
            }
            .padding(.top, 50)
            Spacer(minLength: 0)
        } else if items.isEmpty {
            DSEmptyState(
                searching ? "没搜到这个频道" : "这个分类下暂时没有频道",
                systemImage: "tv.slash",
                message: searching ? "换个关键词试试，例如「新闻」「CCTV」「凤凰」。" : "换一个分类，或点右上角刷新。"
            )
            .padding(.top, 50)
            Spacer(minLength: 0)
        } else {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(items) { s in
                        Button {
                            // 记住这一台：播放器只拿到 series，靠 LiveHooks 记住的频道把它选中，
                            // 然后就能在播放器里用「频道」直接换台，不用退回列表。
                            LiveHooks.remember(
                                HGEpisode(ep: 1, vid: s.seriesId, duration: 0, title: s.title, page: s.subtitle ?? ""),
                                in: s
                            )
                            Router.push(.play(s, nil))
                        } label: {
                            LiveChannelRow(series: s)
                        }
                        .buttonStyle(PressScale(scale: 0.985))
                        .onAppear {
                            if s.id == items.last?.id, hasMore, !loadingMore {
                                Task { await load(reset: false) }
                            }
                        }
                    }
                    if loadingMore {
                        DSSpinner(size: 20, tint: STVTheme.tertiary)
                            .padding(.vertical, 18)
                    } else if !hasMore && items.count > 20 {
                        Text("共 \(items.count) 个频道")
                            .dsFont(12, relativeTo: .caption)
                            .foregroundStyle(STVTheme.tertiary)
                            .padding(.vertical, 18)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 24)
            }
            .scrollDismissesKeyboard(.immediately)
        }
    }

    private var rowPlaceholder: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 13, style: .continuous).fill(STVTheme.glass).frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 7) {
                RoundedRectangle(cornerRadius: 4).fill(STVTheme.glass).frame(width: 120, height: 12)
                RoundedRectangle(cornerRadius: 4).fill(STVTheme.glass).frame(width: 64, height: 10)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(STVTheme.card))
        .redacted(reason: .placeholder)
    }

    private var emptySources: some View {
        VStack(spacing: 14) {
            DSEmptyState(
                "还没有直播源",
                systemImage: "tv",
                message: "导入一份 M3U 频道表，或安装 type 为 live 的插件，频道就会出现在这里；首页不再显示直播内容。"
            )
            NavigationLink(value: Route.plugins) {
                PillButtonLabel(title: "前往「插件管理」导入 .m3u")
            }
            NavigationLink(value: Route.sources) {
                PillButtonLabel(title: "检查直播源是否已启用")
            }
        }
        .padding(.top, 40)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Data

    private func bootstrap(force: Bool) async {
        guard let source else { return }
        guard force || items.isEmpty else { return }
        bootGeneration += 1
        let gen = bootGeneration
        loading = true
        error = nil
        defer { if gen == bootGeneration { loading = false } }

        guard let provider = Sites.provider(source) else {
            error = "这个源不支持直播"
            return
        }
        // 先打一次 home：插件会把分类缓存下来，之后再读 `categories` 才是完整的。
        let home = SiteCategory(id: JSVideoProvider.homeID, title: "全部", path: JSVideoProvider.homeID)
        do {
            let first = try await provider.list(home, page: 1)
            guard gen == bootGeneration else { return }
            categories = provider.categories
            let real = provider.categories.filter { $0.id != JSVideoProvider.homeID }
            categoryID = real.first?.id ?? home.id
            if let picked = categories.first(where: { $0.id == categoryID }), picked.id != home.id {
                items = try await provider.list(picked, page: 1).items
            } else {
                items = first.items
            }
            page = 1
            hasMore = false
        } catch {
            guard gen == bootGeneration else { return }
            self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func load(reset: Bool) async {
        guard let source, let provider = Sites.provider(source), let cat = currentCategory else { return }
        if reset {
            page = 1
            items = []
        }
        if searching, !query.trimmingCharacters(in: .whitespaces).isEmpty {
            runSearch(query)
            return
        }
        let next = reset ? 1 : page + 1
        if reset { loading = true } else { loadingMore = true }
        error = nil
        do {
            let p = try await provider.list(cat, page: next)
            if reset {
                items = p.items
            } else {
                let seen = Set(items.map(\.id))
                items += p.items.filter { !seen.contains($0.id) }
            }
            page = next
            hasMore = p.hasMore
        } catch {
            if reset, items.isEmpty {
                self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            hasMore = false
        }
        loading = false
        loadingMore = false
    }

    private func runSearch(_ raw: String) {
        let q = raw.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, let source, let provider = Sites.provider(source) else { return }
        searchTask?.cancel()
        searching = true
        loading = true
        error = nil
        searchTask = Task {
            do {
                let p = try await provider.search(q, page: 1)
                guard !Task.isCancelled else { return }
                items = p.items
                hasMore = false
                page = 1
            } catch {
                guard !Task.isCancelled else { return }
                items = []
                self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            loading = false
        }
    }

    private func clearSearch() {
        searchTask?.cancel()
        searching = false
        query = ""
        Task { await load(reset: true) }
    }
}

/// 一行频道：台标 + 名字 + 分组，右边一个播放键。
struct LiveChannelRow: View {
    let series: HGSeries

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous).fill(STVTheme.glass)
                Image(systemName: "tv")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(STVTheme.tertiary)
                CoverView(url: series.cover, corner: 13, maxPixelSize: CoverPixels.thumb)
                    .frame(width: 52, height: 52)
            }
            .frame(width: 52, height: 52)

            VStack(alignment: .leading, spacing: 3) {
                Text(series.title)
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(STVTheme.text)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Circle().fill(DSTone.danger).frame(width: 5, height: 5)
                    Text(series.subtitle?.isEmpty == false ? series.subtitle! : "直播")
                        .font(.system(size: 12))
                        .foregroundStyle(STVTheme.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 6)

            Image(systemName: "play.circle.fill")
                .font(.system(size: 24))
                .foregroundStyle(STVTheme.accent)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(STVTheme.card))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(STVTheme.cardBorder, lineWidth: 0.5)
        )
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(series.title)，\(series.subtitle ?? "直播")")
    }
}