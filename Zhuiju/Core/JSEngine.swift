import Foundation
import JavaScriptCore

enum JSError: LocalizedError {
    case load(String)
    case call(String)
    case result(String)

    var errorDescription: String? {
        switch self {
        case .load(let m): return "装载脚本失败：\(m)"
        case .call(let m): return m
        case .result(let m): return m
        }
    }
}

/// 每个源一份 JavaScriptCore 上下文，串行执行，脚本只编译一次。
final class JSEngine {
    private let queue = DispatchQueue(label: "zhuiju.js", qos: .userInitiated)
    private var context: JSContext?
    private var loadedSignature = ""
    private var hostCalls = 0
    private let maxHostCalls = 5000
    private let sourceID: String

    init(sourceID: String) {
        self.sourceID = sourceID
    }

    func call(script: String, entry: String, args: [Any]) async throws -> Any {
        try await withCheckedThrowingContinuation { cont in
            queue.async {
                do {
                    let value = try self.callSync(script: script, entry: entry, args: args)
                    cont.resume(returning: value)
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    private func callSync(script: String, entry: String, args: [Any]) throws -> Any {
        if Self.looksLikeInfiniteLoop(script) {
            throw JSError.load("脚本含疑似死循环，已拒绝执行")
        }
        let ctx = try ensureContext()
        hostCalls = 0

        let sig = "\(script.count):\(script.hashValue)"
        if sig != loadedSignature {
            _ = ctx.evaluateScript(script, withSourceURL: URL(string: "plugin.js"))
            if let ex = ctx.exception {
                let msg = ex.toString() ?? "未知错误"
                ctx.exception = nil
                throw JSError.load(msg)
            }
            loadedSignature = sig
        }

        let argsData = try JSONSerialization.data(withJSONObject: args, options: [])
        let argsJSON = String(data: argsData, encoding: .utf8) ?? "[]"
        let code = """
        (function(){
          var __r = \(entry).apply(null, JSON.parse(\(Self.jsQuote(argsJSON))));
          if (__r && typeof __r.then === "function") {
            throw new Error("__PLUGIN_ASYNC_ENTRY__");
          }
          return typeof __r === 'string' ? __r : JSON.stringify(__r);
        })()
        """
        let result = ctx.evaluateScript(code)
        if let ex = ctx.exception {
            let msg = ex.toString() ?? "未知错误"
            ctx.exception = nil
            if msg.contains("__PLUGIN_ASYNC_ENTRY__") {
                throw JSError.call("\(entry) 返回了 Promise，插件入口必须是同步函数")
            }
            throw JSError.call(msg)
        }
        guard let result, !result.isUndefined, !result.isNull else {
            throw JSError.result("\(entry) 没有返回值")
        }
        let text = result.toString() ?? ""
        guard !text.isEmpty else { throw JSError.result("\(entry) 返回空") }
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            throw JSError.result("\(entry) 没有返回合法 JSON")
        }
        AppLog.i("JS", "\(sourceID).\(entry) ok, \(text.count)B, hostCalls=\(hostCalls)")
        return obj
    }

    private func ensureContext() throws -> JSContext {
        if let context { return context }
        guard let ctx = JSContext() else { throw JSError.load("JSContext 创建失败") }
        ctx.exceptionHandler = { _, ex in
            AppLog.e("JS", "exception: \(ex?.toString() ?? "unknown")")
        }

        let block: @convention(block) (String, String) -> String = { [weak self] fn, argsJSON in
            guard let self else { return "{\"__err\":\"引擎已释放\"}" }
            self.hostCalls += 1
            if self.hostCalls > self.maxHostCalls {
                return "{\"__err\":\"host 调用次数超出上限\"}"
            }
            return self.dispatch(fn, argsJSON)
        }
        ctx.setObject(unsafeBitCast(block, to: AnyObject.self), forKeyedSubscript: "hostCall" as NSString)
        ctx.evaluateScript(Self.hostShim, withSourceURL: URL(string: "host_api.js"))
        if let ex = ctx.exception {
            throw JSError.load("host 注入失败：\(ex.toString() ?? "")")
        }
        context = ctx
        return ctx
    }

    private func dispatch(_ fn: String, _ argsJSON: String) -> String {
        var args: [String: Any] = [:]
        if let data = argsJSON.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            args = obj
        }
        do {
            let value = try HostAPI.call(fn, args)
            return HostAPI.encode(value)
        } catch {
            return HostAPI.encode(["__err": error.localizedDescription])
        }
    }

    static func jsQuote(_ s: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [s], options: []),
              let text = String(data: data, encoding: .utf8) else { return "\"\"" }
        return String(text.dropFirst().dropLast())
    }

    static func looksLikeInfiniteLoop(_ script: String) -> Bool {
        var s = script
        s = s.replacingOccurrences(of: "//[^\\n]*", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "/\\*[\\s\\S]*?\\*/", with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: "'(?:[^'\\\\]|\\\\.)*'", with: "''", options: .regularExpression)
        s = s.replacingOccurrences(of: "\"(?:[^\"\\\\]|\\\\.)*\"", with: "\"\"", options: .regularExpression)
        if s.range(of: "for\\s*\\(\\s*;\\s*;\\s*\\)", options: .regularExpression) != nil { return true }
        if s.range(of: "while\\s*\\(\\s*(?:true|1|!!1)\\s*\\)", options: .regularExpression) != nil { return true }
        return false
    }

    static let hostShim = """
    var host = (function () {
      var NAMES = ["md5","sha1","sha256","hmac","aesEcbEncrypt","aesEcbDecrypt",
        "aesCbcEncrypt","aesCbcDecrypt","rsaEncrypt","b64e","b64d","hex","unhex",
        "xml2json","randomHex","randomAlnum"];
      var budget = 5000;
      function call(fn, args) {
        if (budget-- <= 0) throw new Error('host 调用次数超出上限（5000 次）');
        var raw = hostCall(fn, JSON.stringify(args || {}));
        var v = JSON.parse(raw);
        if (v && typeof v === 'object' && !Array.isArray(v) &&
            typeof v.__err === 'string') {
          throw new Error('host.' + fn + ' 失败：' + v.__err);
        }
        return v;
      }
      function str(v) { return v === undefined || v === null ? '' : String(v); }
      return {
        md5: function (s) { return call('md5', { s: str(s) }); },
        sha1: function (s) { return call('sha1', { s: str(s) }); },
        sha256: function (s) { return call('sha256', { s: str(s) }); },
        hmac: function (algo, key, msg) { return call('hmac', { algo: str(algo), key: str(key), msg: str(msg) }); },
        aesEcbEncrypt: function (o) { return call('aesEcbEncrypt', o); },
        aesEcbDecrypt: function (o) { return call('aesEcbDecrypt', o); },
        aesCbcEncrypt: function (o) { return call('aesCbcEncrypt', o); },
        aesCbcDecrypt: function (o) { return call('aesCbcDecrypt', o); },
        rsaEncrypt: function (o) { return call('rsaEncrypt', o); },
        b64e: function (s, fmt) { return call('b64e', { s: str(s), fmt: fmt || 'utf8' }); },
        b64d: function (s, outFmt) { return call('b64d', { s: str(s), outFmt: outFmt || 'utf8' }); },
        hex: function (s, fmt) { return call('hex', { s: str(s), fmt: fmt || 'utf8' }); },
        unhex: function (s, outFmt) { return call('unhex', { s: str(s), outFmt: outFmt || 'utf8' }); },
        xml2json: function (xml) { return call('xml2json', { xml: str(xml) }); },
        randomHex: function (n) { return call('randomHex', { bytes: n || 8 }); },
        randomAlnum: function (n) { return call('randomAlnum', { n: n || 8 }); },
        available: function (name) { return NAMES.indexOf(name) >= 0; },
        names: function () { return NAMES.slice(); }
      };
    })();
    1
    """
}

// MARK: - 宿主函数

enum HostAPI {
    static func call(_ fn: String, _ a: [String: Any]) throws -> Any {
        func s(_ key: String, _ def: String = "") -> String {
            if let v = a[key] as? String { return v }
            if let n = a[key] as? NSNumber { return n.stringValue }
            return def
        }
        func dec(_ v: String, _ fmt: String) throws -> Data {
            switch fmt {
            case "hex":
                guard let d = Hex.decode(v) else { throw JSError.call("不是合法的 hex") }
                return d
            case "base64":
                guard let d = B64.decode(v) else { throw JSError.call("不是合法的 base64") }
                return d
            default:
                return Data(v.utf8)
            }
        }
        func enc(_ d: Data, _ fmt: String) -> String {
            switch fmt {
            case "hex": return Hex.encode(d)
            case "base64": return B64.encode(d)
            default: return String(data: d, encoding: .utf8) ?? ""
            }
        }

        switch fn {
        case "md5": return Crypto.md5(s("s"))
        case "sha1": return Crypto.sha1(s("s"))
        case "sha256": return Crypto.sha256(s("s"))
        case "hmac": return Crypto.hmac(s("algo", "sha256"), key: s("key"), msg: s("msg"))

        case "aesEcbEncrypt":
            let key = try dec(s("key"), s("keyFmt", "utf8"))
            let plain = try dec(s("plain"), s("plainFmt", "utf8"))
            guard let out = Crypto.aesEcbEncrypt(key: key, data: plain) else { throw JSError.call("AES 加密失败") }
            return enc(out, s("outFmt", "base64"))
        case "aesEcbDecrypt":
            let key = try dec(s("key"), s("keyFmt", "utf8"))
            let cipher = try dec(s("cipherText", s("cipher")), s("inFmt", "base64"))
            guard let out = Crypto.aesEcbDecrypt(key: key, data: cipher) else { throw JSError.call("AES 解密失败") }
            return enc(out, s("outFmt", "utf8"))
        case "aesCbcEncrypt":
            let key = try dec(s("key"), s("keyFmt", "utf8"))
            let iv = try dec(s("iv"), s("ivFmt", "utf8"))
            guard iv.count == 16 else { throw JSError.call("IV 必须是 16 字节（实际 \(iv.count)）") }
            let plain = try dec(s("plain"), s("plainFmt", "utf8"))
            guard let out = Crypto.aesCbcEncrypt(key: key, iv: iv, data: plain) else { throw JSError.call("AES 加密失败") }
            return enc(out, s("outFmt", "base64"))
        case "aesCbcDecrypt":
            let key = try dec(s("key"), s("keyFmt", "utf8"))
            let iv = try dec(s("iv"), s("ivFmt", "utf8"))
            guard iv.count == 16 else { throw JSError.call("IV 必须是 16 字节（实际 \(iv.count)）") }
            let cipherStr = (a["cipherText"] as? String) ?? (a["cipher"] as? String) ?? ""
            let cipher = try dec(cipherStr, s("inFmt", "base64"))
            guard let out = Crypto.aesCbcDecrypt(key: key, iv: iv, data: cipher) else { throw JSError.call("AES 解密失败") }
            return enc(out, s("outFmt", "utf8"))

        case "rsaEncrypt":
            let data = try dec(s("data"), s("dataFmt", "utf8"))
            guard let out = Crypto.rsaEncrypt(nHex: s("nHex"), e: s("e", "65537"), data: data) else {
                throw JSError.call("RSA 加密失败（模数/长度不合法）")
            }
            return enc(out, s("outFmt", "base64"))

        case "b64e":
            return B64.encode(try dec(s("s"), s("fmt", "utf8")))
        case "b64d":
            guard let d = B64.decode(s("s")) else { throw JSError.call("不是合法的 base64") }
            return enc(d, s("outFmt", "utf8"))
        case "hex":
            return Hex.encode(try dec(s("s"), s("fmt", "utf8")))
        case "unhex":
            guard let d = Hex.decode(s("s")) else { throw JSError.call("不是合法的 hex") }
            return enc(d, s("outFmt", "utf8"))
        case "xml2json":
            guard let obj = XMLJSON.convert(s("xml")) else { throw JSError.call("XML 解析失败") }
            return obj
        case "randomHex":
            return Crypto.randomHex(TextUtil.firstInt(a["bytes"] ?? 8))
        case "randomAlnum":
            return Crypto.randomAlnum(TextUtil.firstInt(a["n"] ?? 8))
        default:
            throw JSError.call("未知宿主函数：\(fn)")
        }
    }

    static func encode(_ value: Any) -> String {
        if let s = value as? String { return JSEngine.jsQuote(s) }
        if JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]),
           let text = String(data: data, encoding: .utf8) {
            return text
        }
        if let n = value as? NSNumber { return n.stringValue }
        return "null"
    }
}