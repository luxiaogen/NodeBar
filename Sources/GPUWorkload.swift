import Foundation

struct RunSignal {
    let id: String
    let pid: Int32
    let start: Date
    let end: Date?
    let stalled: Bool
    let hasProgress: Bool
    let outcome: TrainingNotice.Outcome

    init?(_ fields: [Substring]) {
        guard fields.count == 8 || fields.count == 9, let pid = Int32(fields[1]), pid > 0,
              let birth = UInt64(fields[2]), let start = UInt32(fields[3]),
              let end = UInt32(fields[4]), let code = UInt8(fields[5]),
              let beat = UInt32(fields[6]), let now = UInt32(fields.last!),
              let reason = UInt8(fields.count == 9 ? fields[7] : "0"), reason <= 2,
              start <= now, end == 0 || (start <= end && end <= now),
              beat == 0 || (start <= beat && beat <= now) else { return nil }
        self.pid = pid
        id = "\(pid).\(birth)"
        self.start = Date(timeIntervalSince1970: Double(start))
        self.end = end == 0 ? nil : Date(timeIntervalSince1970: Double(end))
        switch (code, reason) {
        case (0, _): outcome = .exited(0)
        case (_, 1): outcome = .oom(Int(code))
        case (_, 2): outcome = .traceback(Int(code))
        default: outcome = .exited(Int(code))
        }
        hasProgress = beat > 0
        stalled = end == 0 && beat > 0 && now - beat >= 900
    }
}

// Only a complete inventory from the same boot can prove a process has disappeared.
struct ComputeSnapshot {
    let boot: String
    var processes: [GPUProcess] = []
    var signals: [RunSignal] = []

    static func parse(_ text: String, cards: [GPUCard]) -> [ComputeSnapshot]? {
        var lines = text.split(separator: "\n")
        guard let last = lines.popLast()?.split(separator: " "), last.count == 2,
              last[0] == "@verified", let boot = UUID(uuidString: String(last[1])) else { return nil }
        var snapshots = cards.map { _ in ComputeSnapshot(boot: boot.uuidString) }
        var complete = Set<Int>()
        var signals: [RunSignal] = []
        for line in lines {
            let f = line.split(separator: " ")
            if f.first == "@run" {
                guard let signal = RunSignal(f) else { return nil }
                signals.append(signal)
                continue
            }
            if f.first == "@card" {
                guard f.count == 2, let i = cards.firstIndex(where: { $0.uuid == String(f[1]) }),
                      complete.insert(i).inserted else { return nil }
                continue
            }
            guard f.count == 9, let i = cards.firstIndex(where: { $0.uuid == String(f[0]) }),
                  let pid = Int32(f[1]), pid > 0, let memory = Int32(f[2]), memory >= 0,
                  let ticks = UInt64(f[5]), ["G", "C", "C+G"].contains(String(f[6])),
                  [f[4], f[8]].allSatisfy({ $0.allSatisfy { $0.isLetter || $0.isNumber || "._+-".contains($0) } }),
                  !snapshots[i].processes.contains(where: { $0.pid == Int(pid) }) else { return nil }
            let owner = f[7] == "-" ? nil : String(f[7])
            if let owner, !signals.contains(where: { $0.id == owner }) { return nil }
            let age = Int32(f[3]).flatMap { $0 >= 0 ? Int($0) : nil }
            snapshots[i].processes.append(GPUProcess(name: String(f[4]), memoryMiB: Int(memory), elapsed: age,
                pid: Int(pid), startTicks: ticks, cardIndex: cards[i].index, type: String(f[6]),
                executable: String(f[8]), owner: owner))
        }
        guard complete.count == cards.count else { return nil }
        for i in snapshots.indices { snapshots[i].signals = signals }
        return snapshots
    }
}

extension GPUHost {
    static let defaultDesktopNames = "Xorg, Xwayland, gnome-shell, gnome-remote-desktop-daemon, ghostty, code, nautilus, firefox, sunloginclient, baidunetdisk, snapd-desktop-integration"

    var desktopSet: Set<String> {
        Set(desktopNames.lowercased().split(whereSeparator: { $0 == "," || $0 == "，" || $0.isWhitespace }).map(String.init))
    }

    mutating func calibrate(_ values: [String: Int]) {
        previousBaselines = baselines
        baselines.merge(values) { _, new in new }
    }

    mutating func undoCalibration() {
        guard let previousBaselines else { return }
        baselines = previousBaselines
        self.previousBaselines = nil
    }
}

struct CardWorkload {
    var jobs: [GPUProcess] = []
    var desktopMiB = 0
    var computeMiB = 0
    var effectiveMiB: Double
}

extension GPUCard {
    func workload(_ host: GPUHost) -> CardWorkload {
        var load = CardWorkload(effectiveMiB: memUsed)
        guard let snapshot, let uuid else { return load }
        let names = host.desktopSet
        var otherGraphics = 0
        for p in snapshot.processes {
            if p.owner == nil && p.type != "C" && names.contains(p.executable.lowercased()) {
                load.desktopMiB += p.memoryMiB
            } else if p.type != "G" {
                load.jobs.append(p)
                load.computeMiB += p.memoryMiB
            } else {
                otherGraphics += p.memoryMiB
            }
        }
        // 实测桌面和校准值只扣一次。校准余量不能抵消任何已识别的非桌面进程。
        let allowance = max(load.desktopMiB, host.baselines[uuid] ?? 0)
        load.effectiveMiB = max(Double(load.computeMiB + otherGraphics), memUsed - Double(allowance))
        return load
    }

    func availability(_ host: GPUHost) -> String {
        guard snapshot != nil else { return L("无法确认进程") }
        if busy(on: host) { return L("使用中") }
        if confirmingRelease { return L("确认中…") }
        guard idle(on: host), let freeMiB, freeMiB >= 1 else { return L("请检查负载") }
        return L("可开训")
    }
}

struct DesktopCalibration {
    static let sampleCount = 3
    static let margin = 128
    private(set) var count = 0
    private(set) var peaks: [String: Int] = [:]
    private(set) var indices: [String: Int] = [:]
    private var boot: String?

    mutating func add(_ cards: [GPUCard], host: GPUHost) -> Bool {
        guard !cards.isEmpty, Set(cards.map(\.index)).count == cards.count,
              Set(cards.compactMap(\.uuid)).count == cards.count,
              let current = cards.first?.snapshot?.boot, boot == nil || current == boot else { return false }
        var values: [String: Int] = [:]
        for card in cards {
            let load = card.workload(host)
            guard let id = card.uuid, card.snapshot?.boot == current,
                  load.jobs.isEmpty, card.util <= host.idleThreshold,
                  card.memUsed - Double(load.desktopMiB) <= host.vramIdleThreshold,
                  count == 0 || indices[id] == card.index else { return false }
            values[id] = load.desktopMiB
        }
        guard count == 0 || values.count == indices.count, count < Self.sampleCount else { return false }
        for card in cards { if let id = card.uuid { indices[id] = card.index } }
        boot = current
        peaks.merge(values, uniquingKeysWith: max)
        count += 1
        return true
    }
}
