import SwiftUI
import UniformTypeIdentifiers

struct SourceManageView: View {
    @ObservedObject private var registry = SourceRegistry.shared
    @EnvironmentObject private var settings: AppSettings

    @State private var showAdd = false
    @State private var showImporter = false
    @State private var alert: String?
    @State private var configDraft = ""
    @State private var addName = ""
    @State private var addAPI = ""

    var body: some View {
        ZStack {
            AppColor.bg.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 14) {
                    statusCard
                    ForEach(registry.sections) { section in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(section.id)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(AppColor.sub)
                                .padding(.leading, 4)
                            VStack(spacing: 0) {
                                ForEach(section.sources.indices, id: \.self) { idx in
                                    sourceRow(section.sources[idx].source)
                                    if idx < section.sources.count - 1 {
                                        Divider().overlay(AppColor.line).padding(.leading, 44)
                                    }
                                }
                            }
                            .background(AppColor.card, in: RoundedRectangle(cornerRadius: 14))
                        }
                    }
                    configCard
                }
                .padding(16)
            }
        }
        .navigationTitle("数据源")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        showAdd = true
                    } label: { Label("添加 MacCMS 采集站", systemImage: "plus") }
                    Button {
                        showImporter = true
                    } label: { Label("导入 sites 订阅", systemImage: "square.and.arrow.down") }
                    Button {
                        Task { await registry.refresh() }
                    } label: { Label("刷新在线配置", systemImage: "arrow.clockwise") }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $showAdd) {
            NavigationStack {
                Form {
                    Section("采集站信息") {
                        TextField("名称（随便起）", text: $addName)
                        TextField("接口地址，例如 https://api.example.com", text: $addAPI)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                    }
                    Section {
                        Text("只填站点根地址或 /api.php/provide/vod/ 都行，App 会自动补全。")
                            .font(.footnote)
                            .foregroundStyle(AppColor.sub)
                    }
                }
                .navigationTitle("添加采集站")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { showAdd = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("添加") {
                            let result = registry.addCMS(name: addName, api: addAPI)
                            switch result {
                            case .success:
                                showAdd = false
                                addName = ""
                                addAPI = ""
                                alert = "已添加并切换到这个源"
                            case .failure(let e):
                                alert = e.localizedDescription
                            }
                        }
                        .disabled(addName.isEmpty || addAPI.isEmpty)
                    }
                }
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
            do {
                let url = try result.get()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let text = try String(contentsOf: url, encoding: .utf8)
                let summary = try registry.importSites(text)
                alert = summary.message
            } catch {
                alert = "导入失败：\(error.localizedDescription)"
            }
        }
        .alert("提示", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })) {
            Button("知道了", role: .cancel) { alert = nil }
        } message: {
            Text(alert ?? "")
        }
        .onAppear { configDraft = settings.configURL }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(registry.status)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(AppColor.text)
                    if let date = registry.fetchedAt {
                        Text("上次更新 \(date.formatted(date: .numeric, time: .shortened))")
                            .font(.system(size: 10))
                            .foregroundStyle(AppColor.sub)
                    }
                }
                Spacer()
                Button {
                    Task { await registry.refresh() }
                } label: {
                    HStack(spacing: 4) {
                        if registry.isRefreshing { ProgressView().scaleEffect(0.6) }
                        Text(registry.isRefreshing ? "刷新中" : "刷新")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(AppColor.accent)
                }
                .buttonStyle(.plain)
                .disabled(registry.isRefreshing)
            }
            if !registry.lastError.isEmpty {
                Text(registry.lastError)
                    .font(.system(size: 10))
                    .foregroundStyle(AppColor.bad)
            }
            Text(summaryLine)
                .font(.system(size: 10))
                .foregroundStyle(AppColor.sub)
        }
        .padding(14)
        .background(AppColor.card, in: RoundedRectangle(cornerRadius: 14))
    }

    private var summaryLine: String {
        let plugins = registry.sources.filter { $0.isPlugin }.count
        return "共 \(registry.sources.count) 个源：在线配置 \(plugins) 个，自建 \(registry.custom.count) 个。"
    }

    private func sourceRow(_ s: any VideoSource) -> some View {
        Button {
            registry.select(s.id)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: s.id == registry.currentID ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 15))
                    .foregroundStyle(s.id == registry.currentID ? AppColor.accent : AppColor.sub.opacity(0.5))
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(s.name)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(AppColor.text)
                        if s.needsProxy {
                            Badge(text: "需代理", color: AppColor.warn)
                        }
                        if s.searchUnsupportedHint != nil {
                            Badge(text: "无搜索", color: AppColor.sub)
                        }
                    }
                    Text(s.desc)
                        .font(.system(size: 10))
                        .foregroundStyle(AppColor.sub)
                        .lineLimit(2)
                }
                Spacer()
            }
            .padding(12)
        }
        .buttonStyle(.plain)
        .contextMenu {
            if s.isCustom {
                Button("删除这个自建源", role: .destructive) {
                    registry.removeCustom(s.id)
                }
            }
        }
    }

    private var configCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("在线配置地址")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AppColor.sub)
            TextField("https://…/index.json", text: $configDraft)
                .font(.system(size: 11))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .padding(10)
                .background(AppColor.cardHi, in: RoundedRectangle(cornerRadius: 10))
            HStack(spacing: 8) {
                Button("保存并刷新") {
                    let t = configDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard t.hasPrefix("http") else { alert = "地址要以 http 开头"; return }
                    settings.configURL = t
                    Task { await registry.refresh() }
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(AppColor.accent, in: Capsule())

                Button("恢复默认") {
                    configDraft = AppSettings.defaultConfigURL
                    settings.configURL = AppSettings.defaultConfigURL
                    alert = "已恢复默认地址，点「保存并刷新」生效"
                }
                .font(.system(size: 12))
                .foregroundStyle(AppColor.sub)
            }
            Text("默认指向 4K追剧 的 config/plugins/index.json（走 ghproxy 镜像）。配置里是 31 个源的清单和解析脚本，App 只负责按清单发请求、用 JS 解析。")
                .font(.system(size: 10))
                .foregroundStyle(AppColor.sub.opacity(0.85))
        }
        .padding(14)
        .background(AppColor.card, in: RoundedRectangle(cornerRadius: 14))
    }
}