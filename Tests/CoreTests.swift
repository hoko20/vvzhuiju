import XCTest
import Security
@testable import Zhuiju

final class CoreTests: XCTestCase {
    func testMD5AndHMAC() {
        XCTAssertEqual(Crypto.md5("abc"), "900150983cd24fb0d6963f7d28e17f72")
        XCTAssertEqual(Crypto.hmac("sha256", key: "key", msg: "The quick brown fox jumps over the lazy dog"),
                       "f7bc83f430538424b13298e6aa6fb143ef4d59a14946175997479dbc2d1a3cd8")
    }

    func testXMLToJSON() {
        let xml = "<rss><list page=\"1\"><video><id>7</id><name><![CDATA[剧名]]></name><dl><dd flag=\"bfzym3u8\">第1集$http://a.m3u8</dd></dl></video></list></rss>"
        guard let root = XMLJSON.convert(xml) as? [String: Any],
              let rss = root["rss"] as? [String: Any],
              let list = rss["list"] as? [String: Any],
              let video = list["video"] as? [String: Any] else {
            return XCTFail("XML 结构不对：\(String(describing: XMLJSON.convert(xml)))")
        }
        XCTAssertEqual(video["id"] as? String, "7")
        XCTAssertEqual(list["@page"] as? String, "1")
        XCTAssertEqual(video["name"] as? String, "剧名")
    }

    func testAESVectors() {
        let key = Data("0123456789abcdef".utf8)
        let iv = Data("abcdefghijklmnop".utf8)
        let plain = Data("hello world".utf8)

        guard let ecb = Crypto.aesEcbEncrypt(key: key, data: plain) else { return XCTFail("ECB 加密失败") }
        XCTAssertEqual(Hex.encode(ecb), "8169bed4ef49a8874559c5b200daade7")
        guard let dec = Crypto.aesEcbDecrypt(key: key, data: ecb) else { return XCTFail("ECB 解密失败") }
        XCTAssertEqual(String(data: dec, encoding: .utf8), "hello world")

        guard let cbc = Crypto.aesCbcEncrypt(key: key, iv: iv, data: plain) else { return XCTFail("CBC 加密失败") }
        XCTAssertEqual(Hex.encode(cbc), "aaa145c8d96fe4c74ede56378410b742")
    }

    func testJSHostBridge() async throws {
        let engine = JSEngine(sourceID: "test")
        let script = "function f(x){ return { v: host.md5(x), n: 42, b: host.b64e('abc'), a: host.aesEcbEncrypt({key:'0123456789abcdef', plain:'hello world', outFmt:'hex'}) }; }"
        let out = try await engine.call(script: script, entry: "f", args: ["abc"])
        guard let map = out as? [String: Any] else { return XCTFail("返回值不是对象") }
        XCTAssertEqual(map["v"] as? String, "900150983cd24fb0d6963f7d28e17f72")
        XCTAssertEqual(map["b"] as? String, "YWJj")
        XCTAssertEqual(map["a"] as? String, "8169bed4ef49a8874559c5b200daade7")
        XCTAssertEqual((map["n"] as? NSNumber)?.intValue, 42)
    }

    func testManifestParse() {
        let raw: [String: Any] = [
            "id": "demo",
            "name": "演示",
            "baseUrl": "https://example.com",
            "script": "config/plugins/x.js",
            "categories": [["id": "", "name": "推荐"]],
            "list": ["path": "/api.php/provide/vod/", "query": ["ac": "list", "t": "{category}", "pg": "{page}"]],
            "search": ["path": "/api.php/provide/vod/", "query": ["ac": "list", "wd": "{keyword}"]],
            "detail": ["path": "/api.php/provide/vod/", "query": ["ac": "detail", "ids": "{id}"]]
        ]
        guard let m = PluginManifest.from(raw) else { return XCTFail("manifest 解析失败") }
        XCTAssertNil(m.validate())
        XCTAssertEqual(m.list?.query["t"], "{category}")
        XCTAssertTrue(m.canBrowse)
        XCTAssertTrue(m.canSearch)
    }

    /// 用 4K追剧 的真实 index.json 校验清单解析与逐条校验。
    func testRealIndexFixture() throws {
        let sourceURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/index.json")
        let url: URL
        if FileManager.default.fileExists(atPath: sourceURL.path) {
            url = sourceURL
        } else if let bundled = Bundle(for: CoreTests.self).url(forResource: "index", withExtension: "json") {
            url = bundled
        } else {
            return XCTFail("找不到测试夹具 index.json")
        }
        let text = try String(contentsOf: url, encoding: .utf8)
        let list = try SourceRegistry.parseIndex(text, scripts: [:], requireScript: false)
        XCTAssertEqual(list.count, 24, "启用的源应当是 24 个")
        for m in list {
            XCTAssertNil(m.validate(), "\(m.id) 校验失败")
            XCTAssertTrue(m.script.hasPrefix("config/plugins/"), "\(m.id) script 路径不对")
        }
        let groups = Dictionary(grouping: list, by: { $0.groupTitle }).mapValues { $0.count }
        XCTAssertEqual(groups["常用"], 3)
        XCTAssertEqual(groups["需系统代理"], 4)
    }

    /// RSA：用系统生成的一对密钥走一遍「取模数 → 公钥加密 → 私钥解密」，
    /// 验证 DER 构造与 PKCS#1 v1.5 填充没写错（橘汁每次请求都要用）。
    func testRSAEncryptDecrypt() throws {
        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 1024
        ]
        var pub: SecKey?
        var priv: SecKey?
        let status = SecKeyGeneratePair(attrs as CFDictionary, &pub, &priv)
        XCTAssertEqual(status, errSecSuccess)
        guard let pub, let priv,
              let pkcs1 = SecKeyCopyExternalRepresentation(pub, nil) as Data?,
              let (modulus, _) = parseRSAPublicKey(pkcs1) else {
            return XCTFail("生成/解析 RSA 公钥失败")
        }

        let plain = Data("hello-rsa-pkcs1".utf8)
        guard let cipher = Crypto.rsaEncrypt(nHex: Hex.encode(modulus), e: "65537", data: plain) else {
            return XCTFail("RSA 加密失败")
        }
        var err: Unmanaged<CFError>?
        guard let decrypted = SecKeyCreateDecryptedData(priv, .rsaEncryptionPKCS1, cipher as CFData, &err) as Data? else {
            return XCTFail("RSA 解密失败：\(String(describing: err))")
        }
        XCTAssertEqual(decrypted, plain)
    }

    private func parseRSAPublicKey(_ der: Data) -> (Data, Data)? {
        var i = 0
        func readLen() -> Int? {
            guard i < der.count else { return nil }
            let first = Int(der[i]); i += 1
            if first < 0x80 { return first }
            let count = first & 0x7f
            guard count > 0, count <= 4, i + count <= der.count else { return nil }
            var value = 0
            for _ in 0..<count { value = (value << 8) | Int(der[i]); i += 1 }
            return value
        }
        guard i < der.count, der[i] == 0x30 else { return nil }
        i += 1
        guard let total = readLen(), i + total <= der.count else { return nil }
        guard i < der.count, der[i] == 0x02 else { return nil }
        i += 1
        guard let nLen = readLen(), i + nLen <= der.count else { return nil }
        let n = der.subdata(in: i..<(i + nLen)); i += nLen
        guard i < der.count, der[i] == 0x02 else { return nil }
        i += 1
        guard let eLen = readLen(), i + eLen <= der.count else { return nil }
        let e = der.subdata(in: i..<(i + eLen))
        return (n, e)
    }
}