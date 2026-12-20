import Foundation

enum SourceError: LocalizedError {
    case message(String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .message(let m): return m
        case .network(let m): return "网络不可用：\(m)"
        }
    }
}

protocol VideoSource: AnyObject, Identifiable {
    var id: String { get }
    var name: String { get }
    var group: String { get }
    var desc: String { get }
    var categories: [SourceCategory] { get }
    var needsProxy: Bool { get }
    var supportsSearch: Bool { get }
    var searchUnsupportedHint: String? { get }
    var isCustom: Bool { get }
    var isPlugin: Bool { get }
    var headers: [String: String] { get }

    func list(categoryId: String, page: Int) async throws -> [Drama]
    func search(keyword: String, page: Int) async throws -> [Drama]
    func detail(id: String) async throws -> DramaDetail
    func resolve(_ video: DramaVideo) async throws -> PlayTarget
}

extension VideoSource {
    var needsProxy: Bool { group == "需系统代理" }
    var supportsSearch: Bool { true }
    var searchUnsupportedHint: String? { nil }
    var isCustom: Bool { false }
    var isPlugin: Bool { false }
    var headers: [String: String] { [:] }
}

enum SourceGroup {
    static let order = ["常用", "采集站（直连）", "网页模板（直连）", "需系统代理", "自建"]
}

/// 所有源的公共工具
enum FetchUtil {
    static let defaultUA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"

    static func percent(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    static func fill(_ tpl: String, _ params: [String: String]) -> String {
        var out = tpl
        for (k, v) in params {
            out = out.replacingOccurrences(of: "{\(k)}", with: v)
        }
        return out
    }

    static func jsonEscape(_ s: String) -> String {
        var out = ""
        for ch in s.unicodeScalars {
            switch ch {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if ch.value < 0x20 {
                    out += String(format: "\\u%04x", ch.value)
                } else {
                    out.unicodeScalars.append(ch)
                }
            }
        }
        return out
    }

    static func fillJSON(_ tpl: String, _ params: [String: String]) -> String {
        var out = tpl
        for (k, v) in params {
            out = out.replacingOccurrences(of: "{\(k)}", with: jsonEscape(v))
        }
        return out
    }

    /// `/play/<token>` → `/play/<token>/index.m3u8`
    static func derivePlayIndex(_ page: String) -> String? {
        guard let u = URLComponents(string: page.trimmingCharacters(in: .whitespaces)),
              let host = u.host, !host.isEmpty else { return nil }
        let p = u.path.lowercased()
        if p.contains(".m3u8") || p.contains(".mp4") { return nil }
        let segs = u.path.split(separator: "/").map(String.init)
        guard segs.count == 2, segs[0] == "play" else { return nil }
        let port = u.port.map { ":\($0)" } ?? ""
        return "\(u.scheme ?? "https")://\(host)\(port)/play/\(segs[1])/index.m3u8"
    }

    static func dict(_ v: Any?) -> [String: Any]? { v as? [String: Any] }
    static func array(_ v: Any?) -> [Any]? { v as? [Any] }
    static func str(_ v: Any?, _ fallback: String = "") -> String { TextUtil.str(v, fallback) }
    static func int(_ v: Any?) -> Int { TextUtil.firstInt(v) }
    static func double(_ v: Any?) -> Double { TextUtil.firstDouble(v) }
}