import Foundation

enum DownloadNaming {
    static var dir: URL {
        let fm = FileManager.default
        let base = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("Downloads", isDirectory: true)
        try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func safe(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|\n\r\t")
        let cleaned = s.components(separatedBy: bad).joined(separator: "_")
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未命名" : cleaned
    }

    static func make(drama: Drama, video: DramaVideo, target: PlayTarget) -> DownloadItem {
        let isHLS = target.url.lowercased().contains(".m3u8")
        let ext = isHLS ? "ts" : "mp4"
        let name = safe("\(drama.name)-\(video.epLabel)") + "." + ext
        let path = dir.appendingPathComponent(name).path
        return DownloadItem(
            id: UUID().uuidString,
            dramaId: drama.id,
            sourceId: drama.sourceId,
            dramaName: drama.name,
            episodeLabel: video.epLabel,
            url: target.url,
            headers: target.headers,
            kind: isHLS ? "hls" : "mp4",
            filePath: path,
            state: .waiting,
            received: 0,
            total: 0,
            createdAt: Date()
        )
    }
}

final class Downloader {
    static let shared = Downloader()
    private init() {}

    func run(itemID: String) async {
        let item = await MainActor.run { DownloadStore.shared.item(itemID) }
        guard let item else { return }
        guard item.state != .done else { return }

        await MainActor.run {
            DownloadStore.shared.update(itemID) { $0.state = .downloading; $0.error = "" }
        }

        do {
            if item.kind == "hls" {
                try await downloadHLS(item)
            } else {
                try await downloadMP4(item)
            }
            await MainActor.run {
                DownloadStore.shared.update(itemID) { $0.state = .done }
            }
            AppLog.i("DL", "下载完成 \(item.dramaName) \(item.episodeLabel)")
        } catch is CancellationError {
            await MainActor.run {
                DownloadStore.shared.update(itemID) { if $0.state == .downloading { $0.state = .paused } }
            }
        } catch {
            if Task.isCancelled {
                await MainActor.run {
                    DownloadStore.shared.update(itemID) { if $0.state == .downloading { $0.state = .paused } }
                }
            } else {
                await MainActor.run {
                    DownloadStore.shared.update(itemID) {
                        $0.state = .failed
                        $0.error = error.localizedDescription
                    }
                }
                AppLog.e("DL", "下载失败 \(item.dramaName) \(item.episodeLabel)：\(error.localizedDescription)")
            }
        }
    }

    // MARK: - MP4

    private func downloadMP4(_ item: DownloadItem) async throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: item.filePath) {
            fm.createFile(atPath: item.filePath, contents: nil)
        }
        guard let handle = try? FileHandle(forWritingTo: URL(fileURLWithPath: item.filePath)) else {
            throw SourceError.message("无法写入下载文件")
        }
        defer { try? handle.close() }

        var offset: Int64 = Int64((try? handle.seekToEnd()) ?? 0)
        var total = item.total
        let chunk: Int64 = 2 * 1024 * 1024

        while true {
            if Task.isCancelled { throw CancellationError() }
            guard let fileURL = URL(string: item.url) else { throw SourceError.message("下载地址不合法") }
            var req = URLRequest(url: fileURL)
            req.timeoutInterval = 30
            req.setValue("bytes=\(offset)-\(offset + chunk - 1)", forHTTPHeaderField: "Range")
            for (k, v) in item.headers { req.setValue(v, forHTTPHeaderField: k) }

            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else { throw SourceError.message("下载响应异常") }

            if http.statusCode == 416 {
                if total == 0 { total = offset }
                break
            }
            guard http.statusCode == 200 || http.statusCode == 206 else {
                throw SourceError.message("HTTP \(http.statusCode)")
            }
            if http.statusCode == 200 && offset > 0 {
                try? handle.truncate(atOffset: 0)
                try? handle.seek(toOffset: 0)
                offset = 0
            }

            if let range = http.value(forHTTPHeaderField: "Content-Range"),
               let totalStr = range.split(separator: "/").last, let t = Int64(totalStr) {
                total = t
            } else if total == 0 {
                total = offset + Int64(data.count)
            }

            try handle.write(contentsOf: data)
            offset += Int64(data.count)

            let snapshot = (offset, total)
            await MainActor.run {
                DownloadStore.shared.update(item.id) {
                    $0.received = snapshot.0
                    $0.total = snapshot.1
                }
            }

            if data.isEmpty { break }
            if total > 0 && offset >= total { break }
            if Int64(data.count) < chunk && http.statusCode == 206 { break }
        }
        try? handle.synchronize()
    }

    // MARK: - HLS

    private struct KeyInfo {
        var uri: String
        var iv: Data?
    }

    private struct Segment {
        var url: URL
        var key: KeyInfo?
        var seq: Int
    }

    private func downloadHLS(_ item: DownloadItem) async throws {
        guard let startURL = URL(string: item.url) else { throw SourceError.message("下载地址不合法") }
        var playlistURL = startURL
        var text = try await fetchText(playlistURL, headers: item.headers)

        // master playlist → 选码率最高的一条
        if text.contains("#EXT-X-STREAM-INF") {
            var best: (band: Int, url: URL)? = nil
            let lines = text.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }
            var pendingBand = 0
            for line in lines {
                if line.hasPrefix("#EXT-X-STREAM-INF") {
                    pendingBand = parseBandwidth(line)
                } else if !line.hasPrefix("#"), !line.isEmpty {
                    if let u = URL(string: line, relativeTo: playlistURL) {
                        if best == nil || pendingBand > best!.band { best = (pendingBand, u) }
                    }
                    pendingBand = 0
                }
            }
            guard let variant = best?.url else { throw SourceError.message("没有可用的清晰度") }
            playlistURL = variant
            text = try await fetchText(playlistURL, headers: item.headers)
        }

        let (segments, mapUnsupported) = parseMedia(text, base: playlistURL)
        if mapUnsupported { throw SourceError.message("这个直播/点播是 fMP4 分片，暂不支持下载") }
        guard !segments.isEmpty else { throw SourceError.message("播放列表里没有分片") }

        let partsDir = URL(fileURLWithPath: item.filePath + ".parts", isDirectory: true)
        try? FileManager.default.removeItem(at: partsDir)
        try FileManager.default.createDirectory(at: partsDir, withIntermediateDirectories: true)

        var keys: [String: Data] = [:]
        for uri in Set(segments.compactMap({ $0.key?.uri })) {
            if let u = URL(string: uri) {
                keys[uri] = try await fetchData(u, headers: item.headers)
            }
        }
        var doneCount = 0

        // 4 个一组并发下载
        for chunkStart in stride(from: 0, to: segments.count, by: 4) {
            if Task.isCancelled { throw CancellationError() }
            let slice = Array(segments[chunkStart..<min(chunkStart + 4, segments.count)])
            try await withThrowingTaskGroup(of: Void.self) { group in
                for (i, seg) in slice.enumerated() {
                    let index = chunkStart + i
                    group.addTask {
                        var data = try await self.fetchData(seg.url, headers: item.headers)
                        if let key = seg.key {
                            guard let k = keys[key.uri], k.count == 16 else {
                                throw SourceError.message("解密密钥不合法")
                            }
                            let iv = key.iv ?? self.sequenceIV(seg.seq)
                            guard let plain = Crypto.aesCbcDecrypt(key: k, iv: iv, data: data)
                                ?? Crypto.aesCbcDecrypt(key: k, iv: iv, data: data, padding: false) else {
                                throw SourceError.message("分片解密失败")
                            }
                            data = plain
                        }
                        try data.write(to: partsDir.appendingPathComponent(String(format: "%06d.ts", index)))
                    }
                }
                try await group.waitForAll()
            }
            doneCount += slice.count
            let snapshot = doneCount
            await MainActor.run {
                DownloadStore.shared.update(item.id) {
                    $0.total = Int64(segments.count)
                    $0.received = Int64(snapshot)
                }
            }
        }

        let fm = FileManager.default
        if fm.fileExists(atPath: item.filePath) { try? fm.removeItem(atPath: item.filePath) }
        fm.createFile(atPath: item.filePath, contents: nil)
        guard let out = try? FileHandle(forWritingTo: URL(fileURLWithPath: item.filePath)) else {
            throw SourceError.message("无法写入文件")
        }
        defer { try? out.close() }
        for i in 0..<segments.count {
            let part = partsDir.appendingPathComponent(String(format: "%06d.ts", i))
            if let data = try? Data(contentsOf: part) {
                try out.write(contentsOf: data)
            }
        }
        try? out.synchronize()
        try? fm.removeItem(at: partsDir)

        await MainActor.run {
            DownloadStore.shared.update(item.id) {
                $0.total = Int64(segments.count)
                $0.received = Int64(segments.count)
            }
        }
    }

    private func parseBandwidth(_ line: String) -> Int {
        guard let r = line.range(of: "BANDWIDTH=(\\d+)", options: .regularExpression) else { return 0 }
        return Int(line[r].replacingOccurrences(of: "BANDWIDTH=", with: "")) ?? 0
    }

    private func parseMedia(_ text: String, base: URL) -> ([Segment], Bool) {
        var segments: [Segment] = []
        var currentKey: KeyInfo?
        var pending = false
        var seq = 0
        var mapUnsupported = false

        let attrs: (String) -> [String: String] = { line in
            var out: [String: String] = [:]
            let parts = line.split(separator: ",")
            for p in parts {
                let kv = p.split(separator: "=", maxSplits: 1).map(String.init)
                if kv.count == 2 {
                    out[kv[0].trimmingCharacters(in: .whitespaces)] =
                        kv[1].trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
                }
            }
            return out
        }

        for raw in text.split(separator: "\n") {
            let line = String(raw).trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#EXT-X-MAP") { mapUnsupported = true }
            if line.hasPrefix("#EXT-X-KEY") {
                let a = attrs(line)
                if let method = a["METHOD"], method != "NONE", let uri = a["URI"] {
                    let abs = URL(string: uri, relativeTo: base)?.absoluteString ?? uri
                    var iv: Data?
                    if let ivHex = a["IV"] {
                        iv = Hex.decode(ivHex.replacingOccurrences(of: "0x", with: ""))
                    }
                    currentKey = KeyInfo(uri: abs, iv: iv)
                } else {
                    currentKey = nil
                }
            }
            if line.hasPrefix("#EXTINF") { pending = true; continue }
            if line.hasPrefix("#") || line.isEmpty { continue }
            if pending, let u = URL(string: line, relativeTo: base) {
                segments.append(Segment(url: u, key: currentKey, seq: seq))
                seq += 1
                pending = false
            }
        }
        return (segments, mapUnsupported)
    }

    private func sequenceIV(_ seq: Int) -> Data {
        var v = UInt32(seq).bigEndian
        var data = Data(repeating: 0, count: 12)
        data.append(withUnsafeBytes(of: &v) { Data($0) })
        return data
    }

    private func fetchText(_ url: URL, headers: [String: String]) async throws -> String {
        let data = try await fetchData(url, headers: headers)
        return String(data: data, encoding: .utf8) ?? ""
    }

    private func fetchData(_ url: URL, headers: [String: String]) async throws -> Data {
        var req = URLRequest(url: url)
        req.timeoutInterval = 30
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw SourceError.message("分片请求失败")
        }
        return data
    }
}