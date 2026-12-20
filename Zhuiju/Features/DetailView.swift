import SwiftUI

enum ProbeResult: Equatable {
    case ok(Int)
    case unknown
    case bad(String)
}

struct PlayRequest: Identifiable {
    let id = UUID()
    var sourceID: String
    var drama: Drama
    var detail: DramaDetail
    var lineID: String
    var episodeIndex: Int
}

struct DetailView: View {
    let drama: Drama

    @ObservedObject private var registry = SourceRegistry.shared
    @ObservedObject private var favorites = FavoritesStore.shared
    @ObservedObject private var history = HistoryStore.shared
    @EnvironmentObject private var settings: AppSettings

    @State private var detail: DramaDetail?
    @State private var loading = true
    @State private var error: String?
    @State private var selectedLine: String = ""
    @State private var probes: [String: ProbeResult] = [:]
    @State private var showIntro = false
    @State private var play: PlayRequest?
    @State private var switchDrama: Drama?
    @State private var toast: String?

    private var source: (any VideoSource)? {
        registry.source(id: drama.sourceId) ?? registry.current
    }

    private var currentDrama: Drama {
        guard let detail else { return drama }
        return Drama(id: detail.id, name: detail.name.isEmpty ? drama.name : detail.name,
                     area: detail.area, brief: detail.brief, remark: detail.remark,
                     year: detail.year, clazz: "", stars: detail.stars,
                     pic: detail.pic.isEmpty ? drama.pic : detail.pic,
                     sourceId: drama.sourceId)
    }

    private var lines: [SourceLine] { detail?.lines ?? [] }
    private var line: SourceLine? {
        lines.first { $0.id == selectedLine } ?? lines.first
    }

    var body: some View {
        ZStack {
            AppColor.bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    actionRow
                    if let entry = history.entry(for: currentDrama), entry.position > 5 {
                        continueRow(entry)
                    }
                    lineSection
                    episodeSection
                    introSection
                    creditSection
                    Spacer(minLength: 30)
                }
            }
            if loading {
                ProgressView().tint(AppColor.accent)
            }
            if let error {
                ErrorBox(message: error) { Task { await load() } }
                    .padding(24)
            }
            if let toast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.footnote)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.black.opacity(0.8), in: Capsule())
                        .padding(.bottom, 40)
                }
                .transition(.opacity)
            }
        }
        .navigationTitle(currentDrama.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(.hidden, for: .navigationBar)
        .task { await load() }
        .fullScreenCover(item: $play) { req in
            PlayerView(request: req)
                .environmentObject(settings)
        }
        .sheet(item: $switchDrama) { d in
            NavigationStack { DetailView(drama: d).environmentObject(settings) }
        }
        .onChange(of: toast) { _, value in
            guard value != nil else { return }
            Task {
                try? await Task.sleep(nanoseconds: 1_600_000_000)
                await MainActor.run { withAnimation { toast = nil } }
            }
        }
    }

    // MARK: - 头部

    private var header: some View {
        ZStack(alignment: .bottomLeading) {
            RemoteImage(url: currentDrama.pic)
                .frame(height: 240)
                .clipped()
                .overlay(
                    LinearGradient(colors: [.clear, AppColor.bg.opacity(0.35), AppColor.bg],
                                   startPoint: .top, endPoint: .bottom)
                )
            HStack(alignment: .bottom, spacing: 12) {
                RemoteImage(url: currentDrama.pic)
                    .frame(width: 92, height: 130)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(AppColor.line))
                    .shadow(radius: 12, y: 6)
                VStack(alignment: .leading, spacing: 6) {
                    Text(currentDrama.name)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(AppColor.text)
                        .lineLimit(2)
                    Text(currentDrama.displaySub)
                        .font(.system(size: 11))
                        .foregroundStyle(AppColor.sub)
                    HStack(spacing: 6) {
                        if currentDrama.stars > 0 {
                            Label(String(format: "%.1f", currentDrama.stars), systemImage: "star.fill")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(AppColor.warn)
                        }
                        if let d = detail, !d.tag.isEmpty {
                            Badge(text: d.tag.components(separatedBy: ",").first ?? "")
                        }
                        Badge(text: source?.name ?? "")
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
        }
    }

    private var actionRow: some View {
        HStack(spacing: 10) {
            Button {
                favorites.toggle(currentDrama)
                showToast(favorites.contains(currentDrama) ? "已加入收藏" : "已取消收藏")
            } label: {
                Label(favorites.contains(currentDrama) ? "已收藏" : "收藏",
                      systemImage: favorites.contains(currentDrama) ? "heart.fill" : "heart")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(favorites.contains(currentDrama) ? AppColor.accent : AppColor.text)
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
                    .glassPanel(corner: 14)
            }
            .buttonStyle(.plain)

            Button {
                switchDrama = nil
                Task { await findOtherSource() }
            } label: {
                Label("换个源", systemImage: "arrow.left.arrow.right")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(AppColor.text)
                    .frame(maxWidth: .infinity)
                    .frame(height: 42)
                    .glassPanel(corner: 14)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
    }

    private func continueRow(_ entry: HistoryEntry) -> some View {
        Button {
            openEpisode(entryIndex: entry.videoId)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(AppColor.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("继续观看 · \(entry.episodeLabel)")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(AppColor.text)
                    ProgressView(value: entry.progress)
                        .tint(AppColor.accent)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(AppColor.sub)
            }
            .padding(12)
            .background(AppColor.card, in: RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }

    private var lineSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("播放线路")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AppColor.text)
                Text("\(lines.count) 条")
                    .font(.system(size: 10))
                    .foregroundStyle(AppColor.sub)
                Spacer()
            }
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(lines) { l in
                        Button {
                            selectedLine = l.id
                        } label: {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(probeColor(l.id))
                                    .frame(width: 6, height: 6)
                                Text(l.name)
                                    .font(.system(size: 12, weight: selectedLine == l.id ? .semibold : .regular))
                                    .foregroundStyle(selectedLine == l.id ? .white : AppColor.text)
                                Text(probeText(l.id))
                                    .font(.system(size: 9))
                                    .foregroundStyle(selectedLine == l.id ? .white.opacity(0.8) : AppColor.sub)
                            }
                            .padding(.horizontal, 11)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(selectedLine == l.id ? AppColor.accent : AppColor.card))
                            .overlay(Capsule().strokeBorder(selectedLine == l.id ? .clear : AppColor.line, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private var episodeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("选集")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AppColor.text)
                Text(line?.name ?? "")
                    .font(.system(size: 10))
                    .foregroundStyle(AppColor.sub)
                Spacer()
                Text("共 \(line?.videos.count ?? 0) 集")
                    .font(.system(size: 10))
                    .foregroundStyle(AppColor.sub)
            }
            .padding(.horizontal, 16)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 62, maximum: 90), spacing: 8)], spacing: 8) {
                let episodes = line?.videos ?? []
                ForEach(episodes.indices, id: \.self) { idx in
                    let v = episodes[idx]
                    Button {
                        openEpisode(index: idx)
                    } label: {
                        Text(v.epLabel)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(AppColor.text)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .background(AppColor.card, in: RoundedRectangle(cornerRadius: 9))
                            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(AppColor.line, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button {
                            Task { await enqueueDownload(v) }
                        } label: {
                            Label("下载本集", systemImage: "arrow.down.circle")
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private var introSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("简介").font(.system(size: 15, weight: .semibold))
            let text = (detail?.intro.isEmpty == false) ? (detail?.intro ?? "") : (detail?.brief ?? "")
            Text(text.isEmpty ? "暂无简介" : text)
                .font(.system(size: 12))
                .foregroundStyle(AppColor.sub)
                .lineLimit(showIntro ? nil : 3)
            if text.count > 60 {
                Button(showIntro ? "收起" : "展开") {
                    withAnimation { showIntro.toggle() }
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(AppColor.accent)
            }
        }
        .padding(.horizontal, 16)
    }

    private var creditSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let d = detail?.director, !d.isEmpty {
                creditLine("导演", d)
            }
            if let a = detail?.actor, !a.isEmpty {
                creditLine("主演", a)
            }
        }
        .padding(.horizontal, 16)
    }

    private func creditLine(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(k).font(.system(size: 11)).foregroundStyle(AppColor.sub).frame(width: 32, alignment: .leading)
            Text(v).font(.system(size: 11)).foregroundStyle(AppColor.text.opacity(0.8)).lineLimit(2)
        }
    }

    // MARK: - 行为

    private func load() async {
        guard let source else {
            error = "这个条目来自「\(drama.sourceId)」，该源已不在列表里"
            loading = false
            return
        }
        loading = true
        error = nil
        defer { loading = false }
        do {
            let d = try await source.detail(id: drama.id)
            detail = d
            if selectedLine.isEmpty { selectedLine = d.lines.first?.id ?? "" }
            await probeLines(d, source: source)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func probeLines(_ d: DramaDetail, source: any VideoSource) async {
        let targets = d.lines.filter { !$0.videos.isEmpty }
        for chunk in stride(from: 0, to: targets.count, by: 4).map({ Array(targets[$0..<min($0 + 4, targets.count)]) }) {
            await withTaskGroup(of: (String, ProbeResult).self) { group in
                for l in chunk {
                    group.addTask {
                        let r = await LineProbe.check(source: source, video: l.videos[0], line: l.id)
                        return (l.id, r)
                    }
                }
                for await (id, r) in group {
                    probes[id] = r
                }
            }
        }
    }

    private func openEpisode(index: Int) {
        guard let detail, let line, index < line.videos.count, let source else { return }
        play = PlayRequest(sourceID: source.id, drama: currentDrama, detail: detail,
                           lineID: line.id, episodeIndex: index)
    }

    private func openEpisode(entryIndex videoID: String) {
        guard let detail, let v = detail.videos.first(where: { $0.id == videoID }),
              let line = detail.lines.first(where: { $0.id == v.source }),
              let idx = line.videos.firstIndex(where: { $0.id == v.id }) else {
            openEpisode(index: 0)
            return
        }
        selectedLine = line.id
        openEpisode(index: idx)
    }

    private func findOtherSource() async {
        guard let source else { return }
        let keyword = currentDrama.mainName
        var found: [Drama] = []
        await withTaskGroup(of: [Drama].self) { group in
            for item in registry.sources where item.id != source.id {
                group.addTask {
                    (try? await item.search(keyword: keyword, page: 1)) ?? []
                }
            }
            for await list in group {
                found.append(contentsOf: list.prefix(3))
            }
        }
        if let best = found.first(where: { $0.name.contains(keyword) }) ?? found.first {
            switchDrama = best
        } else {
            showToast("其他源里没有搜到「\(keyword)」")
        }
    }

    private func enqueueDownload(_ video: DramaVideo) async {
        guard let source else { return }
        do {
            let target = try await source.resolve(video)
            let item = DownloadNaming.make(drama: currentDrama, video: video, target: target)
            await MainActor.run {
                DownloadStore.shared.startNew(item)
                showToast("已加入下载：\(video.epLabel)")
            }
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private func lineName(_ id: String) -> String {
        lines.first { $0.id == id }?.name ?? id
    }

    private func probeColor(_ id: String) -> Color {
        switch probes[id] {
        case .ok: return AppColor.ok
        case .bad: return AppColor.bad
        case .unknown: return AppColor.sub.opacity(0.6)
        case nil: return AppColor.sub.opacity(0.3)
        }
    }

    private func probeText(_ id: String) -> String {
        switch probes[id] {
        case .ok(let ms): return "\(ms)ms"
        case .bad: return "不可用"
        case .unknown: return ""
        case nil: return "…"
        }
    }

    private func showToast(_ text: String) {
        withAnimation { toast = text }
    }
}

// MARK: - 线路探活

enum LineProbe {
    static func check(source: any VideoSource, video: DramaVideo, line: String) async -> ProbeResult {
        let started = Date()
        do {
            let target = try await source.resolve(video)
            guard let url = URL(string: target.url) else { return .bad("地址不合法") }
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            req.timeoutInterval = 7
            req.setValue("bytes=0-2047", forHTTPHeaderField: "Range")
            var headers = target.headers
            headers["User-Agent"] = headers["User-Agent"] ?? FetchUtil.defaultUA
            for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }

            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse else { return .unknown }
            if http.statusCode == 404 { return .bad("地址 404") }
            let ct = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            if ct.hasPrefix("image/") { return .bad("返回的是图片") }
            if let head = String(data: data.prefix(64), encoding: .utf8),
               head.lowercased().contains("<html") {
                return .bad("返回的是网页")
            }
            if (200..<300).contains(http.statusCode) {
                return .ok(Int(Date().timeIntervalSince(started) * 1000))
            }
            return .unknown
        } catch {
            if (error as NSError).code == NSURLErrorBadURL { return .bad("地址不合法") }
            return .unknown
        }
    }
}