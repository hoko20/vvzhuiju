import Foundation
import CommonCrypto
import Security

// MARK: - 编码

enum Hex {
    static func decode(_ s: String) -> Data? {
        var h = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if h.hasPrefix("0x") || h.hasPrefix("0X") { h = String(h.dropFirst(2)) }
        h = h.replacingOccurrences(of: "[:\\-\\s]", with: "", options: .regularExpression)
        guard h.count % 2 == 0 else { return nil }
        var out = Data(capacity: h.count / 2)
        var idx = h.startIndex
        while idx < h.endIndex {
            let next = h.index(idx, offsetBy: 2)
            guard let b = UInt8(h[idx..<next], radix: 16) else { return nil }
            out.append(b)
            idx = next
        }
        return out
    }

    static func encode(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }
}

enum B64 {
    static func encode(_ data: Data) -> String { data.base64EncodedString() }
    static func decode(_ s: String) -> Data? { Data(base64Encoded: s.trimmingCharacters(in: .whitespacesAndNewlines)) }
}

// MARK: - 摘要 / 加密

enum Crypto {
    static func md5(_ s: String) -> String {
        let data = Data(s.utf8)
        var digest = [UInt8](repeating: 0, count: Int(CC_MD5_DIGEST_LENGTH))
        data.withUnsafeBytes { buf in
            _ = CC_MD5(buf.baseAddress, CC_LONG(data.count), &digest)
        }
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func sha1(_ s: String) -> String {
        let data = Data(s.utf8)
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        data.withUnsafeBytes { buf in
            _ = CC_SHA1(buf.baseAddress, CC_LONG(data.count), &digest)
        }
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func sha256(_ s: String) -> String {
        let data = Data(s.utf8)
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        data.withUnsafeBytes { buf in
            _ = CC_SHA256(buf.baseAddress, CC_LONG(data.count), &digest)
        }
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func hmac(_ algo: String, key: String, msg: String) -> String {
        let keyData = Data(key.utf8)
        let msgData = Data(msg.utf8)
        let digestLen: Int
        let ccAlgo: CCHmacAlgorithm
        switch algo.lowercased() {
        case "md5": digestLen = Int(CC_MD5_DIGEST_LENGTH); ccAlgo = CCHmacAlgorithm(kCCHmacAlgMD5)
        case "sha1": digestLen = Int(CC_SHA1_DIGEST_LENGTH); ccAlgo = CCHmacAlgorithm(kCCHmacAlgSHA1)
        case "sha512": digestLen = Int(CC_SHA512_DIGEST_LENGTH); ccAlgo = CCHmacAlgorithm(kCCHmacAlgSHA512)
        default: digestLen = Int(CC_SHA256_DIGEST_LENGTH); ccAlgo = CCHmacAlgorithm(kCCHmacAlgSHA256)
        }
        var digest = [UInt8](repeating: 0, count: digestLen)
        keyData.withUnsafeBytes { kb in
            msgData.withUnsafeBytes { mb in
                CCHmac(ccAlgo, kb.baseAddress, keyData.count, mb.baseAddress, msgData.count, &digest)
            }
        }
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func aesEcbEncrypt(key: Data, data: Data) -> Data? {
        crypt(kCCEncrypt, ecb: true, key: key, iv: nil, input: data)
    }

    static func aesEcbDecrypt(key: Data, data: Data) -> Data? {
        crypt(kCCDecrypt, ecb: true, key: key, iv: nil, input: data)
    }

    static func aesCbcEncrypt(key: Data, iv: Data, data: Data) -> Data? {
        crypt(kCCEncrypt, ecb: false, key: key, iv: iv, input: data)
    }

    static func aesCbcDecrypt(key: Data, iv: Data, data: Data, padding: Bool = true) -> Data? {
        crypt(kCCDecrypt, ecb: false, key: key, iv: iv, input: data, padding: padding)
    }

    private static func crypt(_ op: Int, ecb: Bool, key: Data, iv: Data?, input: Data, padding: Bool = true) -> Data? {
        guard !input.isEmpty else { return Data() }
        var out = Data(count: input.count + 16)
        var moved = 0
        var options = CCOptions()
        if padding { options |= CCOptions(kCCOptionPKCS7Padding) }
        if ecb { options |= CCOptions(kCCOptionECBMode) }

        let status: CCCryptorStatus = out.withUnsafeMutableBytes { outBuf in
            input.withUnsafeBytes { inBuf in
                key.withUnsafeBytes { keyBuf in
                    if let iv {
                        return iv.withUnsafeBytes { ivBuf in
                            CCCrypt(CCOperation(op), CCAlgorithm(kCCAlgorithmAES), options,
                                    keyBuf.baseAddress, key.count, ivBuf.baseAddress,
                                    inBuf.baseAddress, input.count,
                                    outBuf.baseAddress, outBuf.count, &moved)
                        }
                    } else {
                        return CCCrypt(CCOperation(op), CCAlgorithm(kCCAlgorithmAES), options,
                                       keyBuf.baseAddress, key.count, nil,
                                       inBuf.baseAddress, input.count,
                                       outBuf.baseAddress, outBuf.count, &moved)
                    }
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        return out.prefix(moved)
    }

    // MARK: RSA 公钥加密（PKCS#1 v1.5）

    static func rsaEncrypt(nHex: String, e: String, data: Data) -> Data? {
        guard let modulus = Hex.decode(nHex), !modulus.isEmpty else { return nil }
        let exp = UInt32(e.trimmingCharacters(in: .whitespaces)) ?? 65537
        let n = trimZeros(modulus)
        let eBytes = bigEndian(exp)
        let pkcs1 = der(0x30, derInt(n) + derInt(eBytes))
        let algo = Data([0x30, 0x0d, 0x06, 0x09, 0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01, 0x05, 0x00])
        let spki = der(0x30, algo + der(0x03, Data([0x00]) + pkcs1))

        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits as String: n.count * 8
        ]
        var err: Unmanaged<CFError>?
        // iOS 对 RSA 公钥的接受格式历史上两套都出现过：先按 PKCS#1 试，再退回 SPKI。
        var key = SecKeyCreateWithData(pkcs1 as CFData, attrs as CFDictionary, &err)
        if key == nil {
            key = SecKeyCreateWithData(spki as CFData, attrs as CFDictionary, &err)
        }
        guard let key else { return nil }
        let maxLen = SecKeyGetBlockSize(key) - 11
        guard data.count <= maxLen else { return nil }
        guard let cipher = SecKeyCreateEncryptedData(key, .rsaEncryptionPKCS1, data as CFData, &err) else { return nil }
        return cipher as Data
    }

    private static func trimZeros(_ d: Data) -> Data {
        var out = d
        while out.count > 1 && out.first == 0 { out = out.dropFirst() }
        return out
    }

    private static func bigEndian(_ v: UInt32) -> Data {
        var be = v.bigEndian
        return withUnsafeBytes(of: &be) { Data($0) }
    }

    private static func derInt(_ content: Data) -> Data {
        var c = trimZeros(content)
        if let f = c.first, f & 0x80 != 0 { c = Data([0x00]) + c }
        return der(0x02, c)
    }

    private static func der(_ tag: UInt8, _ content: Data) -> Data {
        var out = Data([tag])
        out.append(derLength(content.count))
        out.append(content)
        return out
    }

    private static func derLength(_ n: Int) -> Data {
        if n < 0x80 { return Data([UInt8(n)]) }
        var bytes: [UInt8] = []
        var v = n
        while v > 0 { bytes.insert(UInt8(v & 0xff), at: 0); v >>= 8 }
        return Data([0x80 | UInt8(bytes.count)] + bytes)
    }

    // MARK: 随机

    static func randomHex(_ bytes: Int) -> String {
        var data = Data(count: max(1, bytes))
        _ = data.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!) }
        return Hex.encode(data)
    }

    static func randomAlnum(_ n: Int) -> String {
        let chars = Array("1234567890ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")
        var out = ""
        for _ in 0..<max(0, n) {
            let idx = Int.random(in: 0..<chars.count)
            out.append(chars[idx])
        }
        return out
    }
}

// MARK: - XML → JSON（与 4K追剧 host.xml2json 同构）

final class XMLJSON: NSObject, XMLParserDelegate {
    private var stack: [[String: Any]] = []
    private var texts: [String] = []
    private var result: [String: Any] = [:]
    private var failed = false

    static func convert(_ xml: String) -> Any? {
        guard let data = xml.data(using: .utf8) else { return nil }
        let parser = XMLParser(data: data)
        let delegate = XMLJSON()
        parser.delegate = delegate
        guard parser.parse(), !delegate.failed else { return nil }
        return delegate.result
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        var node: [String: Any] = [:]
        for (k, v) in attributeDict { node["@\(k)"] = v }
        stack.append(node)
        texts.append("")
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if !texts.isEmpty { texts[texts.count - 1] += string }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if !texts.isEmpty, let s = String(data: CDATABlock, encoding: .utf8) {
            texts[texts.count - 1] += s
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        guard var node = stack.popLast() else { failed = true; return }
        let text = (texts.popLast() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let hasChildren = node.keys.contains { !$0.hasPrefix("@") }

        let value: Any
        if hasChildren {
            if !text.isEmpty { node["#text"] = text }
            value = node
        } else if node.isEmpty {
            value = text
        } else {
            node["#text"] = text
            value = node
        }

        if stack.isEmpty {
            result = [elementName: value]
        } else {
            var parent = stack.removeLast()
            if let existing = parent[elementName] {
                if var arr = existing as? [Any] {
                    arr.append(value)
                    parent[elementName] = arr
                } else {
                    parent[elementName] = [existing, value]
                }
            } else {
                parent[elementName] = value
            }
            stack.append(parent)
        }
    }
}