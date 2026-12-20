import Foundation
import SwiftUI
import AVFoundation

struct DanmakuItem: Identifiable {
    let id = UUID()
    var text: String
    var time: Double
    var color: Color
}

/// 弹幕来自橘汁的公开接口，只有数字 dramaId 的源能取到。
final class DanmakuService {
    static let shared = DanmakuService()
    private var cache: [String: [DanmakuItem]] = [:]
    private let lock = NSLock()

    private init() {}

    func fetch(dramaID: String, episode: Int) async -> [DanmakuItem] {
        guard let mid = Int(dramaID), mid > 0, episode > 0 else { return [] }
        guard let source = await MainActor.run { SourceRegistry.shared.source(id: "zhuiju") },
              let plugin = source as? PluginSource else { return [] }

        let key = "\(plugin.apiBase)|\(mid)|\(episode)"
        lock.lock()
        if let hit = cache[key] { lock.unlock(); return hit }
        lock.unlock()

        let base = plugin.apiBase.trimmingCharacters(in: .whitespaces)
        guard var comps = URLComponents(string: base + "/api/danmu/getMovieDanmuList.do") else { return [] }
        comps.queryItems = [
            URLQueryItem(name: "movieId", value: "\(mid)"),
            URLQueryItem(name: "movieKey", value: "\(episode)"),
            URLQueryItem(name: "danmuStart", value: "0"),
            URLQueryItem(name: "danmuEnd", value: "999999")
        ]
        guard let url = comps.url?.absoluteString else { return [] }

        var headers = plugin.headers
        headers["Content-Type"] = "application/json"
        headers["Accept"] = "application/json"

        guard let resp = try? await NetClient.shared.fetch(NetRequest(url: url, method: "POST", headers: headers, body: Data())),
              let data = resp.text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = obj["data"] as? [Any] else {
            return []
        }

        var out: [DanmakuItem] = []
        for raw in arr {
            guard let d = raw as? [String: Any] else { continue }
            let text = (d["danmuContent"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { continue }
            let t = (d["danmuTime"] as? NSNumber)?.doubleValue ?? -1
            if t < 0 { continue }
            out.append(DanmakuItem(text: text, time: t, color: Self.color(d["danmuAttrs"] as? String)))
        }
        out.sort { $0.time < $1.time }
        lock.lock(); cache[key] = out; lock.unlock()
        AppLog.i("DM", "弹幕 \(mid)/\(episode) → \(out.count) 条")
        return out
    }

    private static func color(_ attrs: String?) -> Color {
        guard let attrs, !attrs.isEmpty,
              let data = attrs.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hex = obj["c"] as? String, hex.hasPrefix("#"), hex.count >= 7 else {
            return .white
        }
        let v = UInt32(hex.dropFirst().prefix(6), radix: 16) ?? 0xffffff
        return Color(red: Double((v >> 16) & 0xff) / 255,
                     green: Double((v >> 8) & 0xff) / 255,
                     blue: Double(v & 0xff) / 255)
    }
}

struct DanmakuOverlay: View {
    let items: [DanmakuItem]
    let player: AVPlayer?
    let enabled: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !enabled)) { _ in
            Canvas { context, size in
                guard enabled, let player else { return }
                let t = player.currentTime().seconds
                guard t.isFinite, t > 0 else { return }
                var laneEnd: [CGFloat] = Array(repeating: 0, count: 6)
                for item in items {
                    let elapsed = t - item.time
                    if elapsed < 0 { break }
                    if elapsed > 9 { continue }
                    let x = size.width + 40 - CGFloat(elapsed) * 135
                    if x < -320 { continue }
                    var lane = abs(item.text.hashValue) % 6
                    if laneEnd[lane] > x + 40 { lane = (lane + 1) % 6 }
                    laneEnd[lane] = x + CGFloat(item.text.count) * 8
                    let y = 16 + CGFloat(lane) * 27
                    let resolved = context.resolve(
                        Text(item.text)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(item.color)
                    )
                    context.draw(resolved, at: CGPoint(x: x, y: y), anchor: .leading)
                }
            }
        }
        .allowsHitTesting(false)
    }
}