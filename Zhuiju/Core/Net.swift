import Foundation
import UIKit
import Foundation

// MARK: - 错误

enum NetError: LocalizedError {
    case invalidURL(String)
    case blocked(String)
    case status(Int, String?)
    case tooLarge(Int)
    case network(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .invalidURL(let u): return "地址不合法：\(u)"
        case .blocked(let why): return why
        case .status(let code, let detail):
            if let detail, !detail.isEmpty { return "HTTP \(code)：\(detail)" }
            return "HTTP \(code)"
        case .tooLarge(let kb): return "响应过大（\(kb)KB）"
        case .network(let msg): return "网络不可用：\(msg)"
        case .cancelled: return "已取消"
        }
    }

    var isNetworkLevel: Bool {
        if case .network = self { return true }
        return false
    }
}

// MARK: - 请求 / 响应

struct NetRequest {
    var url: String
    var method: String = "GET"
    var headers: [String: String] = [:]
    var body: Data? = nil
    var timeout: TimeInterval = 20
}

struct NetResponse {
    var url: String
    var status: Int
    var headers: [String: String]
    var data: Data
    var text: String
    var isBase64: Bool
}

// MARK: - 地址安全

enum URLGuard {
    static let loopbackAllowedForTest = false

    static func rejection(_ raw: String) -> String? {
        guard let u = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return "不是合法 URL"
        }
        guard let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return "只允许 http/https（实际 \(u.scheme ?? "空")）"
        }
        guard let host = u.host?.lowercased(), !host.isEmpty else { return "缺少主机名" }

        if loopbackAllowedForTest && (host == "127.0.0.1" || host == "localhost") { return nil }
        if host == "localhost" || host == "localhost.localdomain" { return "不允许访问本机" }
        if host == "::1" || host == "::" || host.hasPrefix("fe80:") || host.hasPrefix("fc") || host.hasPrefix("fd") {
            return "不允许访问内网 IPv6 地址"
        }
        if let v4 = parseIPv4(host) {
            if v4[0] == 127 { return "不允许访问本机回环地址" }
            if v4[0] == 10 { return "不允许访问内网地址" }
            if v4[0] == 192 && v4[1] == 168 { return "不允许访问内网地址" }
            if v4[0] == 172 && v4[1] >= 16 && v4[1] <= 31 { return "不允许访问内网地址" }
            if v4[0] == 169 && v4[1] == 254 { return "不允许访问链路本地地址" }
            if v4[0] == 0 { return "不允许访问 0.0.0.0" }
        }
        return nil
    }

    private static func parseIPv4(_ host: String) -> [Int]? {
        let parts = host.split(separator: ".")
        guard parts.count == 4 else { return nil }
        var out: [Int] = []
        for p in parts {
            guard let n = Int(p), n >= 0, n <= 255 else { return nil }
            out.append(n)
        }
        return out
    }
}

// MARK: - Cookie

final class CookieJar {
    private var store: [String: [String: String]] = [:]
    private let lock = NSLock()

    func header(for url: String) -> String? {
        guard let host = URLComponents(string: url)?.host?.lowercased() else { return nil }
        lock.lock(); defer { lock.unlock() }
        guard let cookies = store[host], !cookies.isEmpty else { return nil }
        return cookies.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
    }

    func absorb(url: String, setCookie: String?) {
        guard let setCookie, !setCookie.isEmpty,
              let u = URL(string: url), let host = u.host?.lowercased() else { return }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": setCookie], for: u)
        guard !cookies.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        var bag = store[host] ?? [:]
        for c in cookies {
            bag[c.name] = c.value
        }
        store[host] = bag
    }

    func reset() {
        lock.lock(); store.removeAll(); lock.unlock()
    }
}

// MARK: - 客户端

final class RedirectStopper: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

final class NetClient {
    static let shared = NetClient()

    private let stopper = RedirectStopper()
    private lazy var session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = 12
        cfg.timeoutIntervalForResource = 25
        cfg.httpMaximumConnectionsPerHost = 8
        return URLSession(configuration: cfg, delegate: stopper, delegateQueue: nil)
    }()

    private let maxBody = 5 * 1024 * 1024

    func fetchRaw(_ req: NetRequest) async throws -> NetResponse {
        var url = req.url
        var method = req.method.uppercased()
        var body = req.body

        for hop in 0...3 {
            if let why = URLGuard.rejection(url) {
                throw NetError.blocked("拒绝请求：\(why)")
            }
            guard let u = URL(string: url) else { throw NetError.invalidURL(url) }

            var request = URLRequest(url: u)
            request.httpMethod = method
            request.timeoutInterval = req.timeout
            for (k, v) in req.headers {
                request.setValue(v, forHTTPHeaderField: k)
            }
            if method == "POST" {
                request.httpBody = body
            }

            let (data, response): (Data, URLResponse)
            do {
                (data, response) = try await session.data(for: request)
            } catch {
                if (error as NSError).code == NSURLErrorCancelled { throw NetError.cancelled }
                throw NetError.network(error.localizedDescription)
            }

            guard let http = response as? HTTPURLResponse else {
                throw NetError.network("响应不是 HTTP")
            }
            let headers = Self.flatHeaders(http)

            if (300..<400).contains(http.statusCode) {
                guard let loc = headers["location"] ?? headers["Location"], !loc.isEmpty else {
                    throw NetError.status(http.statusCode, nil)
                }
                guard let base = URL(string: url) else { throw NetError.invalidURL(url) }
                url = URL(string: loc, relativeTo: base)?.absoluteString ?? loc
                if [301, 302, 303].contains(http.statusCode) {
                    method = "GET"
                    body = nil
                }
                if hop == 3 { throw NetError.status(http.statusCode, "重定向次数过多") }
                continue
            }

if !(200..<300).contains(http.statusCode) {
                let text = Self.decodeText(data, contentType: headers["content-type"])
                return NetResponse(url: url, status: http.statusCode, headers: headers,
                                   data: data, text: text, isBase64: false)
            }

            if data.count > maxBody {
                throw NetError.tooLarge(data.count / 1024)
            }

            let text = Self.decodeText(data, contentType: headers["content-type"])
            return NetResponse(url: url, status: http.statusCode, headers: headers,
                               data: data, text: text, isBase64: false)
        }
        throw NetError.network("重定向次数过多")
    }

    /// 带状态校验的便捷入口。
    func fetch(_ req: NetRequest) async throws -> NetResponse {
        let r = try await fetchRaw(req)
        guard (200..<300).contains(r.status) else {
            throw NetError.status(r.status, Self.errorDetail(r.text))
        }
        return r
    }

    static func flatHeaders(_ http: HTTPURLResponse) -> [String: String] {
        var out: [String: String] = [:]
        for (k, v) in http.allHeaderFields {
            let key = String(describing: k).lowercased()
            out[key] = String(describing: v)
        }
        return out
    }

    static func decodeText(_ data: Data, contentType: String?) -> String {
        let ct = (contentType ?? "").lowercased()
        var charset = "utf-8"
        if let r = ct.range(of: "charset=([a-zA-Z0-9_\\-]+)", options: .regularExpression) {
            charset = String(ct[r]).replacingOccurrences(of: "charset=", with: "")
        }
        if charset.contains("gb") || charset.contains("gbk") || charset.contains("gb2312") {
            return decodeGB(data) ?? String(data: data, encoding: .utf8) ?? ""
        }
        if let s = String(data: data, encoding: .utf8) { return s }
        if let s = decodeGB(data) { return s }
        return String(data: data, encoding: .isoLatin1) ?? ""
    }

    static func decodeGB(_ data: Data) -> String? {
        let enc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        return String(data: data, encoding: String.Encoding(rawValue: enc))
    }

    static func errorDetail(_ body: String) -> String? {
        guard !body.isEmpty, let data = body.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        for key in ["message", "msg", "error_message", "detail"] {
            if let s = obj[key] as? String {
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty {
                    return t.count > 80 ? String(t.prefix(80)) + "…" : t
                }
            }
        }
        return nil
    }
}

// MARK: - 图片（可以带 Referer）

final class ImageCache {
    static let shared = ImageCache()
    private let cache = NSCache<NSString, UIImage>()
    private var tasks: [String: Task<UIImage?, Never>] = [:]
    private let lock = NSLock()

    func cached(_ key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func load(url: String, headers: [String: String]) async -> UIImage? {
        if let img = cached(url) { return img }
        lock.lock()
        if let t = tasks[url] {
            lock.unlock()
            return await t.value
        }
        let task = Task<UIImage?, Never> { [weak self] in
            guard let u = URL(string: url) else { return nil }
            var req = URLRequest(url: u)
            req.timeoutInterval = 15
            for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
            guard let (data, _) = try? await URLSession.shared.data(for: req),
                  let img = UIImage(data: data) else { return nil }
            self?.cache.setObject(img, forKey: url as NSString)
            return img
        }
        tasks[url] = task
        lock.unlock()
        let img = await task.value
        lock.lock(); tasks[url] = nil; lock.unlock()
        return img
    }
}
