import Foundation

// MARK: - 基础模型

struct SourceCategory: Identifiable, Hashable, Codable {
    var id: String
    var name: String

    init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

/// 列表条目（对应 4K追剧 的 Drama）
struct Drama: Identifiable, Hashable, Codable {
    var id: String
    var name: String
    var area: String = ""
    var brief: String = ""
    var remark: String = ""
    var year: Int = 0
    var clazz: String = ""
    var stars: Double = 0
    var pic: String = ""
    var sourceId: String = ""

    init(id: String, name: String,
         area: String = "", brief: String = "", remark: String = "",
         year: Int = 0, clazz: String = "", stars: Double = 0,
         pic: String = "", sourceId: String = "") {
        self.id = id
        self.name = name
        self.area = area
        self.brief = brief
        self.remark = remark
        self.year = year
        self.clazz = clazz
        self.stars = stars
        self.pic = pic
        self.sourceId = sourceId
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        area = try c.decodeIfPresent(String.self, forKey: .area) ?? ""
        brief = try c.decodeIfPresent(String.self, forKey: .brief) ?? ""
        remark = try c.decodeIfPresent(String.self, forKey: .remark) ?? ""
        year = try c.decodeIfPresent(Int.self, forKey: .year) ?? 0
        clazz = try c.decodeIfPresent(String.self, forKey: .clazz) ?? ""
        stars = try c.decodeIfPresent(Double.self, forKey: .stars) ?? 0
        pic = try c.decodeIfPresent(String.self, forKey: .pic) ?? ""
        sourceId = try c.decodeIfPresent(String.self, forKey: .sourceId) ?? ""
    }

    var displaySub: String {
        var parts: [String] = []
        if year > 0 { parts.append("\(year)") }
        if !area.isEmpty { parts.append(area) }
        if !remark.isEmpty { parts.append(remark) }
        return parts.joined(separator: " · ")
    }

    /// 跨源换源搜索用的主名。
    var mainName: String {
        let raw = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = raw.rangeOfCharacter(from: CharacterSet(charactersIn: "：:（(【[")) else {
            return raw
        }
        let head = String(raw[raw.startIndex..<first.lowerBound]).trimmingCharacters(in: .whitespaces)
        return head.count >= 2 ? head : raw
    }
}

/// 单集
struct DramaVideo: Identifiable, Hashable, Codable {
    var id: String
    var title: String
    var titleOld: String = ""
    var path: String
    var source: String = ""
    var sourceCn: String = ""
    var episode: Int = 0
    var dramaId: String = ""
    var playToken: String = ""
    var needsResolve: Bool = false
    var isLive: Bool = false

    init(id: String, title: String, titleOld: String = "", path: String,
         source: String = "", sourceCn: String = "", episode: Int = 0,
         dramaId: String = "", playToken: String = "",
         needsResolve: Bool = false, isLive: Bool = false) {
        self.id = id
        self.title = title
        self.titleOld = titleOld
        self.path = path
        self.source = source
        self.sourceCn = sourceCn
        self.episode = episode
        self.dramaId = dramaId
        self.playToken = playToken
        self.needsResolve = needsResolve
        self.isLive = isLive
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        titleOld = try c.decodeIfPresent(String.self, forKey: .titleOld) ?? ""
        path = try c.decodeIfPresent(String.self, forKey: .path) ?? ""
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? ""
        sourceCn = try c.decodeIfPresent(String.self, forKey: .sourceCn) ?? ""
        episode = try c.decodeIfPresent(Int.self, forKey: .episode) ?? 0
        dramaId = try c.decodeIfPresent(String.self, forKey: .dramaId) ?? ""
        playToken = try c.decodeIfPresent(String.self, forKey: .playToken) ?? ""
        needsResolve = try c.decodeIfPresent(Bool.self, forKey: .needsResolve) ?? false
        isLive = try c.decodeIfPresent(Bool.self, forKey: .isLive) ?? false
    }

    var epLabel: String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let ot = titleOld.trimmingCharacters(in: .whitespacesAndNewlines)
        if !ot.isEmpty && Self.isOrdinal(t) { return ot }
        if !t.isEmpty && !Self.isOrdinal(t) { return t }
        if episode > 0 { return "第\(episode)集" }
        return t.isEmpty ? ot : t
    }

    static func isOrdinal(_ s: String) -> Bool {
        if s.isEmpty { return true }
        if s.range(of: "^\\d+$", options: .regularExpression) != nil { return true }
        return s.range(of: "^第\\s*\\d+\\s*[集期话回]$", options: .regularExpression) != nil
    }

    var isDirect: Bool {
        let u = path.lowercased()
        return u.contains(".m3u8") || u.contains(".mp4")
    }
}

/// 详情
struct DramaDetail: Identifiable {
    var id: String
    var name: String
    var area: String = ""
    var brief: String = ""
    var intro: String = ""
    var director: String = ""
    var actor: String = ""
    var remark: String = ""
    var tag: String = ""
    var year: Int = 0
    var stars: Double = 0
    var pic: String = ""
    var videos: [DramaVideo] = []
    var sourceId: String = ""

    /// 按线路聚合，线路内按集数排序；保持原始线路顺序。
    var lines: [SourceLine] {
        var order: [String] = []
        var map: [String: [DramaVideo]] = [:]
        for v in videos {
            let key = v.source
            if map[key] == nil {
                map[key] = []
                order.append(key)
            }
            map[key]?.append(v)
        }
        return order.map { key in
            let list = (map[key] ?? []).sorted { $0.episode < $1.episode }
            let name = list.first?.sourceCn.isEmpty == false ? (list.first?.sourceCn ?? key) : key
            return SourceLine(id: key, name: name.isEmpty ? "线路" : name, videos: list)
        }
    }
}

struct SourceLine: Identifiable, Hashable {
    var id: String
    var name: String
    var videos: [DramaVideo]

    var isDirect: Bool { videos.first?.isDirect ?? false }
    var count: Int { videos.count }
}

/// 播放地址 + 必要请求头
struct PlayTarget {
    var url: String
    var headers: [String: String] = [:]
}

// MARK: - 直播

struct LiveLine: Codable, Hashable, Identifiable {
    var id: String { url }
    var url: String
    var kind: String = ""
    var ua: String = ""
}

struct LiveChannel: Identifiable, Hashable {
    var id: String
    var name: String
    var section: String
    var group: String
    var logo: String
    var lines: [LiveLine]

    var kind: String { lines.first?.kind ?? "" }
}

struct LiveChannelDTO: Decodable {
    var id: String?
    var name: String?
    var url: String?
    var group: String?
    var section: String?
    var logo: String?
    var kind: String?
    var ua: String?
}

// MARK: - 工具

enum TextUtil {
    /// 接口里的简介可能带二次转义的 HTML。
    static func stripHtml(_ s: String) -> String {
        if s.isEmpty { return s }
        var t = s
        for _ in 0..<3 {
            let before = t
            t = t.replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "'")
                .replacingOccurrences(of: "&apos;", with: "'")
                .replacingOccurrences(of: "&nbsp;", with: " ")
                .replacingOccurrences(of: "&amp;", with: "&")
            if t == before { break }
        }
        t = t.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: "</(p|div|li|h[1-6])\\s*>", with: "\n", options: [.regularExpression, .caseInsensitive])
        t = t.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
        let lines = t.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            line.replacingOccurrences(of: "[ \\t\\u{00a0}]+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
        }.filter { !$0.isEmpty }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func looksLikeImage(_ url: String) -> Bool {
        let p = url.trimmingCharacters(in: .whitespaces).lowercased()
        if p.isEmpty { return false }
        let path = p.split(separator: "?").first.map(String.init) ?? p
        for ext in [".jpg", ".jpeg", ".png", ".webp", ".gif", ".bmp"] where path.hasSuffix(ext) {
            return true
        }
        return p.contains("-image.image")
    }

    static func firstInt(_ v: Any?) -> Int {
        if let i = v as? Int { return i }
        if let d = v as? Double { return Int(d) }
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String { return Int(s.trimmingCharacters(in: .whitespaces)) ?? 0 }
        return 0
    }

    static func firstDouble(_ v: Any?) -> Double {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s.trimmingCharacters(in: .whitespaces)) ?? 0 }
        return 0
    }

    static func str(_ v: Any?, _ fallback: String = "") -> String {
        guard let v else { return fallback }
        if let s = v as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? fallback : t
        }
        if let n = v as? NSNumber { return n.stringValue }
        return fallback
    }
}