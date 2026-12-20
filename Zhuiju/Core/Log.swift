import Foundation
import Combine

struct LogEntry: Identifiable, Equatable {
    let id = UUID()
    let time: Date
    let level: String
    let category: String
    let message: String

    var line: String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return "\(f.string(from: time)) [\(level)] [\(category)] \(message)"
    }
}

/// 环形日志：内存 1500 条 + 每日文件。诊断页可直接复制。
final class AppLog: ObservableObject {
    static let shared = AppLog()

    @Published private(set) var entries: [LogEntry] = []

    private let limit = 1500
    private let queue = DispatchQueue(label: "app.log.file", qos: .utility)
    private var fileHandle: FileHandle?
    private var fileDay: String = ""

    private init() {
        openTodayFile()
    }

    static func i(_ category: String, _ message: String) { shared.append("I", category, message) }
    static func w(_ category: String, _ message: String) { shared.append("W", category, message) }
    static func e(_ category: String, _ message: String) { shared.append("E", category, message) }

    private func append(_ level: String, _ category: String, _ message: String) {
        let entry = LogEntry(time: Date(), level: level, category: category, message: message)
        if Thread.isMainThread {
            push(entry)
        } else {
            DispatchQueue.main.async { [weak self] in self?.push(entry) }
        }
        writeFile(entry)
        #if DEBUG
        print(entry.line)
        #endif
    }

    private func push(_ e: LogEntry) {
        entries.append(e)
        if entries.count > limit {
            entries.removeFirst(entries.count - limit)
        }
    }

    private func openTodayFile() {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        let day = df.string(from: Date())
        guard day != fileDay else { return }
        fileDay = day

        let fm = FileManager.default
        guard let dir = fm.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("logs", isDirectory: true) else { return }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(day).log")
        if !fm.fileExists(atPath: url.path) {
            fm.createFile(atPath: url.path, contents: nil)
        }
        fileHandle = try? FileHandle(forWritingTo: url)
        fileHandle?.seekToEndOfFile()
    }

    private func writeFile(_ e: LogEntry) {
        let text = e.line + "\n"
        queue.async { [weak self] in
            guard let self else { return }
            self.fileHandle?.write(Data(text.utf8))
        }
    }

    func allText() -> String {
        entries.map(\.line).joined(separator: "\n")
    }

    func clear() {
        entries.removeAll()
    }
}