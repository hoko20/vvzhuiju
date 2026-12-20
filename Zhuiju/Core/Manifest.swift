import Foundation

// MARK: - 请求声明

struct PluginEndpoint {
    var path: String
    var method: String = "GET"
    var query: [String: String] = [:]
    var body: String = ""
    var bodyType: String = "form"     // form / json
    var bodyFormat: String = "text"   // text / hex / base64
    var responseType: String = "text" // text / bin
    var headers: [String: String] = [:]

    var isPost: Bool { method.uppercased() == "POST" }
    var isJSONBody: Bool { bodyType == "json" }
    var isBinary: Bool { responseType == "bin" }

    static func from(_ raw: Any?) -> PluginEndpoint? {
        guard let d = raw as? [String: Any] else { return nil }
        guard let path = d["path"] as? String, !path.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        var method = (d["method"] as? String)?.uppercased() ?? "GET"
        if method != "GET" && method != "POST" { method = "GET" }

        return PluginEndpoint(
            path: path.trimmingCharacters(in: .whitespaces),
            method: method,
            query: stringMap(d["query"]),
            body: d["body"] as? String ?? "",
            bodyType: (d["bodyType"] as? String) == "json" ? "json" : "form",
            bodyFormat: {
                let f = d["bodyFormat"] as? String
                return (f == "hex" || f == "base64") ? f! : "text"
            }(),
            responseType: (d["responseType"] as? String) == "bin" ? "bin" : "text",
            headers: stringMap(d["headers"])
        )
    }

    static func stringMap(_ raw: Any?) -> [String: String] {
        guard let d = raw as? [String: Any] else { return [:] }
        var out: [String: String] = [:]
        for (k, v) in d {
            if let s = v as? String { out[k] = s }
        }
        return out
    }
}

// MARK: - 清单

struct PluginManifest: Identifiable {
    var id: String
    var name: String
    var baseUrl: String
    var baseUrlFallbacks: [String] = []
    var script: String
    var categories: [SourceCategory] = []
    var description: String = ""
    var group: String = ""
    var lineNameCn: [String: String] = [:]
    var preferDirectLine: Bool = true
    var derivePlayIndex: Bool = false
    var batchDetail: Bool = false
    var expandLines: Bool = false
    var dropIndirectLines: Bool = false
    var searchUnsupported: Bool = false
    var cookieJar: Bool = false
    var listYearFilter: Bool = false
    var bootstrap: PluginEndpoint?
    var vars: [String: String] = [:]
    var defaultHeaders: [String: String] = [:]
    var home: PluginEndpoint?
    var list: PluginEndpoint?
    var search: PluginEndpoint?
    var detail: PluginEndpoint?
    var resolve: PluginEndpoint?
    var resolveLine: PluginEndpoint?
    var signEntry: String?
    var enabled: Bool = true
    var version: Int = 0
    var disabledReason: String = ""

    var baseCandidates: [String] {
        var out = [baseUrl]
        for b in baseUrlFallbacks where !out.contains(b) { out.append(b) }
        return out
    }

    var canBrowse: Bool { !categories.isEmpty && (list != nil || home != nil) }
    var canSearch: Bool { search != nil }
    var groupTitle: String { group.isEmpty ? "采集站（直连）" : group }
    var needsProxy: Bool { groupTitle == "需系统代理" }

    static func from(_ raw: Any?) -> PluginManifest? {
        guard let d = raw as? [String: Any],
              let id = d["id"] as? String,
              let name = d["name"] as? String,
              let baseUrl = d["baseUrl"] as? String,
              let script = d["script"] as? String else { return nil }

        var cats: [SourceCategory] = []
        if let arr = d["categories"] as? [Any] {
            for item in arr {
                if let c = item as? [String: Any], let n = c["name"] as? String, !n.isEmpty {
                    let cid = (c["id"] as? String) ?? ""
                    cats.append(SourceCategory(id: cid, name: n))
                } else if let s = item as? String, !s.isEmpty {
                    cats.append(SourceCategory(id: s, name: s))
                }
            }
        }

        var fallbacks: [String] = []
        if let arr = d["baseUrlFallbacks"] as? [Any] {
            for f in arr {
                if let s = f as? String, !s.trimmingCharacters(in: .whitespaces).isEmpty,
                   validateBaseUrl(s) == nil, !fallbacks.contains(s) {
                    fallbacks.append(s)
                }
            }
        }

        let sign = (d["signEntry"] as? String)?.trimmingCharacters(in: .whitespaces)
        return PluginManifest(
            id: id,
            name: name,
            baseUrl: baseUrl,
            baseUrlFallbacks: fallbacks,
            script: script,
            categories: cats,
            description: d["description"] as? String ?? "",
            group: (d["group"] as? String ?? "").trimmingCharacters(in: .whitespaces),
            lineNameCn: PluginEndpoint.stringMap(d["lineNameCn"]),
            preferDirectLine: bool(d["preferDirectLine"], true),
            derivePlayIndex: bool(d["derivePlayIndex"], false),
            batchDetail: bool(d["batchDetail"], false),
            expandLines: bool(d["expandLines"], false),
            dropIndirectLines: bool(d["dropIndirectLines"], false),
            searchUnsupported: bool(d["searchUnsupported"], false),
            cookieJar: bool(d["cookieJar"], false),
            listYearFilter: bool(d["listYearFilter"], false),
            bootstrap: PluginEndpoint.from(d["bootstrap"]),
            vars: PluginEndpoint.stringMap(d["vars"]),
            defaultHeaders: PluginEndpoint.stringMap(d["defaultHeaders"]),
            home: PluginEndpoint.from(d["home"]),
            list: PluginEndpoint.from(d["list"]),
            search: PluginEndpoint.from(d["search"]),
            detail: PluginEndpoint.from(d["detail"]),
            resolve: PluginEndpoint.from(d["resolve"]),
            resolveLine: PluginEndpoint.from(d["resolveLine"]),
            signEntry: (sign?.isEmpty == false) ? sign : nil,
            enabled: bool(d["enabled"], true),
            version: intValue(d["version"]),
            disabledReason: d["disabledReason"] as? String ?? ""
        )
    }

    func validate() -> String? {
        if id.trimmingCharacters(in: .whitespaces).isEmpty { return "id 为空" }
        if id.count > 40 { return "id 过长（\(id)）" }
        if id.range(of: "^[a-z0-9_-]+$", options: .regularExpression) == nil {
            return "id 只能是小写字母/数字/下划线/连字符（\(id)）"
        }
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return "name 为空（\(id)）" }
        if script.trimmingCharacters(in: .whitespaces).isEmpty { return "script 为空（\(id)）" }
        if let e = Self.validateBaseUrl(baseUrl) { return "\(id): \(e)" }
        if let sign = signEntry, sign.range(of: "^[A-Za-z_$][A-Za-z0-9_$]*$", options: .regularExpression) == nil {
            return "\(id): signEntry 必须是合法函数名（\(sign)）"
        }
        if !canBrowse && !canSearch { return "\(id): 既没有分类列表也没有搜索" }
        for req in [bootstrap, home, list, search, detail, resolve, resolveLine].compactMap({ $0 }) {
            for k in req.headers.keys {
                let lower = k.lowercased()
                if lower == "host" || lower == "cookie" || lower == "authorization" {
                    return "\(id): 请求头不允许出现 \(k)"
                }
            }
        }
        for k in defaultHeaders.keys {
            let lower = k.lowercased()
            if lower == "host" || lower == "cookie" || lower == "authorization" {
                return "\(id): 默认请求头不允许出现 \(k)"
            }
        }
        return nil
    }

    static func validateBaseUrl(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return "baseUrl 为空" }
        if t.count > 200 { return "baseUrl 过长" }
        guard let u = URLComponents(string: t) else { return "baseUrl 不是合法 URL（\(s)）" }
        guard let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return "baseUrl 只允许 http/https（\(s)）"
        }
        if u.host?.isEmpty ?? true { return "baseUrl 没有主机名（\(s)）" }
        if !(u.user?.isEmpty ?? true) || !(u.password?.isEmpty ?? true) {
            return "baseUrl 不允许带用户名密码（\(s)）"
        }
        return nil
    }

    private static func bool(_ v: Any?, _ fallback: Bool) -> Bool {
        if let b = v as? Bool { return b }
        if let n = v as? NSNumber { return n.boolValue }
        return fallback
    }

    private static func intValue(_ v: Any?) -> Int {
        if let i = v as? Int { return i }
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String { return Int(s) ?? 0 }
        return 0
    }
}