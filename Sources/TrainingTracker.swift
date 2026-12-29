import CryptoKit
import Foundation

struct TrainingNotice {
    enum Outcome: Equatable {
        case released, stalled, lowUsage, exited(Int), oom(Int), traceback(Int)
        var isWarning: Bool { self == .stalled || self == .lowUsage }
    }
    let outcome: Outcome
    let experiment: GPUExperiment
    let end: Date
    let name: String

    var summary: String {
        switch outcome {
        case .released: return L("已释放 GPU，结果未知")
        case .stalled: return L("15 分钟未收到进度更新")
        case .lowUsage: return L("疑似停滞，GPU 已持续低负载 15 分钟")
        case .oom(let code): return L("内存不足（OOM），退出码 %@", code)
        case .traceback(let code): return L("Python 报错（Traceback），退出码 %@", code)
        case .exited(0): return L("正常退出")
        case .exited(let code): return L("异常退出，退出码 %@", code)
        }
    }
}

// 一个进程可跨卡，一个启动器可管理多个工作进程。按任务汇总通知。
struct TrainingTracker: Codable {
    private struct Run: Codable {
        var experiment: GPUExperiment
        var cards: [String: Int] = [:]
        var warned = false
        var title: String {
            let indices = cards.values.sorted().map(String.init).joined(separator: ",")
            let prefix = indices.isEmpty ? "" : L("卡 %@ · ", indices)
            let pid = experiment.primaryPID.map { " · PID \($0)" } ?? ""
            return prefix + (experiment.primaryName ?? L("训练任务")) + pid
        }
    }
    private var boot: String?
    private var runs: [String: Run] = [:]
    private var delivered = Set<String>()
    private var lastFrame: Date?
    private var quietSince: [String: Date] = [:]
    private var missing: [String: Int] = [:]
    private enum CodingKeys: String, CodingKey { case boot, runs, delivered }

    var earliest: GPUExperiment? { runs.values.map(\.experiment).min { $0.startedAt < $1.startedAt } }
    var activeCount: Int { runs.count }
    var pendingCards: Set<String> {
        Set(runs.filter { missing[$0.key] != nil }.flatMap { $0.value.cards.keys })
    }
    mutating func interrupt() {
        missing.removeAll()
        quietSince.removeAll()
    }

    mutating func observe(_ cards: [GPUCard], host: GPUHost, now: Date, watchLowUsage: Bool = false, maxGap: TimeInterval = .infinity) -> [TrainingNotice] {
        guard let frame = cards.first?.snapshot, cards.allSatisfy({ $0.snapshot?.boot == frame.boot }),
              Set(cards.compactMap(\.uuid)).count == cards.count else { interrupt(); return [] }
        if boot != frame.boot {
            self = TrainingTracker()
            boot = frame.boot
        }
        if let lastFrame, now < lastFrame || now.timeIntervalSince(lastFrame) > maxGap { interrupt() }
        lastFrame = now
        var notices: [TrainingNotice] = []
        var seen = Set<String>()
        var withProgress = Set<String>()
        for signal in frame.signals {
            let key = "run:" + signal.id
            if let end = signal.end {
                guard delivered.insert(key).inserted else { continue }
                let run = runs.removeValue(forKey: key) ?? Run(experiment: GPUExperiment(startedAt: signal.start))
                let name = run.experiment.primaryPID == nil ? run.title + " · PID \(signal.pid)" : run.title
                notices.append(TrainingNotice(outcome: signal.outcome, experiment: run.experiment, end: end, name: name))
            } else {
                seen.insert(key)
                var run = runs[key] ?? Run(experiment: GPUExperiment(startedAt: signal.start))
                guard signal.hasProgress else { runs[key] = run; continue }
                withProgress.insert(key)
                if signal.stalled && !run.warned {
                    notices.append(TrainingNotice(outcome: .stalled, experiment: run.experiment, end: now, name: run.title))
                }
                run.warned = signal.stalled
                runs[key] = run
            }
        }
        var totals: [String: Int] = [:]
        var active = Set<String>()
        for card in cards {
            // Changing the desktop list does not mean a previously tracked mixed process exited.
            for p in card.snapshot?.processes ?? [] {
                if let pid = p.pid, let ticks = p.startTicks { seen.insert("\(pid).\(ticks)") }
            }
            for process in card.workload(host).jobs {
                guard let pid = process.pid, let birth = process.startTicks, let uuid = card.uuid else { continue }
                let key = process.owner.map { "run:" + $0 } ?? "\(pid).\(birth)"
                seen.insert(key)
                var run = runs[key] ?? Run(experiment: GPUExperiment(startedAt: now))
                if card.util > 3 { active.insert(key) }
                run.cards[uuid] = card.index
                totals[key, default: 0] += process.memoryMiB
                run.experiment.observe(memoryMiB: Double(totals[key]!), largest: process)
                runs[key] = run
            }
        }
        // 整卡利用率无法证明某一进程卡死。仅在所有参与卡都低负载时提示，优先使用真实进度。
        quietSince = quietSince.filter { totals[$0.key] != nil }
        for (key, memory) in totals where !withProgress.contains(key) {
            guard watchLowUsage, memory > 0, !active.contains(key) else {
                quietSince[key] = nil
                runs[key]?.warned = false
                continue
            }
            if quietSince[key] == nil { quietSince[key] = now }
            if let start = quietSince[key], now.timeIntervalSince(start) >= 900,
               let run = runs[key], !run.warned {
                notices.append(TrainingNotice(outcome: .lowUsage, experiment: run.experiment, end: now, name: run.title))
                runs[key]?.warned = true
            }
        }
        let ids = Set(cards.compactMap(\.uuid))
        for (key, run) in runs {
            guard !seen.contains(key), !run.cards.isEmpty, ids.isSuperset(of: run.cards.keys),
                  !key.hasPrefix("run:") else { missing[key] = nil; continue }
            missing[key, default: 0] += 1
            if missing[key] == 3 {
                notices.append(TrainingNotice(outcome: .released, experiment: run.experiment, end: now, name: run.title))
                missing[key] = nil
                runs[key] = nil
            }
        }
        return notices
    }
}

final class TrainingJournal {
    private let file: URL
    private var last: Data?
    var tracker = TrainingTracker()

    init(directory: String, target: String) {
        let digest = SHA256.hash(data: Data(target.utf8)).map { String(format: "%02x", $0) }.joined()
        file = URL(fileURLWithPath: directory).appendingPathComponent("runs-\(digest).json")
        if FileManager.default.fileExists(atPath: file.path) {
            do {
                let data = try Data(contentsOf: file)
                tracker = try JSONDecoder().decode(TrainingTracker.self, from: data)
                last = data
            } catch { NSLog("NodeBar 无法读取训练记录") }
        }
    }

    func save() {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(tracker)
            guard data != last else { return }
            try data.write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            last = data
        } catch { NSLog("NodeBar 无法保存训练记录") }
    }
}
