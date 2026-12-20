import Foundation

/// 由 4K追剧 的远程 JS 插件驱动的源。
/// 宿主负责「请求什么 / 怎么发」，插件只负责「响应体怎么解析」。
final class PluginSource: VideoSource {
    let manifest: PluginManifest
    let script: String

    private let js: JSEngine
    private let jar = CookieJar()
    private let bootLock = NSLock()
    private var bootstrapTask: Task<Void, Never>?

    private static var sticky: [String: String] = [:]
    private static let stickyLock = NSLock()

    init(manifest: PluginManifest, script: String) {
        self.manifest = manifest
        self.script = script
        self.js = JSEngine(sourceID: manifest.id)
    }

    var id: String { manifest.id }
    var name: String { manifest.name }
    var group: String { manifest.groupTitle }
    var desc: String { manifest.description.isEmpty ? "远程插件源（配置可在线更新）" : manifest.description }
    var categories: [SourceCategory] { manifest.categories }
    var needsProxy: Bool { manifest.needsProxy }
    var isPlugin: Bool { true }
    var supportsSearch: Bool { manifest.canSearch }
    var headers: [String: String] {
        var h = manifest.defaultHeaders
        h["User-Agent"] = h["User-Agent"] ?? FetchUtil.defaultUA
        return h
    }

    var apiBase: String { currentBase }

    var searchUnsupportedHint: String? {
        manifest.searchUnsupported ? "\(manifest.name) 的站方没有开放搜索，换个源搜，或从它的分类里找" : nil
    }

    // MARK: - 对外

    func list(categoryId: String, page: Int) async throws -> [Drama] {
        let ids = categoryId.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }

        if ids.isEmpty, let home = manifest.home {
            return try await loadList(home, ["page": "\(page)"])
        }
        guard let req = manifest.list else {
            throw SourceError.message("\(manifest.name) 不支持按分类浏览")
        }
        if ids.count <= 1 {
            return try await loadCategoryOnce(req, page: page, categoryId: ids.first ?? "")
        }
        return try await loadMerged(req, ids: ids, page: page)
    }

    func search(keyword: String, page: Int) async throws -> [Drama] {
        if manifest.searchUnsupported {
            throw SourceError.message(searchUnsupportedHint ?? "这个源不支持搜索")
        }
        guard let req = manifest.search else {
            throw SourceError.message("\(manifest.name) 不支持搜索")
        }
        return try await loadList(req, ["page": "\(page)", "keyword": keyword])
    }

    func detail(id: String) async throws -> DramaDetail {
        guard let req = manifest.detail else {
            return DramaDetail(id: id, name: "", sourceId: self.id)
        }
        let f = try await fetch(req, ["id": id])
        let out = try await callJS("parseDetail", [f.body, ctx(f)])
        guard let map = out as? [String: Any] else {
            throw SourceError.message("parseDetail 的返回值不是对象")
        }

        var parsed: [ParsedLine] = []
        if let lines = map["lines"] as? [Any] {
            for (li, raw) in lines.enumerated() {
                guard let line = raw as? [String: Any] else { continue }
                let flag = FetchUtil.str(line["line"], "线路\(li + 1)")
                let nameCn = manifest.lineNameCn[flag] ?? flag
                guard let eps = line["episodes"] as? [Any] else { continue }
                var episodes: [ParsedEp] = []
                for (ei, rawEp) in eps.enumerated() {
                    guard let ep = rawEp as? [String: Any] else { continue }
                    var url = FetchUtil.str(ep["url"])
                    if url.isEmpty { continue }
                    if manifest.derivePlayIndex, let derived = FetchUtil.derivePlayIndex(url) { url = derived }
                    episodes.append(ParsedEp(
                        title: FetchUtil.str(ep["name"], "第\(ei + 1)集"),
                        titleOld: FetchUtil.str(ep["nameOld"]),
                        url: url,
                        token: FetchUtil.str(ep["token"]),
                        isLive: (ep["isLive"] as? Bool) ?? false
                    ))
                }
                if episodes.isEmpty { continue }
                parsed.append(ParsedLine(flag: flag, nameCn: nameCn, episodes: episodes))
            }
        }

        if manifest.expandLines, !parsed.isEmpty, manifest.resolve != nil {
            if let expanded = try? await expandLines(parsed, dramaId: id) {
                parsed = expanded
            }
        }

        if manifest.dropIndirectLines, manifest.resolve == nil, parsed.count > 1 {
            let direct = parsed.filter { $0.isDirect }
            if !direct.isEmpty { parsed = direct }
        }

        let keepStationOrder = manifest.expandLines || manifest.dropIndirectLines
        if manifest.preferDirectLine && !keepStationOrder {
            parsed = parsed.filter { $0.isDirect } + parsed.filter { !$0.isDirect }
        }

        var videos: [DramaVideo] = []
        for (li, line) in parsed.enumerated() {
            for (ei, ep) in line.episodes.enumerated() {
                videos.append(DramaVideo(
                    id: "\(id)_\(li)_\(ei)",
                    title: ep.title,
                    titleOld: ep.titleOld,
                    path: ep.url,
                    source: line.flag,
                    sourceCn: line.nameCn,
                    episode: ei + 1,
                    dramaId: id,
                    playToken: ep.token,
                    needsResolve: manifest.resolve != nil,
                    isLive: ep.isLive
                ))
            }
        }

        return DramaDetail(
            id: id,
            name: FetchUtil.str(map["name"]),
            area: FetchUtil.str(map["area"]),
            brief: TextUtil.stripHtml(FetchUtil.str(map["brief"] ?? map["content"])),
            intro: TextUtil.stripHtml(FetchUtil.str(map["content"])),
            director: FetchUtil.str(map["director"]),
            actor: FetchUtil.str(map["actor"]),
            remark: FetchUtil.str(map["remark"]),
            tag: FetchUtil.str(map["tag"]),
            year: FetchUtil.int(map["year"]),
            stars: FetchUtil.double(map["stars"]),
            pic: FetchUtil.str(map["pic"]),
            videos: videos,
            sourceId: self.id
        )
    }

    func resolve(_ video: DramaVideo) async throws -> PlayTarget {
        guard let req = manifest.resolve else {
            return PlayTarget(url: video.path, headers: headers)
        }
        let token = video.playToken
        let tokenParts = token.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let f = try await fetch(req, [
            "id": video.dramaId.isEmpty ? video.id : video.dramaId,
            "url": video.path,
            "episode": "\(video.episode)",
            "line": video.source,
            "token": token,
            "token0": tokenParts.first ?? token,
            "token1": tokenParts.count > 1 ? tokenParts[1] : ""
        ])
        let out = try await callJS("parseResolve", [f.body, ctx(f, video: video)])
        guard let map = out as? [String: Any] else {
            throw SourceError.message("parseResolve 的返回值不是对象")
        }

        if let ticket = ticketOf(map), manifest.resolveLine != nil {
            return try await resolveLine(ticket, video: video)
        }

        let url = FetchUtil.str(map["url"])
        guard !url.isEmpty else {
            let why = FetchUtil.str(map["error"] ?? map["message"])
            throw SourceError.message(why.isEmpty ? "\(manifest.name) 没能解析出播放地址" : why)
        }
        if url.hasPrefix("resolve://") {
            throw SourceError.message("\(manifest.name) 这条线路需要二次解析，但清单没配 resolveLine")
        }
        if TextUtil.looksLikeImage(url) {
            throw SourceError.message("这条线路返回的是封面图（站方数据问题），请换一条线路")
        }
        return PlayTarget(url: url, headers: headers)
    }

    // MARK: - 分类 / 列表

    private func loadCategoryOnce(_ req: PluginEndpoint, page: Int, categoryId: String) async throws -> [Drama] {
        let base = ["page": "\(page)", "category": categoryId, "id": categoryId]
        if !manifest.listYearFilter { return try await loadList(req, base) }
        if page > 1 {
            return try await loadList(req, base.merging(["year": "\(Calendar.current.component(.year, from: Date()))"]) { $1 })
        }
        return try await loadRecentYears(req, base: base)
    }

    private func loadRecentYears(_ req: PluginEndpoint, base: [String: String]) async throws -> [Drama] {
        let now = Calendar.current.component(.year, from: Date())
        var out: [Drama] = []
        var seen = Set<String>()
        for offset in 0..<3 {
            let params = base.merging(["year": "\(now - offset)"]) { $1 }
            let list = (try? await loadList(req, params)) ?? []
            for d in list where !d.id.isEmpty && seen.insert(d.id).inserted {
                out.append(d)
            }
            if out.count >= 12 { break }
        }
        if out.isEmpty { throw SourceError.message("\(manifest.name) 暂时取不到内容，请稍后重试") }
        return out
    }

    private func loadMerged(_ req: PluginEndpoint, ids: [String], page: Int) async throws -> [Drama] {
        let now = Calendar.current.component(.year, from: Date())
        var seen = Set<String>()
        var result: [Drama] = []

        let years: [String?]
        if manifest.listYearFilter && page == 1 {
            years = ["\(now)", "\(now - 1)", "\(now - 2)"]
        } else if manifest.listYearFilter {
            years = ["\(now)"]
        } else {
            years = [nil]
        }

        for year in years {
            var groups: [[Drama]] = []
            await withTaskGroup(of: (Int, [Drama]).self) { group in
                for (idx, cid) in ids.enumerated() {
                    group.addTask { [weak self] in
                        guard let self else { return (idx, []) }
                        var params = ["page": "\(page)", "category": cid, "id": cid]
                        if let year { params["year"] = year }
                        let list = (try? await self.loadList(req, params)) ?? []
                        return (idx, list)
                    }
                }
                var bucket = Array(repeating: [Drama](), count: ids.count)
                for await (idx, list) in group {
                    if idx < bucket.count { bucket[idx] = list }
                }
                groups = bucket
            }

            let merged = interleave(groups)
            for d in merged where !d.id.isEmpty && seen.insert(d.id).inserted {
                result.append(d)
            }
            if result.count >= 12 { break }
        }

        if result.isEmpty && page == 1 {
            throw SourceError.message("\(manifest.name) 暂时取不到内容，请稍后重试")
        }
        return result
    }

    private func interleave(_ groups: [[Drama]]) -> [Drama] {
        let maxLen = groups.map(\.count).max() ?? 0
        var out: [Drama] = []
        var seen = Set<String>()
        if maxLen == 0 { return out }
        for i in 0..<maxLen {
            for g in groups where i < g.count {
                let d = g[i]
                if !d.id.isEmpty && seen.insert(d.id).inserted { out.append(d) }
            }
        }
        return out
    }

    private func loadList(_ req: PluginEndpoint, _ params: [String: String]) async throws -> [Drama] {
        let f = try await fetch(req, params)
        let out = try await callJS("parseList", [f.body, ctx(f)])
        guard let map = out as? [String: Any] else {
            throw SourceError.message("parseList 的返回值不是对象")
        }
        guard var items = map["items"] as? [Any] else {
            throw SourceError.message("\(manifest.name) 返回的 items 不是数组")
        }
        if items.isEmpty {
            let why = FetchUtil.str(map["error"] ?? map["message"])
            if !why.isEmpty { throw SourceError.message("\(manifest.name)：\(why)") }
        }
        if manifest.batchDetail {
            items = await enrichBatch(items)
        }

        var list: [Drama] = []
        for raw in items {
            guard let d = raw as? [String: Any] else { continue }
            let did = FetchUtil.str(d["id"])
            let dname = FetchUtil.str(d["name"])
            if did.isEmpty || dname.isEmpty { continue }
            let pic = FetchUtil.str(d["pic"])
            list.append(Drama(
                id: did, name: dname,
                area: FetchUtil.str(d["area"]),
                brief: FetchUtil.str(d["brief"] ?? d["remark"]),
                remark: FetchUtil.str(d["remark"]),
                year: FetchUtil.int(d["year"]),
                clazz: FetchUtil.str(d["type"]),
                stars: FetchUtil.double(d["stars"]),
                pic: pic,
                sourceId: id
            ))
        }
        return list
    }

    private func enrichBatch(_ items: [Any]) async -> [Any] {
        guard let detailReq = manifest.detail else { return items }
        var ids: [String] = []
        for raw in items {
            if let d = raw as? [String: Any] {
                let one = FetchUtil.str(d["id"])
                if !one.isEmpty { ids.append(one) }
            }
        }
        if ids.isEmpty { return items }
        let joined = ids.joined(separator: ",")
        do {
            let f = try await fetch(detailReq, ["id": joined, "ids": joined])
            let out = try await callJS("parseList", [f.body, ctx(f)])
            guard let map = out as? [String: Any], let filled = map["items"] as? [Any], !filled.isEmpty else {
                return items
            }
            var byId: [String: [String: Any]] = [:]
            for one in filled {
                if let d = one as? [String: Any] {
                    let k = FetchUtil.str(d["id"])
                    if !k.isEmpty { byId[k] = d }
                }
            }
            if byId.isEmpty { return items }
            var result: [Any] = []
            for raw in items {
                guard let d = raw as? [String: Any] else { continue }
                let k = FetchUtil.str(d["id"])
                result.append(byId[k] ?? d)
            }
            return result.isEmpty ? items : result
        } catch {
            AppLog.w("PLUGIN", "\(manifest.id) 批量回查失败，保留无封面列表：\(error.localizedDescription)")
            return items
        }
    }

    // MARK: - 线路展开 / 换票

    private struct ParsedLine {
        var flag: String
        var nameCn: String
        var episodes: [ParsedEp]
        var isDirect: Bool {
            guard let first = episodes.first else { return false }
            let u = first.url.lowercased()
            return u.contains(".m3u8") || u.contains(".mp4")
        }
    }

    private struct ParsedEp {
        var title: String
        var titleOld: String
        var url: String
        var token: String
        var isLive: Bool
    }

    private func expandLines(_ parsed: [ParsedLine], dramaId: String) async throws -> [ParsedLine]? {
        guard let req = manifest.resolve else { return nil }
        var token = ""
        for line in parsed {
            if let ep = line.episodes.first(where: { !$0.token.isEmpty }) {
                token = ep.token
                break
            }
        }
        if token.isEmpty { return nil }

        let tokenParts = token.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let f = try await fetch(req, [
            "id": dramaId,
            "url": parsed.first?.episodes.first?.url ?? "",
            "token": token,
            "token0": tokenParts.first ?? token,
            "token1": tokenParts.count > 1 ? tokenParts[1] : ""
        ])
        let out = try await callJS("parseLines", [f.body, ctx(f)])
        guard let map = out as? [String: Any], let rawLines = map["lines"] as? [Any], !rawLines.isEmpty else {
            return nil
        }
        var labels: [String] = []
        for l in rawLines {
            if let d = l as? [String: Any] {
                let n = FetchUtil.str(d["line"])
                if !n.isEmpty { labels.append(n) }
            } else if let s = l as? String, !s.isEmpty {
                labels.append(s)
            }
        }
        if labels.isEmpty { return nil }

        var result: [ParsedLine] = []
        for template in parsed {
            for label in labels {
                result.append(ParsedLine(flag: label,
                                         nameCn: manifest.lineNameCn[label] ?? label,
                                         episodes: template.episodes))
            }
        }
        return result
    }

    private func resolveLine(_ ticket: String, video: DramaVideo) async throws -> PlayTarget {
        guard let req = manifest.resolveLine else {
            throw SourceError.message("\(manifest.name) 缺少 resolveLine 配置")
        }
        let f = try await fetch(req, [
            "ticket": ticket,
            "token": video.playToken,
            "id": video.dramaId.isEmpty ? video.id : video.dramaId,
            "episode": "\(video.episode)",
            "line": video.source
        ])
        let out = try await callJS("parseLineResolve", [f.body, ctx(f, video: video)])
        guard let map = out as? [String: Any] else {
            throw SourceError.message("parseLineResolve 的返回值不是对象")
        }
        var url = FetchUtil.str(map["url"])
        if url.isEmpty, let line = map["line"] as? [String: Any] {
            url = FetchUtil.str(line["url"])
        }
        if url.isEmpty || url.hasPrefix("resolve://") {
            let why = FetchUtil.str(map["error"] ?? map["message"])
            throw SourceError.message(why.isEmpty ? "\(manifest.name) 的官方线路换票失败，请换一条线路" : why)
        }
        if TextUtil.looksLikeImage(url) {
            throw SourceError.message("这条线路返回的是封面图（站方数据问题），请换一条线路")
        }
        return PlayTarget(url: url, headers: headers)
    }

    private func ticketOf(_ map: [String: Any]) -> String? {
        let t = FetchUtil.str(map["ticket"])
        if !t.isEmpty { return t }
        let u = FetchUtil.str(map["url"])
        if u.hasPrefix("resolve://") { return String(u.dropFirst("resolve://".count)) }
        if (map["resolveRequired"] as? Bool) == true, !u.isEmpty { return u }
        return nil
    }

    // MARK: - 请求

    private struct Prepared {
        var url: String
        var method: String
        var headers: [String: String]
        var body: String
        var bodyData: Data?
        var bodyFormat: String
        var contentType: String
        var binary: Bool
    }

    private struct FetchResult {
        var body: String
        var finalURL: String
    }

    private var currentBase: String {
        Self.stickyLock.lock()
        let b = Self.sticky[manifest.id]
        Self.stickyLock.unlock()
        return b ?? manifest.baseUrl
    }

    private func stick(_ base: String) {
        Self.stickyLock.lock()
        Self.sticky[manifest.id] = base
        Self.stickyLock.unlock()
    }

    private func bootstrapOnce() async {
        guard manifest.bootstrap != nil, manifest.cookieJar else { return }
        bootLock.lock()
        if let task = bootstrapTask {
            bootLock.unlock()
            await task.value
            return
        }
        let task = Task { [weak self] in
            guard let self, let req = self.manifest.bootstrap else { return }
            do {
                _ = try await self.fetch(req, [:], allowBootstrap: false)
                AppLog.i("PLUGIN", "\(self.manifest.id) 会话引导完成")
            } catch {
                AppLog.w("PLUGIN", "\(self.manifest.id) 会话引导失败：\(error.localizedDescription)")
                self.bootLock.lock()
                self.bootstrapTask = nil
                self.bootLock.unlock()
            }
        }
        bootstrapTask = task
        bootLock.unlock()
        await task.value
    }

    private func fetch(_ req: PluginEndpoint, _ params: [String: String], allowBootstrap: Bool = true) async throws -> FetchResult {
        if allowBootstrap { await bootstrapOnce() }

        var all = params
        for (k, v) in manifest.vars { all["vars.\(k)"] = v }

        var bases: [String] = []
        func addBase(_ b: String) {
            guard !bases.contains(b) else { return }
            if b != manifest.baseUrl, URLGuard.rejection(b) != nil { return }
            bases.append(b)
        }
        addBase(currentBase)
        for b in manifest.baseCandidates { addBase(b) }

        for (idx, base) in bases.enumerated() {
            do {
                var prepared = try prepare(req, params: all, base: base)
                if manifest.signEntry != nil {
                    prepared = try await sign(prepared, base: base)
                }
                if manifest.cookieJar, let cookie = jar.header(for: prepared.url) {
                    prepared.headers["Cookie"] = cookie
                }
                let result = try await send(prepared)
                if currentBase != base {
                    stick(base)
                    if base != manifest.baseUrl {
                        AppLog.i("PLUGIN", "\(manifest.id) 主域名不可用，改用 \(base)")
                    }
                }
                return result
            } catch let e as NetError {
                if !e.isNetworkLevel || idx == bases.count - 1 { throw e }
                AppLog.w("PLUGIN", "\(manifest.id) 访问 \(base) 失败（\(e.localizedDescription)），试下一个地址")
            }
        }
        throw SourceError.message("源站地址不可用：\(manifest.id) 没有可用的根地址（\(manifest.baseUrl)）")
    }

    private func send(_ prepared: Prepared) async throws -> FetchResult {
        var headers = prepared.headers
        if prepared.method == "POST", headers.keys.first(where: { $0.lowercased() == "content-type" }) == nil {
            headers["Content-Type"] = prepared.contentType.isEmpty ? "application/x-www-form-urlencoded" : prepared.contentType
        }

        func once() async throws -> NetResponse {
            try await NetClient.shared.fetchRaw(NetRequest(
                url: prepared.url,
                method: prepared.method,
                headers: headers,
                body: prepared.method == "POST" ? (prepared.bodyData ?? Data(prepared.body.utf8)) : nil
            ))
        }

        var resp = try await once()
        if manifest.cookieJar {
            jar.absorb(url: resp.url, setCookie: resp.headers["set-cookie"])
            if resp.status == 403 {
                if let cookie = jar.header(for: resp.url) { headers["Cookie"] = cookie }
                resp = try await once()
                jar.absorb(url: resp.url, setCookie: resp.headers["set-cookie"])
            }
        }
        guard (200..<300).contains(resp.status) else {
            throw NetError.status(resp.status, NetClient.errorDetail(resp.text))
        }
        if prepared.binary {
            return FetchResult(body: resp.data.base64EncodedString(), finalURL: resp.url)
        }
        return FetchResult(body: resp.text, finalURL: resp.url)
    }

    private func prepare(_ req: PluginEndpoint, params: [String: String], base: String) throws -> Prepared {
        if let why = URLGuard.rejection(base) {
            throw SourceError.message("源站地址不可用：\(why)（\(base)）")
        }
        let path = FetchUtil.fill(req.path, params)
        var full: String
        if path.hasPrefix("http://") || path.hasPrefix("https://") {
            full = path
        } else {
            var b = base.trimmingCharacters(in: .whitespaces)
            if !b.hasSuffix("/") { b += "/" }
            let rawRel = path.hasPrefix("/") ? String(path.dropFirst()) : path
            let rel = rawRel.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? rawRel
            full = URL(string: rel, relativeTo: URL(string: b))?.absoluteString ?? (b + rel)
        }
        guard var comps = URLComponents(string: full) else {
            throw SourceError.message("拼出的地址不合法：\(full)")
        }

        var items = comps.queryItems ?? []
        for (k, v) in req.query {
            if v == "{year}" && params["year"] == nil { continue }
            items.append(URLQueryItem(name: k, value: FetchUtil.fill(v, params)))
        }
        comps.queryItems = items
        guard let finalURL = comps.url?.absoluteString else {
            throw SourceError.message("拼出的地址不合法：\(full)")
        }
        if let why = URLGuard.rejection(finalURL) {
            throw SourceError.message("拒绝请求：\(why)")
        }

        var headers: [String: String] = ["User-Agent": FetchUtil.defaultUA]
        for (k, v) in manifest.defaultHeaders { headers[k] = v }
        for (k, v) in req.headers { headers[k] = v }
        for k in Array(headers.keys) where ["host", "cookie", "authorization"].contains(k.lowercased()) {
            headers.removeValue(forKey: k)
        }

        var body = ""
        if req.isPost {
            body = req.isJSONBody ? FetchUtil.fillJSON(req.body, params) : FetchUtil.fill(req.body, params)
        }
        var bodyData: Data? = nil
        if req.isPost {
            if req.bodyFormat == "hex" {
                guard let d = Hex.decode(body) else { throw SourceError.message("请求体不是合法 hex") }
                bodyData = d
            } else if req.bodyFormat == "base64" {
                guard let d = B64.decode(body) else { throw SourceError.message("请求体不是合法 base64") }
                bodyData = d
            }
        }

        return Prepared(
            url: finalURL,
            method: req.method,
            headers: headers,
            body: body,
            bodyData: bodyData,
            bodyFormat: req.bodyFormat,
            contentType: req.isJSONBody ? "application/json" : "",
            binary: req.isBinary
        )
    }

    private func sign(_ base: Prepared, base root: String) async throws -> Prepared {
        guard let entry = manifest.signEntry, let u = URLComponents(string: base.url) else { return base }
        var query: [String: String] = [:]
        for item in u.queryItems ?? [] { query[item.name] = item.value ?? "" }

        let reqArg: [String: Any] = [
            "url": base.url,
            "method": base.method,
            "query": query,
            "headers": base.headers,
            "body": base.body,
            "vars": manifest.vars,
            "ctx": ["baseUrl": root, "sourceId": manifest.id]
        ]
        let out = try await callJS(entry, [reqArg])
        guard let map = out as? [String: Any] else {
            throw SourceError.message("\(manifest.name) 的 \(entry) 没返回对象")
        }

        var headers = base.headers
        if let raw = map["headers"] as? [String: Any] {
            for (k, v) in raw {
                let lower = k.lowercased()
                if lower == "host" || lower == "cookie" || lower == "authorization" {
                    throw SourceError.message("\(manifest.name) 的签名脚本试图设置 \(k)，已拒绝")
                }
                if let s = v as? String { headers[k] = s }
            }
        }

        var merged = query
        if let raw = map["query"] as? [String: Any] {
            for (k, v) in raw {
                if let s = v as? String { merged[k] = s }
            }
        }
        var comps = u
        comps.queryItems = merged.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let newURL = comps.url?.absoluteString else {
            throw SourceError.message("签名后的地址不合法")
        }
        if let why = URLGuard.rejection(newURL) {
            throw SourceError.message("签名后的地址被拒绝：\(why)")
        }

        var body = base.body
        var bodyData = base.bodyData
        if let newBody = map["body"] as? String {
            body = newBody
            if base.bodyFormat == "hex" {
                guard let d = Hex.decode(newBody) else { throw SourceError.message("签名后的 hex 不合法") }
                bodyData = d
            } else if base.bodyFormat == "base64" {
                guard let d = B64.decode(newBody) else { throw SourceError.message("签名后的 base64 不合法") }
                bodyData = d
            } else {
                bodyData = nil
            }
        }
        return Prepared(url: newURL, method: base.method, headers: headers, body: body,
                        bodyData: bodyData, bodyFormat: base.bodyFormat,
                        contentType: base.contentType, binary: base.binary)
    }

    // MARK: - JS

    private func callJS(_ entry: String, _ args: [Any]) async throws -> Any {
        do {
            return try await js.call(script: script, entry: entry, args: args)
        } catch {
            AppLog.e("PLUGIN", "\(manifest.id).\(entry) 失败：\(error.localizedDescription)")
            throw SourceError.message("\(manifest.name) 解析失败：\(error.localizedDescription)")
        }
    }

    private func ctx(_ f: FetchResult, video: DramaVideo? = nil) -> [String: Any] {
        var c: [String: Any] = [
            "vars": manifest.vars,
            "baseUrl": currentBase,
            "finalUrl": f.finalURL,
            "sourceId": manifest.id
        ]
        if let video {
            c["dramaId"] = video.dramaId
            c["path"] = video.path
            c["episode"] = video.episode
            c["line"] = video.source
            c["token"] = video.playToken
        }
        return c
    }
}