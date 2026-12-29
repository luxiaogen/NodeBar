import Foundation

struct GPUProcess: Codable {
    let name: String
    var memoryMiB: Int
    let elapsed: Int?
    var pid: Int?
    var startTicks: UInt64?
    var cardIndex: Int?
    var type = "C"
    var executable = ""
    var owner: String?

    var menuLine: String {
        let short = name.count > 28 ? String(name.prefix(25)) + "…" : name
        let memory = memoryMiB < 1024 ? "\(memoryMiB) MiB" : "\(Format.gb(Double(memoryMiB))) GB"
        return "\(short) · \(memory) · \(elapsed.map(Format.clock) ?? L("时长未知"))"
    }

    // 进程以 PID 去重。同一进程在多张卡上的占用相加，不参与卡的负载判定。
    static func parse(_ rows: String) -> [GPUProcess] {
        var byPID: [Int: GPUProcess] = [:]
        for row in rows.split(separator: "\n") {
            let fields = row.split(separator: " ")
            guard fields.count == 4, let pid = Int(fields[0]), pid > 0,
                  let memory = Int32(fields[1]), memory > 0,
                  fields[3].allSatisfy({ $0.isLetter || $0.isNumber || "._+-".contains($0) }) else { continue }
            let elapsed = Int32(fields[2]).flatMap { $0 >= 0 ? Int($0) : nil }
            let process = GPUProcess(name: String(fields[3]), memoryMiB: 0, elapsed: elapsed)
            byPID[pid, default: process].memoryMiB += Int(memory)
        }
        return byPID.sorted { a, b in
            a.value.memoryMiB == b.value.memoryMiB ? a.key < b.key : a.value.memoryMiB > b.value.memoryMiB
        }.map(\.value)
    }
}

extension Format {
    static func clock(_ seconds: Int) -> String {
        String(format: "%02ld:%02ld:%02ld", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }
}

struct GPUExperiment: Codable {
    let startedAt: Date
    private var peakMiB = 0.0
    private var primary: GPUProcess?

    var primaryName: String? { primary?.name }

    init(startedAt: Date) { self.startedAt = startedAt }

    mutating func observe(memoryMiB: Double, largest: GPUProcess?) {
        peakMiB = max(peakMiB, memoryMiB)
        if let largest, largest.memoryMiB > (primary?.memoryMiB ?? 0) {
            primary = largest
        }
    }

    private static let writer = DispatchQueue(label: "nodebar.archive", qos: .utility)

    func archive(label: String, endedAt: Date, directory: String, outcome: String? = nil) {
        Self.writer.async {
            do {
                try write(label: label, endedAt: endedAt, directory: directory, outcome: outcome)
            } catch {
                // 文件系统错误的描述通常带有完整的私人路径。
                NSLog("NodeBar 实验归档写入失败（错误码 %ld）", (error as NSError).code)
            }
        }
    }

    func write(label: String, endedAt: Date, directory: String, outcome: String? = nil) throws {
        let path = (directory as NSString).expandingTildeInPath
        guard path.hasPrefix("/") else { throw CocoaError(.fileWriteInvalidFileName) }
        let date = ISO8601DateFormatter()
        date.timeZone = .current
        let end = date.string(from: endedAt)
        let alias = label.replacingOccurrences(of: "`", with: "ʼ").components(separatedBy: .newlines).joined(separator: " ")
        let duration = Format.clock(max(0, Int(endedAt.timeIntervalSince(startedAt))))
        var text = """
        # GPU 实验记录

        - 主机：`\(alias)`
        - 开始（首次观测）：\(date.string(from: startedAt))
        - 结束：\(end)
        - 总耗时：\(duration)
        - 峰值显存（\(outcome == nil ? "整机" : "任务")）：\(String(format: "%.0f", peakMiB)) MiB
        - 主要进程：`\(primary?.name ?? "未知")`

        """
        if let outcome { text += "- 结果：\(outcome)\n" }
        let filename = "NodeBar-\(end.prefix(19).replacingOccurrences(of: ":", with: "-"))-\(UUID().uuidString.prefix(8)).md"
        let file = URL(fileURLWithPath: path, isDirectory: true).appendingPathComponent(filename)
        try Data(text.utf8).write(to: file, options: .withoutOverwriting)
    }
}
