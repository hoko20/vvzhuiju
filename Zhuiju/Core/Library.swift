import Foundation
import Combine

enum StoreFile {
    static var dir: URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("Zhuiju", isDirectory: true)
        try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func url(_ name: String) -> URL { dir.appendingPathComponent(name) }

    static func load<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        guard let data = try? Data(contentsOf: url(name)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    static func save<T: Encodable>(_ value: T, _ name: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: url(name), options: .atomic)
    }
}

// MARK: - 收藏

@MainActor
final class FavoritesStore: ObservableObject {
    static let shared = FavoritesStore()
    @Published private(set) var items: [Drama] = []

    private init() {
        items = StoreFile.load([Drama].self, "favorites.json") ?? []
    }

    func contains(_ drama: Drama) -> Bool {
        items.contains { $0.id == drama.id && $0.sourceId == drama.sourceId }
    }

    func toggle(_ drama: Drama) {
        if contains(drama) {
            items.removeAll { $0.id == drama.id && $0.sourceId == drama.sourceId }
        } else {
            items.insert(drama, at: 0)
        }
        StoreFile.save(items, "favorites.json")
    }

    func remove(_ drama: Drama) {
        items.removeAll { $0.id == drama.id && $0.sourceId == drama.sourceId }
        StoreFile.save(items, "favorites.json")
    }

    func clear() {
        items.removeAll()
        StoreFile.save(items, "favorites.json")
    }
}

// MARK: - 观看历史

struct HistoryEntry: Identifiable, Codable, Hashable {
    var id: String { "\(drama.sourceId)|\(drama.id)" }
    var drama: Drama
    var videoId: String
    var episodeLabel: String
    var position: Double
    var duration: Double
    var updatedAt: Date

    var progress: Double {
        guard duration > 0 else { return 0 }
        return min(1, max(0, position / duration))
    }
}

@MainActor
final class HistoryStore: ObservableObject {
    static let shared = HistoryStore()
    @Published private(set) var items: [HistoryEntry] = []

    private init() {
        items = (StoreFile.load([HistoryEntry].self, "history.json") ?? []).sorted { $0.updatedAt > $1.updatedAt }
    }

    func update(drama: Drama, video: DramaVideo, position: Double, duration: Double) {
        guard !drama.id.isEmpty else { return }
        let entry = HistoryEntry(drama: drama, videoId: video.id,
                                 episodeLabel: video.epLabel,
                                 position: position, duration: duration,
                                 updatedAt: Date())
        items.removeAll { $0.id == entry.id }
        items.insert(entry, at: 0)
        if items.count > 200 { items.removeLast(items.count - 200) }
        StoreFile.save(items, "history.json")
    }

    func entry(for drama: Drama) -> HistoryEntry? {
        items.first { $0.drama.id == drama.id && $0.drama.sourceId == drama.sourceId }
    }

    func remove(_ entry: HistoryEntry) {
        items.removeAll { $0.id == entry.id }
        StoreFile.save(items, "history.json")
    }

    func clear() {
        items.removeAll()
        StoreFile.save(items, "history.json")
    }
}

// MARK: - 搜索历史

@MainActor
final class SearchHistoryStore: ObservableObject {
    static let shared = SearchHistoryStore()
    @Published private(set) var items: [String] = []

    private init() {
        items = StoreFile.load([String].self, "search_history.json") ?? []
    }

    func add(_ keyword: String) {
        let k = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }
        items.removeAll { $0 == k }
        items.insert(k, at: 0)
        if items.count > 20 { items.removeLast(items.count - 20) }
        StoreFile.save(items, "search_history.json")
    }

    func remove(_ keyword: String) {
        items.removeAll { $0 == keyword }
        StoreFile.save(items, "search_history.json")
    }

    func clear() {
        items.removeAll()
        StoreFile.save(items, "search_history.json")
    }
}

// MARK: - 下载

enum DownloadState: String, Codable {
    case waiting, downloading, paused, done, failed

    var title: String {
        switch self {
        case .waiting: return "等待中"
        case .downloading: return "下载中"
        case .paused: return "已暂停"
        case .done: return "已完成"
        case .failed: return "失败"
        }
    }
}

struct DownloadItem: Identifiable, Codable, Hashable {
    var id: String
    var dramaId: String
    var sourceId: String
    var dramaName: String
    var episodeLabel: String
    var url: String
    var headers: [String: String]
    var kind: String        // mp4 / hls
    var filePath: String
    var state: DownloadState
    var received: Int64
    var total: Int64
    var createdAt: Date
    var error: String = ""

    var progress: Double {
        guard total > 0 else { return state == .done ? 1 : 0 }
        return min(1, Double(received) / Double(total))
    }

    var sizeText: String {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return total > 0 ? "\(f.string(fromByteCount: received)) / \(f.string(fromByteCount: total))" : f.string(fromByteCount: received)
    }
}

@MainActor
final class DownloadStore: ObservableObject {
    static let shared = DownloadStore()

    @Published private(set) var items: [DownloadItem] = []

    private var active: [String: Task<Void, Never>] = [:]

    private init() {
        items = StoreFile.load([DownloadItem].self, "downloads.json") ?? []
        // 重启后把「下载中」恢复成暂停
        for i in items.indices where items[i].state == .downloading || items[i].state == .waiting {
            items[i].state = .paused
        }
        persist()
    }

    func persist() { StoreFile.save(items, "downloads.json") }

    func add(_ item: DownloadItem) {
        items.removeAll { $0.id == item.id }
        items.insert(item, at: 0)
        persist()
    }

    func update(_ id: String, _ body: (inout DownloadItem) -> Void) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        body(&items[idx])
        persist()
    }

    func item(_ id: String) -> DownloadItem? { items.first { $0.id == id } }

    func remove(_ item: DownloadItem) {
        active[item.id]?.cancel()
        active[item.id] = nil
        if !item.filePath.isEmpty {
            try? FileManager.default.removeItem(atPath: item.filePath)
        }
        items.removeAll { $0.id == item.id }
        persist()
    }

    func clearDone() {
        for item in items where item.state == .done {
            if !item.filePath.isEmpty {
                try? FileManager.default.removeItem(atPath: item.filePath)
            }
        }
        items.removeAll { $0.state == .done }
        persist()
    }

    func pause(_ item: DownloadItem) {
        active[item.id]?.cancel()
        active[item.id] = nil
        update(item.id) { if $0.state == .downloading || $0.state == .waiting { $0.state = .paused } }
    }

    func resume(_ item: DownloadItem) {
        guard active[item.id] == nil else { return }
        update(item.id) { $0.state = .waiting; $0.error = "" }
        let task = Task { [weak self] in
            await Downloader.shared.run(itemID: item.id)
            await MainActor.run { self?.active[item.id] = nil }
        }
        active[item.id] = task
    }

    func startNew(_ item: DownloadItem) {
        add(item)
        resume(item)
    }
}