import Foundation
import ZIPFoundation

/// 批量导入 zip 里的 .idjplugin。
///
/// 4K 追剧的源包是 24 个 .idjplugin 打成的 zip；逐个从「文件」里多选很烦，
/// 这里在 App 内解压后一次性 prepare，走现有的批量安装确认页。
enum PluginZIPImport {
    struct Result {
        var prepared: [PendingInstall]
        var failed: [String]
        var found: Int
    }

    static func prepare(data: Data, origin: String) throws -> Result {
        guard let archive = ZIPFoundation.Archive(data: data, accessMode: .read) else {
            throw PluginError.install("不是合法的 zip 压缩包")
        }

        var entries = [ZIPFoundation.Archive.Entry]()
        for entry in archive {
            guard entry.type == .file else { continue }
            let path = entry.path
            if path.hasPrefix("__MACOSX/") || path.contains("/__MACOSX/") { continue }
            if path.hasSuffix("/.DS_Store") || path == ".DS_Store" { continue }
            guard path.lowercased().hasSuffix(".idjplugin") else { continue }
            entries.append(entry)
        }
        entries.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        guard !entries.isEmpty else {
            throw PluginError.install("压缩包里没有 .idjplugin；请确认解压出来的是插件文件，而不是把整个文件夹又压了一层")
        }
        guard entries.count <= 120 else {
            throw PluginError.install("压缩包里插件太多（\(entries.count) 个），一次最多 120 个")
        }

        var prepared: [PendingInstall] = []
        var failed: [String] = []
        var total = 0

        for entry in entries {
            let size = Int(entry.uncompressedSize)
            if size > 4 << 20 {
                failed.append("\(entry.path)：单个插件超过 4MB，已跳过")
                continue
            }
            total += size
            if total > 64 << 20 {
                failed.append("压缩包解压后超过 64MB，后面的插件已跳过")
                break
            }

            var payload = Data()
            do {
                _ = try archive.extract(entry) { chunk in payload.append(chunk) }
            } catch {
                failed.append("\(entry.path)：解压失败（\(error.localizedDescription)）")
                continue
            }

            do {
                let p = try PluginInstaller.prepare(bundle: payload, origin: origin + "/" + entry.path)
                prepared.append(p)
            } catch {
                failed.append("\(entry.path)：\(error.localizedDescription)")
            }
        }

        return Result(prepared: prepared, failed: failed, found: entries.count)
    }
}