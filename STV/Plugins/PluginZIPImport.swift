import Foundation
import ZIPFoundation

/// 批量导入 zip 里的 .idjplugin。
///
/// 4K 追剧的源包是 24 个 .idjplugin 打成的 zip；逐个从「文件」里多选很烦，
/// 这里在 App 内解压后一次性 prepare，走现有的批量安装确认页。
///
/// 注意：ZIPFoundation 0.9.21 的 `Entry` 是顶层类型（更早的版本才嵌在 `Archive` 里），
/// 所以这里不写 `Archive.Entry`，直接用 `for entry in archive` 让编译器推断。
enum PluginZIPImport {
    struct Result {
        var prepared: [PendingInstall]
        var failed: [String]
        var found: Int
    }

    private struct Item {
        let path: String
        var data: Data
    }

    private static let maxFiles = 120
    private static let maxFileBytes = 4 << 20
    private static let maxTotalBytes = 64 << 20

    static func prepare(data: Data, origin: String) throws -> Result {
        guard let archive = ZIPFoundation.Archive(data: data, accessMode: .read) else {
            throw PluginError.install("不是合法的 zip 压缩包")
        }

        var items: [Item] = []
        var failed: [String] = []
        var found = 0
        var total = 0

        for entry in archive {
            guard entry.type == .file else { continue }
            let path = entry.path
            if path.hasPrefix("__MACOSX/") || path.contains("/__MACOSX/") { continue }
            if path.hasSuffix(".DS_Store") { continue }
            guard path.lowercased().hasSuffix(".idjplugin") else { continue }

            found += 1
            if found > maxFiles {
                throw PluginError.install("压缩包里插件太多（超过 \(maxFiles) 个），请分批导入")
            }

            let size = Int(clamping: entry.uncompressedSize)
            if size > maxFileBytes {
                failed.append("\(path)：单个插件超过 4MB，已跳过")
                continue
            }
            total += size
            if total > maxTotalBytes {
                failed.append("压缩包解压后超过 64MB，后面的插件已跳过")
                break
            }

            var payload = Data()
            do {
                _ = try archive.extract(entry) { chunk in payload.append(chunk) }
            } catch {
                failed.append("\(path)：解压失败（\(error.localizedDescription)）")
                continue
            }
            items.append(Item(path: path, data: payload))
        }

        guard !items.isEmpty else {
            if found == 0 {
                throw PluginError.install("压缩包里没有 .idjplugin；请确认压缩的是插件文件本身，而不是把文件夹又套了一层")
            }
            throw PluginError.install("压缩包里的插件都读取失败：\(failed.first ?? "未知原因")")
        }

        items.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }

        var prepared: [PendingInstall] = []
        for item in items {
            do {
                let p = try PluginInstaller.prepare(bundle: item.data, origin: "\(origin)/\(item.path)")
                prepared.append(p)
            } catch {
                failed.append("\(item.path)：\(error.localizedDescription)")
            }
        }

        return Result(prepared: prepared, failed: failed, found: found)
    }
}