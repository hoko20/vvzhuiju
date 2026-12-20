import Foundation
import Combine

struct PluginCache: Codable {
    var fetchedAt: Date
    var indexJSON: String
    var scripts: [String: String]
}

struct SourceItem: Identifiable {
    var source: any VideoSource
    var id: String { source.id }
}

struct SourceGroupSection: Identifiable {
    var id: String
    var sources: [SourceItem]
}

struct CustomSourceInfo: Codable, Identifiable {
    var id: String
    var name: String
    var api: String
}

final class SourceRegistry: ObservableObject {
    static let shared = SourceRegistry()

    @Published private(set) var sources: [any VideoSource] = []
    @Published private(set) var currentID: String = ""
    @Published private(set) var custom: [CustomSourceInfo] = []
    @Published private(set) var isRefreshing = false
    @Published private(set) var status: String = "准备中"
    @Published private(set) var lastError: String = ""
    @Published private(set) var fetchedAt: Date?
    @Published private(set) var categoriesVersion = 0

    private let currentKey = "app.currentSource"
    private var cachedPlugins: [any VideoSource] = []

    private init() {
        loadCustom()
        loadCache()
        rebuild()
        if let saved = UserDefaults.standard.string(forKey: currentKey),
           sources.contains(where: { $0.id == saved }) {
            currentID = saved
        } else {
            currentID = preferredDefaultID
        }
    }

    /// 默认选「常用」里的橘汁；没有就取第一个常用源，再退到第一个源。
    private var preferredDefaultID: String {
        if let z = sources.first(where: { $0.id == "zhuiju" }) { return z.id }
        if let c = sources.first(where: { $0.group == "常用" }) { return c.id }
        return sources.first?.id ?? ""
    }

    var current: (any VideoSource)? {
        sources.first { $0.id == currentID } ?? sources.first
    }

    var sections: [SourceGroupSection] {
        var map: [String: [any VideoSource]] = [:]
        for s in sources { map[s.group, default: []].append(s) }
        var out: [SourceGroupSection] = []
        for g in SourceGroup.order {
            if let list = map[g], !list.isEmpty {
                out.append(SourceGroupSection(id: g, sources: list.map { SourceItem(source: $0) }))
                map[g] = nil
            }
        }
        for (g, list) in map.sorted(by: { $0.key < $1.key }) {
            out.append(SourceGroupSection(id: g, sources: list.map { SourceItem(source: $0) }))
        }
        return out
    }

    func select(_ id: String) {
        guard sources.contains(where: { $0.id == id }) else { return }
        currentID = id
        UserDefaults.standard.set(id, forKey: currentKey)
        if let m = source(id: id) as? MacCMSSource, m.categories.count <= 1 {
            Task { @MainActor in
                await m.ensureCategories()
                self.categoriesVersion += 1
            }
        }
    }

    /// 自建源第一次出现时把分类补齐。
    @MainActor
    func loadCustomCategories() async {
        var changed = false
        for s in sources {
            if let m = s as? MacCMSSource, m.categories.count <= 1 {
                await m.ensureCategories()
                changed = true
            }
        }
        if changed { categoriesVersion += 1 }
    }

    func source(id: String) -> (any VideoSource)? {
        sources.first { $0.id == id }
    }

    // MARK: - 缓存

    private func loadCache() {
        guard let cache = StoreFile.load(PluginCache.self, "plugin_cache.json") else { return }
        fetchedAt = cache.fetchedAt
        build(from: cache.indexJSON, scripts: cache.scripts)
        if !cachedPlugins.isEmpty {
            status = "已加载 \(cachedPlugins.count) 个源（缓存）"
        }
    }

    private func loadCustom() {
        custom = StoreFile.load([CustomSourceInfo].self, "custom_sources.json") ?? []
    }

    private func rebuild() {
        let customSources = custom.map { MacCMSSource(id: $0.id, name: $0.name, api: $0.api) }
        sources = cachedPlugins + customSources
    }

    private func build(from indexJSON: String, scripts: [String: String]) {
        let parsed: [PluginManifest]
        do {
            parsed = try Self.parseIndex(indexJSON, scripts: scripts)
        } catch {
            lastError = error.localizedDescription
            return
        }
        cachedPlugins = parsed.map { PluginSource(manifest: $0, script: scripts[$0.script] ?? "") }
    }

    // MARK: - 刷新

    @MainActor
    func refresh() async {
        if isRefreshing { return }
        isRefreshing = true
        lastError = ""
        status = "正在刷新源配置…"
        defer { isRefreshing = false }

        let config = AppSettings.shared.configURL
        let candidates = Self.candidateURLs(config)

        for candidate in candidates {
            do {
                let resp = try await NetClient.shared.fetch(NetRequest(url: candidate, timeout: 15))
                let manifests = try Self.parseIndex(resp.text, scripts: [:], requireScript: false)
                guard !manifests.isEmpty else { continue }

                var scriptCache: [String: String] = [:]
                let paths = Array(Set(manifests.map(\.script))).sorted()
                let prefix = Self.basePrefix(candidate)

                // 并发下载脚本，最多 6 个一组
                for chunk in stride(from: 0, to: paths.count, by: 6).map({ Array(paths[$0..<min($0 + 6, paths.count)]) }) {
                    await withTaskGroup(of: (String, String?).self) { group in
                        for path in chunk {
                            group.addTask {
                                let url = prefix + path
                                guard let r = try? await NetClient.shared.fetch(NetRequest(url: url, timeout: 15)) else {
                                    return (path, nil)
                                }
                                return (path, r.text)
                            }
                        }
                        for await (path, text) in group {
                            if let text { scriptCache[path] = text }
                        }
                    }
                }

                let built = manifests.compactMap { m -> PluginSource? in
                    guard let script = scriptCache[m.script], !script.isEmpty else { return nil }
                    return PluginSource(manifest: m, script: script)
                }
                guard !built.isEmpty else {
                    lastError = "脚本一个都没拉到（\(prefix)）"
                    continue
                }

                let cache = PluginCache(fetchedAt: Date(), indexJSON: resp.text, scripts: scriptCache)
                StoreFile.save(cache, "plugin_cache.json")
                fetchedAt = cache.fetchedAt

                cachedPlugins = built
                rebuild()
                if !sources.contains(where: { $0.id == currentID }) {
                    currentID = preferredDefaultID
                    UserDefaults.standard.set(currentID, forKey: currentKey)
                }
                status = "已加载 \(built.count) 个在线源" + (custom.isEmpty ? "" : " + \(custom.count) 个自建")
                lastError = ""
                AppLog.i("SRC", "插件配置刷新成功：\(built.count) 个源，镜像 \(prefix)")
                return
            } catch {
                lastError = error.localizedDescription
                AppLog.w("SRC", "镜像失败 \(candidate)：\(error.localizedDescription)")
            }
        }

        if sources.isEmpty {
            status = "没有拿到任何源配置"
            lastError = lastError.isEmpty ? "请检查网络，或在「数据源」里手动添加采集站" : lastError
        } else {
            status = "刷新失败，继续用本地缓存"
        }
    }

    // MARK: - 自建源

    @discardableResult
    func addCMS(name: String, api: String) -> Result<Void, Error> {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var a = api.trimmingCharacters(in: .whitespacesAndNewlines)
        if n.isEmpty { return .failure(SourceError.message("名称不能为空")) }
        if a.isEmpty { return .failure(SourceError.message("接口地址不能为空")) }
        if !a.lowercased().hasPrefix("http") { a = "https://" + a }
        if let why = URLGuard.rejection(a) { return .failure(SourceError.message(why)) }

        let id = "cms_" + String(Int(Date().timeIntervalSince1970))
        custom.append(CustomSourceInfo(id: id, name: n, api: MacCMSSource.normalize(a)))
        StoreFile.save(custom, "custom_sources.json")
        rebuild()
        select(id)
        return .success(())
    }

    func removeCustom(_ id: String) {
        custom.removeAll { $0.id == id }
        StoreFile.save(custom, "custom_sources.json")
        rebuild()
        if currentID == id { currentID = sources.first?.id ?? "" }
    }

    struct ImportSummary {
        var added: Int
        var skipped: Int
        var message: String
    }

    /// 支持 Gnoix 风格的 sites[] 订阅；type=api 可直接用，js 需要 4K追剧 插件协议。
    func importSites(_ jsonText: String) throws -> ImportSummary {
        guard let data = jsonText.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SourceError.message("不是合法 JSON")
        }
        guard let sites = obj["sites"] as? [Any] else {
            throw SourceError.message("没有找到 sites 数组")
        }
        var added = 0
        var skipped = 0
        for raw in sites {
            guard let s = raw as? [String: Any] else { skipped += 1; continue }
            let type = (s["type"] as? String ?? "api").lowercased()
            let name = (s["name"] as? String) ?? "未命名源"
            let api = (s["api"] as? String) ?? ""
            if type == "api", !api.isEmpty {
                if case .success(_) = addCMS(name: name, api: api) { added += 1 } else { skipped += 1 }
            } else {
                skipped += 1
            }
        }
        let msg = "导入完成：新增 \(added) 个采集站" + (skipped > 0 ? "，跳过 \(skipped) 个（JS 源需 4K追剧 插件协议，暂不支持）" : "")
        return ImportSummary(added: added, skipped: skipped, message: msg)
    }

    // MARK: - 解析 index.json

    static func parseIndex(_ text: String, scripts: [String: String], requireScript: Bool = true) throws -> [PluginManifest] {
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SourceError.message("index.json 不是合法 JSON")
        }
        guard let arr = obj["plugins"] as? [Any] else {
            throw SourceError.message("index.json 缺少 plugins 数组")
        }
        var out: [PluginManifest] = []
        var seen = Set<String>()
        for raw in arr {
            guard let m = PluginManifest.from(raw) else { continue }
            if !m.enabled { continue }
            if let why = m.validate() {
                AppLog.w("SRC", "跳过 \(m.id)：\(why)")
                continue
            }
            if !m.script.hasPrefix("config/plugins/") || m.script.contains("..") {
                AppLog.w("SRC", "跳过 \(m.id)：script 路径不合法")
                continue
            }
            if requireScript && (scripts[m.script]?.isEmpty ?? true) { continue }
            if seen.contains(m.id) { continue }
            seen.insert(m.id)
            out.append(m)
        }
        return out
    }

    static func basePrefix(_ configURL: String) -> String {
        if let r = configURL.range(of: "config/plugins/index.json") {
            return String(configURL[configURL.startIndex..<r.lowerBound])
        }
        if let idx = configURL.lastIndex(of: "/") {
            return String(configURL[configURL.startIndex..<idx]) + "/"
        }
        return configURL
    }

    static func candidateURLs(_ url: String) -> [String] {
        guard let r = url.range(of: "https://raw.githubusercontent.com/") else { return [url] }
        let tail = String(url[r.lowerBound...])
        let list = [
            "https://ghproxy.net/" + tail,
            "https://gh-proxy.com/" + tail,
            tail
        ]
        return list
    }
}