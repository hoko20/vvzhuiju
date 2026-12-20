import XCTest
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

    func testJSHostBridge() async throws {
        let engine = JSEngine(sourceID: "test")
        let script = "function f(x){ return { v: host.md5(x), n: 42, b: host.b64e('abc') }; }"
        let out = try await engine.call(script: script, entry: "f", args: ["abc"])
        guard let map = out as? [String: Any] else { return XCTFail("返回值不是对象") }
        XCTAssertEqual(map["v"] as? String, "900150983cd24fb0d6963f7d28e17f72")
        XCTAssertEqual(map["b"] as? String, "YWJj")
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
        let bundle = Bundle(for: CoreTests.self)
        guard let url = bundle.url(forResource: "index", withExtension: "json") else {
            return XCTFail("测试夹具 index.json 没有打进测试包")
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
}