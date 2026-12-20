import Foundation

/// 直接填接口地址就能用的 MacCMS（苹果 CMS）采集源。
/// 对应 4K追剧 里的「采集站」——不写脚本，只发标准请求。
final class MacCMSSource: VideoSource {
    let id: String
    let name: String
    let api: String
    private let userHeaders: [String: String]

    private var cachedCategories: [SourceCategory] = []

    init(id: String, name: String, api: String) {
        self.id = id
        self.name = name
        self.api = Self.normalize(api)
        self.userHeaders = [
            "User-Agent": FetchUtil.defaultUA,
            "Referer": Self.origin(of: self.api)
        ]
    }

    var group: String { "自建" }
    var desc: String { "MacCMS 采集接口 · \(api)" }
    var isCustom: Bool { true }
    var categories: [SourceCategory] {
        cachedCategories.isEmpty ? [SourceCategory(id: "", name: "推荐")] : cachedCategories
    }

    /// 首次选中该源时补拉分类（失败就保留「推荐」）。
    func ensureCategories() async {
        if !cachedCategories.isEmpty { return }
        _ = try? await loadCategories()
    }
    var headers: [String: String] { userHeaders }

    func list(categoryId: String, page: Int) async throws -> [Drama] {
        if cachedCategories.isEmpty { _ = try? await loadCategories() }
        var query = "ac=videolist&pg=\(page)"
        if !categoryId.isEmpty { query += "&t=\(FetchUtil.percent(categoryId))" }
        return try await requestList(query)
    }

    func search(keyword: String, page: Int) async throws -> [Drama] {
        let q = "ac=videolist&wd=\(FetchUtil.percent(keyword))&pg=\(page)"
        return try await requestList(q)
    }

    func detail(id: String) async throws -> DramaDetail {
        let url = api + (api.contains("?") ? "&" : "?") + "ac=detail&ids=\(FetchUtil.percent(id))"
        let json = try await getJSON(url)
        guard let item = (json["list"] as? [Any])?.first as? [String: Any] else {
            throw SourceError.message("\(name) 没有返回详情")
        }

        let froms = FetchUtil.str(item["vod_play_from"]).components(separatedBy: "$$$")
        let urls = FetchUtil.str(item["vod_play_url"]).components(separatedBy: "$$$")
        var videos: [DramaVideo] = []

        for (li, groupRaw) in urls.enumerated() {
            let flag = li < froms.count && !froms[li].isEmpty ? froms[li] : "线路\(li + 1)"
            let eps = groupRaw.components(separatedBy: "#")
            for (ei, raw) in eps.enumerated() {
                let parts = raw.components(separatedBy: "$")
                guard parts.count >= 2 else { continue }
                let title = parts[0].trimmingCharacters(in: .whitespaces)
                let link = parts.dropFirst().joined(separator: "$").trimmingCharacters(in: .whitespaces)
                if link.isEmpty { continue }
                videos.append(DramaVideo(
                    id: "\(id)_\(li)_\(ei)",
                    title: title.isEmpty ? "第\(ei + 1)集" : title,
                    path: link,
                    source: flag,
                    sourceCn: Self.lineName(flag),
                    episode: ei + 1,
                    dramaId: id,
                    needsResolve: false
                ))
            }
        }

        return DramaDetail(
            id: id,
            name: FetchUtil.str(item["vod_name"]),
            area: FetchUtil.str(item["vod_area"]),
            brief: TextUtil.stripHtml(FetchUtil.str(item["vod_blurb"] ?? item["vod_content"])),
            intro: TextUtil.stripHtml(FetchUtil.str(item["vod_content"])),
            director: FetchUtil.str(item["vod_director"]),
            actor: FetchUtil.str(item["vod_actor"]),
            remark: FetchUtil.str(item["vod_remarks"]),
            tag: FetchUtil.str(item["vod_class"]),
            year: FetchUtil.int(item["vod_year"]),
            stars: FetchUtil.double(item["vod_score"]),
            pic: FetchUtil.str(item["vod_pic"]),
            videos: videos,
            sourceId: self.id
        )
    }

    func resolve(_ video: DramaVideo) async throws -> PlayTarget {
        if video.path.lowercased().contains(".m3u8") || video.path.lowercased().contains(".mp4") {
            return PlayTarget(url: video.path, headers: userHeaders)
        }
        if let derived = FetchUtil.derivePlayIndex(video.path) {
            return PlayTarget(url: derived, headers: userHeaders)
        }
        return PlayTarget(url: video.path, headers: userHeaders)
    }

    // MARK: - 内部

    private func loadCategories() async throws -> [SourceCategory] {
        let url = api + (api.contains("?") ? "&" : "?") + "ac=list"
        let json = try await getJSON(url)
        var out: [SourceCategory] = [SourceCategory(id: "", name: "推荐")]
        for raw in (json["class"] as? [Any]) ?? [] {
            guard let c = raw as? [String: Any] else { continue }
            let cid = FetchUtil.str(c["type_id"])
            let cname = FetchUtil.str(c["type_name"])
            if !cname.isEmpty { out.append(SourceCategory(id: cid, name: cname)) }
        }
        cachedCategories = out
        return out
    }

    private func requestList(_ query: String) async throws -> [Drama] {
        let url = api + (api.contains("?") ? "&" : "?") + query
        let json = try await getJSON(url)
        var out: [Drama] = []
        for raw in (json["list"] as? [Any]) ?? [] {
            guard let d = raw as? [String: Any] else { continue }
            let did = FetchUtil.str(d["vod_id"])
            let dname = FetchUtil.str(d["vod_name"])
            if did.isEmpty || dname.isEmpty { continue }
            out.append(Drama(
                id: did, name: dname,
                area: FetchUtil.str(d["vod_area"]),
                brief: TextUtil.stripHtml(FetchUtil.str(d["vod_blurb"] ?? d["vod_content"])),
                remark: FetchUtil.str(d["vod_remarks"]),
                year: FetchUtil.int(d["vod_year"]),
                clazz: FetchUtil.str(d["type_name"] ?? d["vod_class"]),
                stars: FetchUtil.double(d["vod_score"]),
                pic: FetchUtil.str(d["vod_pic"]),
                sourceId: id
            ))
        }
        return out
    }

    private func getJSON(_ url: String) async throws -> [String: Any] {
        let resp = try await NetClient.shared.fetch(NetRequest(url: url, method: "GET", headers: userHeaders))
        guard let data = resp.text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SourceError.message("\(name) 返回的不是 JSON")
        }
        if let code = obj["code"] as? Int, code != 1, (obj["list"] == nil) {
            throw SourceError.message("\(name)：\(FetchUtil.str(obj["msg"], "接口返回错误"))")
        }
        return obj
    }

    static func normalize(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return s }
        if s.hasSuffix("/") { s.removeLast() }
        if !s.lowercased().contains("api.php") {
            s += "/api.php/provide/vod"
        }
        if s.lowercased().hasSuffix("provide/vod") { s += "/" }
        return s
    }

    static func origin(of url: String) -> String {
        guard let c = URLComponents(string: url), let host = c.host else { return url }
        return "\(c.scheme ?? "https")://\(host)"
    }

    static func lineName(_ flag: String) -> String {
        let map = [
            "bfzym3u8": "暴风线路", "lzm3u8": "量子线路", "jsyun": "极速云",
            "wjm3u8": "无尽线路", "ffm3u8": "非凡线路", "dyttm3u8": "电影天堂",
            "sdm3u8": "闪电线路", "hnm3u8": "红牛线路", "kuaikan": "快看线路"
        ]
        return map[flag] ?? flag
    }
}