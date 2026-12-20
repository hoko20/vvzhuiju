import SwiftUI

struct SearchView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var registry = SourceRegistry.shared
    @ObservedObject private var history = SearchHistoryStore.shared

    @State private var keyword = ""
    @State private var mode: SearchMode = .current
    @State private var results: [Drama] = []
    @State private var searching = false
    @State private var message: String?
    @State private var failures = 0
    @State private var path = NavigationPath()

    enum SearchMode: String, CaseIterable {
        case current = "当前源"
        case all = "全部源"
    }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                AppColor.bg.ignoresSafeArea()
                VStack(spacing: 10) {
                    searchBar
                    modeBar
                    if keyword.isEmpty && results.isEmpty {
                        historyView
                    } else if searching && results.isEmpty {
                        LoadingHint(text: "正在搜索…")
                        Spacer()
                    } else if results.isEmpty {
                        EmptyHint(text: message ?? "没有找到相关影片", icon: "magnifyingglass")
                        Spacer()
                    } else {
                        ScrollView {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 108, maximum: 150), spacing: 12, alignment: .top)],
                                      spacing: 14) {
                                ForEach(results) { d in
                                    PosterCard(drama: d, showSource: mode == .all) {
                                        path.append(d)
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                            if searching {
                                LoadingHint(text: "还在搜索其他源…")
                            } else if failures > 0 {
                                Text("\(failures) 个源没有返回结果")
                                    .font(.system(size: 10))
                                    .foregroundStyle(AppColor.sub)
                                    .padding(.vertical, 12)
                            }
                        }
                    }
                }
            }
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .navigationDestination(for: Drama.self) { d in
                DetailView(drama: d)
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(AppColor.sub)
            TextField("片名、演员、关键词", text: $keyword)
                .font(.system(size: 14))
                .submitLabel(.search)
                .autocorrectionDisabled()
                .onSubmit { startSearch() }
            if !keyword.isEmpty {
                Button {
                    keyword = ""
                    results = []
                    message = nil
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(AppColor.sub)
                }
                .buttonStyle(.plain)
            }
            Button("搜索") { startSearch() }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppColor.accent)
                .disabled(keyword.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
        .background(AppColor.card, in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    private var modeBar: some View {
        HStack(spacing: 8) {
            ForEach(SearchMode.allCases, id: \.self) { m in
                ChipButton(title: m.rawValue, selected: mode == m) {
                    mode = m
                    if !results.isEmpty { startSearch() }
                }
            }
            Spacer()
            if mode == .all {
                Text(registry.isRefreshing ? "源配置刷新中" : "\(registry.sources.count) 个源")
                    .font(.system(size: 10))
                    .foregroundStyle(AppColor.sub)
            }
        }
        .padding(.horizontal, 16)
    }

    private var historyView: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("搜索历史").font(.system(size: 14, weight: .semibold)).foregroundStyle(AppColor.text)
                Spacer()
                if !history.items.isEmpty {
                    Button("清空") { history.clear() }
                        .font(.system(size: 11))
                        .foregroundStyle(AppColor.sub)
                }
            }
            FlowLayout(spacing: 8) {
                ForEach(history.items, id: \.self) { k in
                    Button {
                        keyword = k
                        startSearch()
                    } label: {
                        Text(k)
                            .font(.system(size: 12))
                            .foregroundStyle(AppColor.text)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(AppColor.card, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("删除", role: .destructive) { history.remove(k) }
                    }
                }
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private func startSearch() {
        let k = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty, !searching else { return }
        history.add(k)
        results = []
        failures = 0
        message = nil
        searching = true

        Task {
            if mode == .current {
                guard let s = registry.current else {
                    await MainActor.run { searching = false; message = "还没有可用的数据源" }
                    return
                }
                do {
                    let list = try await s.search(keyword: k, page: 1)
                    await MainActor.run {
                        results = list
                        searching = false
                        message = list.isEmpty ? "「\(s.name)」里没有搜到「\(k)」" : nil
                    }
                } catch {
                    await MainActor.run {
                        searching = false
                        message = error.localizedDescription
                    }
                }
            } else {
                await searchAll(k)
            }
        }
    }

    private func searchAll(_ keyword: String) async {
        let sources = registry.sources
        guard !sources.isEmpty else {
            await MainActor.run { searching = false; message = "还没有可用的数据源" }
            return
        }
        var merged: [Drama] = []
        var seen = Set<String>()
        var failed = 0
        let start = Date()

        await withTaskGroup(of: (String, [Drama]?, String?).self) { group in
            for s in sources {
                group.addTask {
                    do {
                        let list = try await s.search(keyword: keyword, page: 1)
                        return (s.id, list, nil)
                    } catch {
                        return (s.id, nil, error.localizedDescription)
                    }
                }
            }
            for await (_, list, err) in group {
                if Date().timeIntervalSince(start) > 10 { break }
                if list == nil {
                    failed += 1
                    continue
                }
                for d in list ?? [] {
                    let key = d.mainName.lowercased()
                    if key.isEmpty || seen.contains(key) { continue }
                    seen.insert(key)
                    merged.append(d)
                }
                let snapshot = (merged, failed)
                await MainActor.run {
                    results = snapshot.0
                    failures = snapshot.1
                }
            }
            group.cancelAll()
        }

        await MainActor.run {
            searching = false
            failures = failed
            if merged.isEmpty {
                message = failed == sources.count ? "所有源都请求失败了，检查网络或换个源" : "没有找到「\(keyword)」"
            }
        }
    }
}