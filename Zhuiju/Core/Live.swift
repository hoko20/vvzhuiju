import Foundation
import Combine

final class LiveLibrary: ObservableObject {
    static let shared = LiveLibrary()

    @Published private(set) var channels: [LiveChannel] = []
    @Published private(set) var sections: [String] = []

    private let preferred = ["央卫视", "港澳台", "影视", "地方台", "一起看", "主播原创", "其他", "国际频道"]

    private init() {
        load()
    }

    private func load() {
        guard let url = Bundle.main.url(forResource: "live_channels", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let dtos = try? JSONDecoder().decode([LiveChannelDTO].self, from: data) else {
            AppLog.e("LIVE", "直播频道清单加载失败")
            return
        }

        var result: [LiveChannel] = []
        var indexByName: [String: Int] = [:]
        var lineSeen: Set<String> = []

        for (i, d) in dtos.enumerated() {
            guard let name = d.name, !name.isEmpty, let rawURL = d.url, !rawURL.isEmpty else { continue }
            let section = (d.section?.isEmpty == false) ? d.section! : "其他"
            let group = d.group ?? ""
            let kind = d.kind ?? ""
            let ua = d.ua ?? ""
            let line = LiveLine(url: rawURL, kind: kind, ua: ua)

            // 主播类「同名不同人」，不合并；官方台同名合并成多线路
            if section == "主播原创" {
                result.append(LiveChannel(id: d.id ?? "live_\(i)", name: name, section: section,
                                          group: group, logo: d.logo ?? "", lines: [line]))
                continue
            }

            if let idx = indexByName[name] {
                if !result[idx].lines.contains(where: { $0.url == rawURL }) {
                    result[idx].lines.append(line)
                }
            } else {
                indexByName[name] = result.count
                result.append(LiveChannel(id: d.id ?? "live_\(i)", name: name, section: section,
                                          group: group, logo: d.logo ?? "", lines: [line]))
            }
            lineSeen.insert(rawURL)
        }

        channels = result
        var set = Set(result.map(\.section))
        var order: [String] = []
        for s in preferred where set.contains(s) { order.append(s); set.remove(s) }
        order.append(contentsOf: set.sorted())
        sections = order
        AppLog.i("LIVE", "直播频道加载 \(result.count) 个，原始 \(dtos.count) 条")
    }

    func channels(in section: String?) -> [LiveChannel] {
        guard let section, section != "全部" else { return channels }
        return channels.filter { $0.section == section }
    }

    func search(_ keyword: String) -> [LiveChannel] {
        let k = keyword.trimmingCharacters(in: .whitespaces)
        guard !k.isEmpty else { return channels }
        return channels.filter { $0.name.localizedCaseInsensitiveContains(k) || $0.group.localizedCaseInsensitiveContains(k) }
    }
}

extension LiveChannel {
    var playableLines: [LiveLine] {
        lines.filter { l in
            let k = l.kind.uppercased()
            if k.contains("M3U8") || k.contains("MP4") || k.contains("HLS") { return true }
            let u = l.url.lowercased()
            return u.contains(".m3u8") || u.contains(".mp4")
        }
    }

    var playable: Bool { !playableLines.isEmpty }

    var subtitle: String {
        var parts: [String] = []
        if !group.isEmpty { parts.append(group) }
        parts.append(section)
        if lines.count > 1 { parts.append("\(lines.count) 条线路") }
        return parts.joined(separator: " · ")
    }
}