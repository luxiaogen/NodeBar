import Foundation

// 待写入的笔记先保存在本机。目标目录不可用时保留原文件名和内容，重启后继续。
final class ArchiveQueue {
    private let folder: URL
    private var pending: [String: Data] = [:]
    var count: Int { pending.count }

    init(directory: String) {
        folder = URL(fileURLWithPath: directory, isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix("NodeBar-") && file.pathExtension == "md" {
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])).map({
                $0.isRegularFile == true && $0.isSymbolicLink == false
            }) == true else { continue }
            pending[file.lastPathComponent] = try? Data(contentsOf: file)
        }
    }

    func enqueue(_ experiment: GPUExperiment, label: String, end: Date, outcome: String?) {
        let item = experiment.note(label: label, endedAt: end, outcome: outcome)
        pending[item.filename] = item.data
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try item.data.write(to: folder.appendingPathComponent(item.filename), options: .withoutOverwriting)
        } catch {
            NSLog("NodeBar 无法暂存实验记录（错误码 %ld）", (error as NSError).code)
        }
    }

    func flush(to directory: String) {
        guard !pending.isEmpty else { return }
        let path = (directory as NSString).expandingTildeInPath
        guard path.hasPrefix("/") else { return }
        let destination = URL(fileURLWithPath: path, isDirectory: true)
        guard destination.resolvingSymlinksInPath() != folder.resolvingSymlinksInPath() else { return }
        for (name, data) in pending {
            let file = destination.appendingPathComponent(name)
            let local = folder.appendingPathComponent(name)
            do {
                // 崩溃可能发生在目标写入成功和清理暂存之间。只接受内容完全一致的副本。
                if FileManager.default.fileExists(atPath: file.path) {
                    let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                    guard info.isRegularFile == true, info.isSymbolicLink == false, info.fileSize == data.count,
                          try Data(contentsOf: file) == data else { continue }
                } else {
                    try data.write(to: file, options: .withoutOverwriting)
                }
                if FileManager.default.fileExists(atPath: local.path) {
                    guard try Data(contentsOf: local) == data else { continue }
                    try FileManager.default.removeItem(at: local)
                }
                pending[name] = nil
            } catch {
                continue
            }
        }
    }
}
