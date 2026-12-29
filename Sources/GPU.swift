import Foundation

// MARK: - 配置

/// 一台被监控的机器。`ssh` 直接作为 ssh 的目标参数，所以既可以是
/// `~/.ssh/config` 里的别名（推荐，端口与用户都写在别名里），也可以是 `user@host`。
/// 来自设置文件的 `[机器：显示名]` 分组（旧版 `gpu-hosts.json` 迁移时也解码成它）。
struct GPUHost: Codable, Identifiable {
    /// 仅用于界面列表的身份，不写入文件。
    var id = UUID()
    var label: String
    var ssh: String
    /// 判定「正在跑实验」的利用率阈值（%）。
    var busy: Double?
    /// 判定「实验已结束」的利用率阈值（%）。
    var idle: Double?
    /// 显存「有负载」阈值（GB）。常态占用约 1–2 GB，明显高于此值即说明
    /// 有程序把模型加载进显存了。各张卡分别使用该阈值。
    var vramBusyGb: Double?
    /// 显存「无负载」阈值（GB）。
    var vramIdleGb: Double?
    /// 远端 nvidia-smi 路径；nil 表示直接用 `nvidia-smi`。
    var nvidiaSmi: String?
    var enabled: Bool = true
    var desktopNames = GPUHost.defaultDesktopNames
    var baselines: [String: Int] = [:]
    var previousBaselines: [String: Int]?

    init(label: String, ssh: String, busy: Double? = nil, idle: Double? = nil,
         vramBusyGb: Double? = nil, vramIdleGb: Double? = nil, nvidiaSmi: String? = nil) {
        self.label = label
        self.ssh = ssh
        self.busy = busy
        self.idle = idle
        self.vramBusyGb = vramBusyGb
        self.vramIdleGb = vramIdleGb
        self.nvidiaSmi = nvidiaSmi
    }

    private enum CodingKeys: String, CodingKey {
        case label, ssh, busy, idle, vramBusyGb, vramIdleGb, nvidiaSmi
    }

    var busyThreshold: Double { busy ?? 30 }
    var idleThreshold: Double { idle ?? 10 }
    var vramBusyThreshold: Double { (vramBusyGb ?? 3) * 1024 }
    var vramIdleThreshold: Double { (vramIdleGb ?? 2) * 1024 }
    var nvidiaSmiCommand: String { nvidiaSmi ?? "nvidia-smi" }
}

// MARK: - 采样模型

struct GPUCard {
    var index: Int
    var name: String
    /// GPU 利用率（%）。
    var util: Double
    /// 已用显存（MiB）。
    var memUsed: Double
    /// 总显存（MiB）。
    var memTotal: Double
    var uuid: String?
    var freeMiB: Double?
    // nil 表示进程证据不完整，不能当作无人占用。
    var snapshot: ComputeSnapshot?
    var confirmingRelease = false

    func busy(on host: GPUHost) -> Bool {
        let load = workload(host)
        return !load.jobs.isEmpty || util >= host.busyThreshold || load.effectiveMiB >= host.vramBusyThreshold
    }

    func idle(on host: GPUHost) -> Bool {
        let load = workload(host)
        return load.jobs.isEmpty && util <= host.idleThreshold && load.effectiveMiB <= host.vramIdleThreshold
    }
}

/// 由采样序列推断出的机器状态。
///
/// 刻意把 `offline` / `failed` 与 `idle` 分开：连不上机器和「实验跑完了」是完全不同的
/// 结论，混在一起会给出错误的判断。
enum GPULoad {
    case unknown
    case running
    case idle
    case offline
    case failed

    var label: String {
        switch self {
        case .unknown: return L("待定")
        case .running: return L("运行中")
        case .idle: return L("空闲")
        case .offline: return L("离线")
        case .failed: return L("异常")
        }
    }
}

struct GPUHostStatus {
    var host: GPUHost
    var load: GPULoad = .unknown
    var cards: [GPUCard] = []
    var processes: [GPUProcess] = []
    var detail = LocalizedMessage("")
    var updatedAt: Date?
    /// 本轮实验的开始时间：进入「运行中」时记下，确认「空闲」时清空。
    /// 「待定」与短暂离线不清空——它们不代表实验结束。
    var experiment: GPUExperiment?
    var busySince: Date? { experiment?.startedAt }

    // 只解释采样结果，不参与实验结束判定。
    var displayLabel: String {
        switch load {
        case .failed: return L("读取失败")
        case .idle where aboveIdle != nil: return L("低负载")
        case .unknown:
            if cards.isEmpty { return L("检测中…") }
            if experiment != nil { return L("确认中…") }
            return aboveIdle == nil ? L("检测中…") : L("低负载")
        default: return load.label
        }
    }

    private var aboveIdle: GPUCard? {
        cards.first { !$0.idle(on: host) }
    }

    var loadHint: String? {
        guard load == .unknown || (load == .idle && aboveIdle != nil) else { return nil }
        if cards.isEmpty { return L("正在获取 GPU 数据…") }
        if let card = aboveIdle {
            if card.workload(host).effectiveMiB > host.vramIdleThreshold {
                return L("显存 %@ GB，高于空闲上限 %@ GB。", Format.gb(card.workload(host).effectiveMiB), Format.gb(host.vramIdleThreshold))
            }
            return L("利用率 %@%%，高于空闲上限 %@%%。", Int(card.util.rounded()), Int(host.idleThreshold))
        }
        return L("正在核对进程和 GPU 读数。")
    }

    /// 多卡取峰值作为该机器的负载代表。
    var peakUtil: Double? { cards.map { $0.util }.max() }
    var memUsed: Double? { cards.isEmpty ? nil : cards.reduce(0) { $0 + $1.memUsed } }
    var memTotal: Double? { cards.isEmpty ? nil : cards.reduce(0) { $0 + $1.memTotal } }

    /// 环形图标应填充的比例（0...1）。无可用数据时返回 nil——
    /// 「没有数据」与「占用 0%」必须呈现得不一样，否则会把离线误读成实验跑完。
    var ringProgress: Double? { ringProgress(.utilization) }

    func ringProgress(_ metric: RingMetric) -> Double? {
        switch load {
        case .offline, .failed:
            return nil
        case .unknown, .running, .idle:
            switch metric {
            case .utilization:
                guard let peak = peakUtil else { return nil }
                return min(1, max(0, peak / 100))
            case .memory:
                guard let used = memUsed, let total = memTotal, total > 0 else { return nil }
                return min(1, max(0, used / total))
            }
        }
    }
}

/// 菜单栏进度条代表的指标。
enum RingMetric: String {
    /// GPU 利用率：此刻在不在算。
    case utilization
    /// 显存占用：实验进程还在不在（更稳，不随数据加载阶段波动）。
    case memory
}

// MARK: - 探测

enum GPUProbeResult {
    case ok([GPUCard], processes: [GPUProcess] = [], newWindow: Bool = false)
    /// SSH 层就不可达。附带原因，不要把 ssh 的真实报错丢掉。
    case offline(LocalizedMessage)
    case failure(LocalizedMessage)
}

enum GPUProbe {
    // 在远端只提取短名和时长。完整命令行（可能含凭据）不经过 SSH 返回。
    // ps 不可用时保留 nvidia-smi 的程序名。PID 仅允许十进制数字。
    private static let processQuery = #"""
    if ! rows=$("$1" -q -x); then
        rows=$("$1" --query-compute-apps=pid,used_gpu_memory,process_name --format=csv,noheader,nounits) || exit 1
    fi
    boot=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)
    now=$(date +%s)
    {
        for file in "$HOME/.local/state/nodebar/runs/$boot".*.run; do
            [ -f "$file" ] || continue
            read -r record < "$file" || continue
            reason=0
            if [ -f "${file%.run}.reason" ]; then
                read -r reason < "${file%.run}.reason" || reason=0
                case "$reason" in 1|2) ;; *) reason=0 ;; esac
            fi
            printf '@run %s %s %s\n' "$record" "$reason" "$now"
        done
        printf '%s\n' "$rows"
    } |
    awk -F ' *, *' '
    function shortname(path) { sub(/^.*\//, "", path); return path }
    function proc(pid,    path,line) {
        path = "/proc/" pid "/stat"
        if ((getline line < path) <= 0) { close(path); return 0 }
        close(path)
        sub(/^.*\) /, "", line)
        split(line, fields, " ")
        parent = fields[2]
        return fields[20]
    }
    /^@run / {
        split($0, r, " ")
        if ($0 !~ /^@run [0-9]+ [0-9]+ [0-9]+ [0-9]+ [0-9]+ [0-9]+ [0-2] [0-9]+$/) next
        if (r[5] != 0 && r[5] + 604800 < r[9]) next
        if (r[5] == 0) {
            if (proc(r[2]) != r[3]) next
            launcher[r[2]] = r[3]
            tracked = 1
        }
        print $0
        next
    }
    function value(s) { sub(/^[^>]*>/, "", s); sub(/<.*/, "", s); return s }
    /<gpu id=/ { gpu = ""; next }
    /<uuid>/ { gpu = value($0); next }
    /<processes><\/processes>/ { print "@card", gpu; next }
    /<processes>/ { list = 1; next }
    /<\/processes>/ {
        if (!list || inProcess || gpu == "") exit 1
        print "@card", gpu
        list = 0
        next
    }
    /<process_info>/ {
        if (!list || inProcess) exit 1
        inProcess = 1
        pid = mem = type = exe = ""
        next
    }
    /<pid>/ { pid = value($0); next }
    /<type>/ { type = value($0); next }
    /<process_name>/ { exe = value($0); sub(/ .*/, "", exe); next }
    /<used_memory>/ { mem = value($0); sub(/ MiB$/, "", mem); next }
    !/<\/process_info>/ {
        if (list && !inProcess && $0 !~ /^[[:space:]]*$/) exit 1
        if (NF != 3 || $1 !~ /^[0-9]+$/) next
        gpu = ""; pid = $1; mem = $2; exe = $3
    }
    {
        if (pid !~ /^[0-9]+$/ || mem !~ /^[0-9]+$/ || exe == "" || exe ~ /^\[/) exit 1
        if (gpu != "" && (!inProcess || type !~ /^(G|C|C\+G)$/)) exit 1
        inProcess = 0
        if (!(pid in name)) {
            name[pid] = shortname(exe)
            age[pid] = "-"
            cmd = "ps -ww -p " pid " -o etimes=,args="
            if (type != "G") {
                if ((cmd | getline line) > 0) {
                    n = split(line, arg, " ")
                    if (arg[1] ~ /^[0-9]+$/) age[pid] = arg[1]
                    if (shortname(arg[2]) ~ /^python[0-9.]*$/) {
                        i = 3
                        while (i <= n && arg[i] ~ /^-[uOBEsS]+$/) i++
                        if (arg[i] == "-m" && arg[i+1] ~ /^[a-zA-Z0-9_.]+$/) name[pid] = arg[i+1]
                        else if (arg[i] !~ /^-/ && arg[i] ~ /\.py$/) name[pid] = shortname(arg[i])
                    }
                }
                close(cmd)
            }
        }
        if (name[pid] !~ /^[[:alnum:]_.+-]+$/) name[pid] = "compute"
        if (gpu == "") { print pid, mem, age[pid], name[pid]; next }
        ticks = proc(pid)
        if (!ticks) exit 1
        owner = "-"
        if (tracked) {
            for (depth = 0; parent > 1 && depth < 32; depth++) {
                ancestor = parent
                birth = proc(ancestor)
                if (!birth) break
                if (ancestor in launcher && launcher[ancestor] == birth) {
                    owner = ancestor "." birth
                    break
                }
            }
        }
        binary = shortname(exe)
        if (binary !~ /^[[:alnum:]_.+-]+$/) binary = "compute"
        print gpu, pid, mem, age[pid], name[pid], ticks, type, owner, binary
    }' || exit 1
    [ -n "$boot" ] || exit 1
    echo "@verified $boot"
    """#

    static func sampleCommand(host: GPUHost) -> String {
        let path = host.nvidiaSmiCommand
        let smi = path.hasPrefix("~/")
            ? "\"$HOME\"/" + Format.shellQuote(String(path.dropFirst(2))) : Format.shellQuote(path)
        return """
        \(smi) --query-gpu=index,uuid,display_active,memory.free,name,utilization.gpu,memory.used,memory.total --format=csv,noheader,nounits || exit $?
        echo '@processes'
        timeout -k 1 1 sh -c \(Format.shellQuote(processQuery)) sh \(smi) 2>/dev/null || :
        """
    }

    static func sample(_ text: String, newWindow: Bool = false) -> GPUProbeResult {
        let parts = text.components(separatedBy: "\n@processes")
        var cards = parse(parts[0])
        guard !cards.isEmpty else { return .failure(LocalizedMessage("nvidia-smi 未返回可用数据")) }
        if cards.contains(where: { $0.uuid != nil }) {
            guard Set(cards.compactMap(\.uuid)).count == cards.count else {
                return .failure(LocalizedMessage("GPU 数据不完整或卡号重复"))
            }
            if parts.count == 2, let snapshots = ComputeSnapshot.parse(parts[1], cards: cards) {
                for i in cards.indices { cards[i].snapshot = snapshots[i] }
            }
            let jobs = cards.flatMap { $0.snapshot?.processes ?? [] }
                .filter { $0.type != "G" }.sorted { $0.memoryMiB > $1.memoryMiB }
            return .ok(cards, processes: jobs, newWindow: newWindow)
        }
        let processes = parts.count == 2 ? GPUProcess.parse(parts[1]) : []
        return .ok(cards, processes: processes, newWindow: newWindow)
    }

    /// 探测一台机器。连接层失败时**重试一次**再判定离线。
    ///
    /// 原因：Tailscale 链路偶发抖动会让单次 SSH 握手失败，但对端其实完全可达。
    /// 若不重试就直接报「离线」，短暂的网络抖动会被误读成「机器关机」，
    /// 而这恰恰是本功能最不能出错的地方——它和「实验跑完」是两回事。
    static func probe(host: GPUHost, settings: AppSettings = Settings.current, batch: Shell.Batch? = nil) -> GPUProbeResult {
        let first = attempt(host: host, settings: settings, batch: batch)
        guard case .offline = first else { return first }
        Thread.sleep(forTimeInterval: 2)
        let retry = attempt(host: host, settings: settings, batch: batch)
        if case .ok(let cards, let processes, _) = retry {
            return .ok(cards, processes: processes, newWindow: true)
        }
        return retry
    }

    private static func attempt(host: GPUHost, settings: AppSettings, batch: Shell.Batch?) -> GPUProbeResult {
        let timeout = settings.sshTimeout
        // ConnectTimeout 要比整体超时短，ssh 才来得及把真实原因写到 stderr。
        let connectTimeout = max(2, Int(timeout) - 2)
        let result = Shell.run(settings.resolvedSSHPath, [
            "-o", "BatchMode=yes",
            "-o", "StrictHostKeyChecking=accept-new",
            "-o", "ConnectTimeout=\(connectTimeout)",
            host.ssh, "exec sh -c " + Format.shellQuote(sampleCommand(host: host)),
        ], timeout: timeout, batch: batch)

        if result.timedOut {
            // 主查询已完整返回时，附加查询超时不能让主机变成离线。
            if let marker = result.out.range(of: "\n@processes") {
                return sample(String(result.out[..<marker.lowerBound]))
            }
            return .offline(LocalizedMessage("连接超时（%@s）", Int(timeout)))
        }

        // ssh 自身失败时，真正有用的信息是 stderr 的最后一行（如无法解析主机名）。
        let lastErrorLine = result.err
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last(where: { !$0.isEmpty }) ?? ""

        if result.status == 255 {
            return .offline(lastErrorLine.isEmpty ? LocalizedMessage("ssh 退出码 255") : LocalizedMessage("%@", lastErrorLine))
        }
        guard result.status == 0 else {
            return .failure(lastErrorLine.isEmpty ? LocalizedMessage("ssh 退出码 %@", result.status) : LocalizedMessage("%@", lastErrorLine))
        }

        return sample(result.out)
    }

    /// 支持旧版五列和带 UUID、显示状态、可用显存的新版采样。
    /// 卡名理论上可能含逗号，因此从右侧定位数值字段，中间部分整体作为名称。
    static func parse(_ text: String) -> [GPUCard] {
        var cards: [GPUCard] = []
        for rawLine in text.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            let parts = line.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count >= 5,
                  let index = Int(parts[0]), index >= 0,
                  let util = Double(parts[parts.count - 3]), (0...100).contains(util),
                  let memUsed = Double(parts[parts.count - 2]), memUsed >= 0,
                  let memTotal = Double(parts[parts.count - 1]), memTotal.isFinite, memTotal > 0, memUsed <= memTotal
            else { return [] }
            let extended = parts.count >= 8 && parts[1].hasPrefix("GPU-")
            let name = parts[(extended ? 4 : 1)..<(parts.count - 3)].joined(separator: ", ")
            var card = GPUCard(index: index, name: name, util: util, memUsed: memUsed, memTotal: memTotal)
            if extended {
                card.uuid = parts[1]
                if let free = Double(parts[3]), (0...memTotal).contains(free) { card.freeMiB = free }
            }
            cards.append(card)
        }
        return cards
    }
}

// MARK: - 判定（滞回 + 滑动窗口）

/// 已识别的计算进程立即算忙。其他情况再检查利用率和扣除桌面后的显存。
///
/// - **GPU 利用率**：反映「此刻在不在算」。但训练的数据加载、评估、checkpoint 阶段
///   都会让它掉到 0，单看它会误报「实验结束」。
/// - **显存占用**：数据加载期间模型可能仍在显存中。阈值需参考单卡的空闲基线。
///
/// 因此两者取「或」：任一信号表明有负载就不算空闲；只有两者都低才确认空闲。
///
/// 窗口规则（抗瞬时抖动，但过渡态不许冒充「运行中」）：
/// - 当前帧有负载 → **运行中**（橙）
/// - 窗口里还有负载记录、但当前帧已不忙 → **待定**（灰）
/// - 窗口填满且全部空闲 → **空闲**（绿）
struct GPULoadJudge {
    private struct Sample {
        let busy: Bool
        let idle: Bool
    }

    private let windowSize = 3
    private var window: [Sample] = []

    private var expectedCards = Set<Int>()

    mutating func reset() { window.removeAll() }

    mutating func next(cards: [GPUCard], previous: GPULoad, host: GPUHost) -> GPULoad {
        let indices = Set(cards.map(\.index))
        // 断线后仍记住见过的卡，防止只收到部分空闲卡就宣告结束。
        guard !cards.isEmpty, indices.count == cards.count, indices.isSuperset(of: expectedCards) else {
            reset()
            return .failed
        }
        let firstSample = expectedCards.isEmpty
        expectedCards = indices
        let busy = cards.contains { $0.busy(on: host) }
        let idle = cards.allSatisfy { $0.idle(on: host) }

        window.append(Sample(busy: busy, idle: idle))
        if window.count > windowSize { window.removeFirst() }

        if busy { return .running }
        if window.contains(where: { $0.busy }) { return .unknown }
        if window.count >= windowSize, window.allSatisfy({ $0.idle }) { return .idle }

        // 冷启动可直接显示空闲。断线或采样失败后必须重新积累完整窗口。
        if previous == .offline || previous == .failed { return .unknown }
        if firstSample, previous == .unknown, idle { return .idle }
        return previous
    }
}

// MARK: - 常驻采样连接

/// 每台机器一条常驻 SSH 连接。远端每轮输出卡和进程两个区段，以 @end 标记完整帧。
/// 进程查询可能晚于卡数据，不能再用输出间隔判断一轮是否结束。
///
/// 资源纪律（与 `Shell.run` 同样严格）：读取在本对象自己的专用线程上用 `poll` 完成，
/// 描述符与子进程由 `defer` 兜底收尾，不把释放交给「何时被调度」不确定的队列。
final class GPUStream {
    let host: GPUHost
    let interval: Int
    private let settings: AppSettings
    private let onResult: (GPUProbeResult) -> Void

    private let lock = NSLock()
    private var stopped = false
    private var process: Process?
    private var _connects = 0

    /// 建连次数，供诊断（持续增长说明连接反复断开）。
    var connects: Int { lock.lock(); defer { lock.unlock() }; return _connects }

    init(host: GPUHost, interval: TimeInterval, settings: AppSettings,
         onResult: @escaping (GPUProbeResult) -> Void) {
        self.host = host
        self.interval = max(1, Int(interval.rounded()))
        self.settings = settings
        self.onResult = onResult
    }

    func start() {
        let thread = Thread { [self] in self.run() }
        thread.name = "gpu.stream.\(host.label)"
        thread.start()
    }

    /// 立即返回；线程会在 0.3 秒内察觉并完成收尾。
    func stop() {
        lock.lock()
        stopped = true
        let running = process
        lock.unlock()
        if let running, running.isRunning { running.terminate() }
    }

    private var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopped }

    private func emit(_ result: GPUProbeResult) {
        if !isStopped { onResult(result) }
    }

    private struct Outcome {
        var hadData: Bool
        var result: GPUProbeResult
    }

    private func run() {
        var failures = 0
        while !isStopped {
            let outcome = session()
            if isStopped { break }
            if outcome.hadData { failures = 0 }
            failures += 1
            // 第一次断开静默重连（相当于旧版「重试一次」）：Tailscale 偶发抖动不该被报成离线。
            if failures >= 2 { emit(outcome.result) }
            // 连不上时逐步放慢重连，免得反复敲一台关着的机器；上限为 4 个采样间隔。
            let delay = failures == 1
                ? 2
                : min(Double(interval) * 4, Double(interval) * pow(2, Double(failures - 2)))
            let until = Date().addingTimeInterval(delay)
            while Date() < until, !isStopped { usleep(250_000) }
        }
    }

    /// Tailscale SSH 断开后远端命令可能继续运行。用 stdin EOF 通知采样循环退出。
    static func remoteCommand(host: GPUHost, interval: Int) -> String {
        let script = """
        exec 3<&0
        (
            trap 'exit 0' TERM
            trap 'kill "$timer" 2>/dev/null || :' EXIT
            while :; do
                sleep \(interval) & timer=$!
                \(GPUProbe.sampleCommand(host: host))
                echo '@end'
                wait "$timer"
            done
        ) </dev/null 3<&- & P=$!
        { read _ <&3; kill "$P" 2>/dev/null; } </dev/null & R=$!
        wait "$P"; S=$?; kill "$R" 2>/dev/null; exit "$S"
        """
        return "exec sh -c " + Format.shellQuote(script)
    }

    private func session() -> Outcome {
        let sshPath = settings.resolvedSSHPath
        guard FileManager.default.isExecutableFile(atPath: sshPath) else {
            return Outcome(hadData: false, result: .failure(LocalizedMessage("找不到 ssh：%@", sshPath)))
        }
        let connectTimeout = max(2, Int(settings.sshTimeout) - 2)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: sshPath)
        process.arguments = [
            "-o", "BatchMode=yes",
            "-o", "StrictHostKeyChecking=accept-new",
            "-o", "ConnectTimeout=\(connectTimeout)",
            // 保活：Mac 睡眠、网络切换后能较快发现连接已死。
            "-o", "ServerAliveInterval=15",
            "-o", "ServerAliveCountMax=3",
            host.ssh,
            GPUStream.remoteCommand(host: host, interval: interval),
        ]
        let outPipe = Pipe()
        let errPipe = Pipe()
        // stdin 用一条由本进程持有写端的管道：本进程退出（哪怕被强杀）写端随之关闭，
        // 远端读到 EOF 就会结束 nvidia-smi。不能给 /dev/null，否则远端立刻读到 EOF。
        let inPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = inPipe
        process.environment = Shell.environment

        lock.lock()
        if stopped { lock.unlock(); return Outcome(hadData: false, result: .failure(LocalizedMessage("已停止"))) }
        do {
            try process.run()
        } catch {
            lock.unlock()
            return Outcome(hadData: false, result: .failure(LocalizedMessage("%@", error.localizedDescription)))
        }
        self.process = process
        _connects += 1
        lock.unlock()

        try? outPipe.fileHandleForWriting.close()
        try? errPipe.fileHandleForWriting.close()
        try? inPipe.fileHandleForReading.close()
        defer {
            // 先关 stdin 写端：让远端自己收尾，再关读端、结束本地 ssh。
            try? inPipe.fileHandleForWriting.close()
            try? outPipe.fileHandleForReading.close()
            try? errPipe.fileHandleForReading.close()
            if process.isRunning {
                Shell.forceTerminate(process)
                _ = Shell.waitForExit(process, timeout: 2)
            }
            lock.lock()
            self.process = nil
            lock.unlock()
        }

        let outFD = outPipe.fileHandleForReading.fileDescriptor
        let errFD = errPipe.fileHandleForReading.fileDescriptor
        var pending = [outFD, errFD]
        var lineBuffer = Data()
        var errBuffer = Data()
        var batch: [String] = []
        var hadData = false
        let started = Date()
        var lastData = Date()
        let firstDeadline = settings.sshTimeout + 5
        let stallLimit = Double(interval) * 2 + settings.sshTimeout + 5

        while !pending.isEmpty, !isStopped {
            var set = pending.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
            let ready = poll(&set, nfds_t(set.count), 300)
            if ready < 0 {
                if errno == EINTR { continue }
                break
            }
            if ready == 0 {
                if !hadData, Date().timeIntervalSince(started) > firstDeadline {
                    return Outcome(hadData: false, result: .offline(LocalizedMessage("连接超时（%@s）", Int(firstDeadline))))
                }
                if hadData, Date().timeIntervalSince(lastData) > stallLimit {
                    return Outcome(hadData: true, result: .offline(LocalizedMessage("超过 %@s 没有收到数据", Int(stallLimit))))
                }
                continue
            }
            for entry in set where entry.revents != 0 {
                var chunk = [UInt8](repeating: 0, count: 16384)
                let count = read(entry.fd, &chunk, chunk.count)
                if count <= 0 {
                    pending.removeAll { $0 == entry.fd }
                    continue
                }
                if entry.fd == errFD {
                    errBuffer.append(contentsOf: chunk[0..<count])
                    if errBuffer.count > 8192 { errBuffer = errBuffer.suffix(4096) }
                    continue
                }
                lastData = Date()
                lineBuffer.append(contentsOf: chunk[0..<count])
                while let newline = lineBuffer.firstIndex(of: 0x0A) {
                    let lineData = lineBuffer[lineBuffer.startIndex..<newline]
                    lineBuffer.removeSubrange(lineBuffer.startIndex...newline)
                    let line = String(decoding: lineData, as: UTF8.self).trimmingCharacters(in: .whitespaces)
                    guard !line.isEmpty else { continue }
                    if line == "@end" {
                        let result = GPUProbe.sample(batch.joined(separator: "\n"), newWindow: !hadData)
                        batch.removeAll()
                        emit(result)
                        if case .ok = result { hadData = true }
                    } else {
                        batch.append(line)
                    }
                }
            }
        }
        if process.isRunning, !Shell.waitForExit(process, timeout: 2) {
            return Outcome(hadData: hadData, result: .offline(LocalizedMessage("连接无响应")))
        }
        let status = process.isRunning ? -9 : process.terminationStatus
        let lastError = String(decoding: errBuffer, as: UTF8.self)
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last(where: { !$0.isEmpty }) ?? ""
        if status == 255 {
            return Outcome(hadData: hadData, result: .offline(lastError.isEmpty ? LocalizedMessage("ssh 退出码 255") : LocalizedMessage("%@", lastError)))
        }
        if status == 127 {
            return Outcome(hadData: hadData, result: .failure(LocalizedMessage("远端找不到 %@", host.nvidiaSmiCommand)))
        }
        return Outcome(hadData: hadData, result: .failure(lastError.isEmpty ? LocalizedMessage("采样连接退出（退出码 %@）", status) : LocalizedMessage("%@", lastError)))
    }
}

// MARK: - 采样循环

/// 值得提醒用户的状态变化。由 `GPUWatcher` 判定，交给界面层决定是否发通知。
enum GPUEvent {
    /// 运行中 → 确认空闲。附带本轮实验的持续时间（若已知）。
    case experimentFinished(label: String, duration: TimeInterval?)
    case training(String, TrainingNotice)
    case hostOffline(label: String, reason: String)
    case hostBackOnline(label: String)
}

/// 汇总各机器的 GPU 状态。两种采样方式（设置「保持连接」）：
/// - 常驻连接（默认）：每台一条 `GPUStream`，数据到达即判定。
/// - 每次新连接：定时器心跳，到点后并发执行一次性 `GPUProbe.probe`。
///
/// 降频：所有可连接的机器持续空闲「降频前连续空闲次数 × 采样间隔」后，改用空闲采样间隔；
/// 有机器开跑立即恢复。全部连不上不算空闲（应保持快间隔以便尽快恢复）。
final class GPUWatcher {
    var onUpdate: (([GPUHostStatus]) -> Void)?
    var onEvent: ((GPUEvent) -> Void)?
    var onArchivePending: ((Int) -> Void)?
    private let archiveWriter = DispatchQueue(label: "nodebar.archive", qos: .utility)
    private let archives: ArchiveQueue?
    private var retryTimer: DispatchSourceTimer?

    private let queue = DispatchQueue(label: "link.gpu.watch")
    private let probeQueue = DispatchQueue(label: "link.gpu.probe", attributes: .concurrent)
    private var timer: DispatchSourceTimer?
    private var batch: Shell.Batch?

    private var settings = Settings.current
    private var statuses: [GPUHostStatus] = []
    private var journals: [String: TrainingJournal] = [:]
    private let journalDirectory: String?
    init(journalDirectory: String? = Settings.directory) {
        self.journalDirectory = journalDirectory
        archives = journalDirectory.map { ArchiveQueue(directory: $0 + "/Pending Notes") }
    }

    private func flushArchives() {
        guard let archives else { return }
        let target = settings.archiveEnabled ? settings.archiveDirectory : nil
        archiveWriter.async { [weak self] in
            if let target { archives.flush(to: target) }
            let count = archives.count
            DispatchQueue.main.async { [weak self] in self?.onArchivePending?(count) }
        }
    }

    private func archive(_ experiment: GPUExperiment, label: String, end: Date, outcome: String? = nil) {
        guard let archives else { return }
        archiveWriter.sync { archives.enqueue(experiment, label: label, end: end, outcome: outcome) }
        flushArchives()
    }

    private var judges: [String: GPULoadJudge] = [:]
    private var lastProbeAt = Date.distantPast
    private var allIdleSince: Date?
    private var slowMode = false
    private var streams: [String: GPUStream] = [:]
    private var streamTokens: [String: UUID] = [:]
    /// 连续离线次数；连续 2 次才发离线通知，避免一次抖动就打扰用户。
    private var offlineStreaks: [String: Int] = [:]
    private var offlineNotified: Set<String> = []
    private var settingsObserver: NSObjectProtocol?

    private static let offlineNotifyStreak = 2

    private var currentInterval: TimeInterval { slowMode ? settings.gpuIdleInterval : settings.gpuInterval }

    func start() {
        settingsObserver = NotificationCenter.default.addObserver(
            forName: Settings.didChange, object: nil, queue: nil
        ) { [weak self] _ in
            let latest = Settings.current
            self?.queue.async { self?.apply(settings: latest) }
        }
        queue.async { [weak self] in
            guard let self else { return }
            if self.archives != nil {
                let retry = DispatchSource.makeTimerSource(queue: self.queue)
                retry.schedule(deadline: .now(), repeating: 60, leeway: .seconds(5))
                retry.setEventHandler { [weak self] in self?.flushArchives() }
                self.retryTimer = retry
                retry.resume()
            }
            self.configureMode()
        }
    }

    func stop() {
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
        settingsObserver = nil
        queue.sync { [weak self] in
            self?.stopSampling()
            self?.retryTimer?.cancel()
            self?.retryTimer = nil
        }
        archiveWriter.sync {}
    }

    /// 手动刷新 / 从睡眠唤醒：常驻模式下重建连接（旧连接很可能已失效），一次性模式下立即采样。
    func probeNow() {
        queue.async { [weak self] in
            guard let self else { return }
            guard self.settings.gpuMonitoring else { return }
            if self.settings.gpuKeepAlive {
                self.stopAllStreams()
                self.syncStreams()
            } else {
                self.lastProbeAt = .distantPast
                self.tick()
            }
        }
    }

    // MARK: - 模式与配置

    private func stopSampling() {
        timer?.cancel()
        timer = nil
        batch?.cancel()
        batch = nil
        stopAllStreams()
        lastProbeAt = .distantPast
    }

    private func configureMode() {
        guard settings.gpuMonitoring else { return }
        if settings.gpuKeepAlive {
            syncStreams()
        } else {
            armTimer()
            tick()
        }
    }

    private static func signature(_ host: GPUHost) -> String {
        "\(host.label)|\(host.ssh)|\(host.busyThreshold)|\(host.idleThreshold)|\(host.vramBusyThreshold)|\(host.vramIdleThreshold)|\(host.nvidiaSmiCommand)|\(host.desktopNames)|\(host.baselines.sorted { $0.key < $1.key })"
    }

    private func apply(settings latest: AppSettings) {
        let old = settings
        settings = latest
        if old.archiveEnabled != latest.archiveEnabled || old.archiveDirectory != latest.archiveDirectory {
            flushArchives()
        }
        if !latest.gpuMonitoring || !old.gpuMonitoring {
            stopSampling()
            statuses.removeAll()
            judges.removeAll()
            journals.values.forEach { $0.tracker.interrupt() }
            offlineStreaks.removeAll()
            offlineNotified.removeAll()
            allIdleSince = nil
            slowMode = false
            recordDiagnostics()
            publish()
            configureMode()
            return
        }
        let hostsChanged = old.hosts.map(GPUWatcher.signature) != latest.hosts.map(GPUWatcher.signature)
        if hostsChanged {
            // 调整判定条件只重置连续帧，保留同一 SSH 目标的实验起点和峰值。
            let unchanged = Set(latest.hosts.filter { host in
                old.hosts.contains { GPUWatcher.signature($0) == GPUWatcher.signature(host) }
            }.map(\.ssh))
            judges = judges.filter { unchanged.contains($0.key) }
            offlineStreaks = offlineStreaks.filter { unchanged.contains($0.key) }
            offlineNotified.formIntersection(unchanged)
            allIdleSince = nil
            slowMode = false
            statuses = latest.hosts.compactMap { host in
                guard var status = statuses.first(where: { $0.host.ssh == host.ssh }) else { return nil }
                if !unchanged.contains(host.ssh) {
                    journals[host.ssh]?.tracker.interrupt()
                    status.load = .unknown
                    status.cards = []
                    status.processes = []
                }
                status.host = host
                return status
            }
            publish()
        }
        let modeChanged = old.gpuKeepAlive != latest.gpuKeepAlive
        let connectionChanged = old.sshPath != latest.sshPath || old.sshTimeout != latest.sshTimeout
        if modeChanged || (!latest.gpuKeepAlive && (hostsChanged || connectionChanged)) {
            stopSampling()
            configureMode()
        } else if latest.gpuKeepAlive {
            if connectionChanged { stopAllStreams() }
            syncStreams()
        } else {
            if abs(old.gpuInterval - latest.gpuInterval) > 0.5 { armTimer() }
        }
    }

    // MARK: - 常驻连接

    /// 让常驻连接与配置一致：新增的建、删除的停、机器参数或采样间隔变了的重建。
    private func syncStreams() {
        guard settings.gpuMonitoring, settings.gpuKeepAlive else { return }
        let interval = currentInterval
        let wanted = Dictionary(uniqueKeysWithValues: settings.hosts.map { ($0.ssh, $0) })

        for (ssh, stream) in streams {
            let host = wanted[ssh]
            let stale = host == nil
                || GPUWatcher.signature(host!) != GPUWatcher.signature(stream.host)
                || stream.interval != max(1, Int(interval.rounded()))
            if stale {
                stream.stop()
                streams[ssh] = nil
                streamTokens[ssh] = nil
            }
        }
        for host in settings.hosts where streams[host.ssh] == nil {
            let token = UUID()
            let stream = GPUStream(host: host, interval: interval, settings: settings) { [weak self] result in
                self?.queue.async {
                    guard let self, self.streamTokens[host.ssh] == token else { return }
                    let current = self.settings.hosts.first { $0.ssh == host.ssh } ?? host
                    self.apply(results: [host.ssh: result], hosts: [current])
                }
            }
            streams[host.ssh] = stream
            streamTokens[host.ssh] = token
            stream.start()
        }
        if settings.hosts.isEmpty, !statuses.isEmpty {
            statuses = []
            publish()
        }
    }

    private func stopAllStreams() {
        streams.values.forEach { $0.stop() }
        streams.removeAll()
        streamTokens.removeAll()
    }

    // MARK: - 每次新连接

    /// 心跳 = 快间隔；每次心跳再判断是否「到点」，所以降频不需要重建定时器。
    private func armTimer() {
        timer?.cancel()
        let source = DispatchSource.makeTimerSource(queue: queue)
        let interval = settings.gpuInterval
        source.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(500))
        source.setEventHandler { [weak self] in self?.tick() }
        source.resume()
        timer = source
    }

    private func tick() {
        guard batch == nil, settings.gpuMonitoring, !settings.gpuKeepAlive else { return }

        let hosts = settings.hosts
        guard !hosts.isEmpty else {
            if !statuses.isEmpty {
                statuses = []
                publish()
            }
            return
        }

        guard Date().timeIntervalSince(lastProbeAt) >= currentInterval - 0.5 else { return }

        let batch = Shell.Batch()
        self.batch = batch
        lastProbeAt = Date()

        let group = DispatchGroup()
        let lock = NSLock()
        var results: [String: GPUProbeResult] = [:]
        let snapshot = settings

        for host in hosts {
            group.enter()
            probeQueue.async {
                let result = GPUProbe.probe(host: host, settings: snapshot, batch: batch)
                lock.lock()
                results[host.ssh] = result
                lock.unlock()
                group.leave()
            }
        }

        group.notify(queue: queue) { [weak self] in
            guard let self, self.batch === batch else { return }
            self.batch = nil
            lock.lock()
            let collected = results
            lock.unlock()
            // 机器配置变更会取消整个批次，上面的身份检查已排除旧结果。
            self.apply(results: collected, hosts: hosts)
        }
    }

    // MARK: - 判定

    private func apply(results: [String: GPUProbeResult], hosts: [GPUHost]) {
        let now = Date()
        var updated: [String: GPUHostStatus] = [:]
        var events: [GPUEvent] = []

        for host in hosts {
            let old = statuses.first { $0.host.ssh == host.ssh }
            let previous = old?.load ?? .unknown
            var judge = judges[host.ssh] ?? GPULoadJudge()
            var status = GPUHostStatus(host: host)
            status.experiment = old?.experiment

            switch results[host.ssh] ?? .offline(LocalizedMessage("无结果")) {
            case .ok(let cards, let processes, let newWindow):
                status.cards = cards
                status.updatedAt = now
                // 静默重试成功也会中断连续采样，不能把重连前后的空闲帧拼成三帧。
                let recovering = newWindow && old?.busySince != nil
                if recovering { judge.reset() }
                status.load = judge.next(cards: cards, previous: recovering ? .unknown : previous, host: host)
                if status.load == .failed {
                    status.detail = LocalizedMessage("GPU 数据不完整或卡号重复")
                } else {
                    status.processes = cards.first?.uuid == nil ? processes :
                        cards.flatMap { $0.workload(host).jobs }.sorted { $0.memoryMiB > $1.memoryMiB }
                }
            case .offline(let reason):
                status.load = .offline
                status.detail = reason
                // 离线时保留上一帧的数据与时间，菜单里能看到「最后一次看到的样子」。
                status.cards = old?.cards ?? []
                status.updatedAt = old?.updatedAt
                judge.reset()
            case .failure(let message):
                status.load = .failed
                status.detail = message
                judge.reset()
            }

            if status.cards.first?.uuid != nil || journals[host.ssh] != nil {
                if let journalDirectory {
                    let journal = journals[host.ssh] ?? TrainingJournal(directory: journalDirectory, target: host.ssh)
                    journals[host.ssh] = journal
                    if status.load == .failed || status.load == .offline {
                        journal.tracker.interrupt()
                    } else {
                        if case .ok(_, _, true) = results[host.ssh] { journal.tracker.interrupt() }
                        let notices = journal.tracker.observe(status.cards, host: host, now: now,
                            watchLowUsage: settings.notifyLowUsage, maxGap: 2 * currentInterval + settings.sshTimeout + 5)
                        for notice in notices {
                            events.append(.training(host.label, notice))
                            if settings.archiveEnabled && !notice.outcome.isWarning {
                                archive(notice.experiment, label: host.label, end: notice.end,
                                        outcome: notice.summary + " · " + notice.name)
                            }
                        }
                        journal.save()
                    }
                    let pending = journal.tracker.pendingCards
                    for i in status.cards.indices {
                        status.cards[i].confirmingRelease = pending.contains(status.cards[i].uuid ?? "")
                    }
                    status.experiment = journal.tracker.earliest
                    if !pending.isEmpty && status.load == .idle { status.load = .unknown }
                }
            } else {
                // 只在判定器确认空闲时结算一次。断线和不完整帧保留本轮记录，不更新峰值。
                if status.load == .running && status.experiment == nil {
                    status.experiment = GPUExperiment(startedAt: now)
                }
                if status.load == .running || status.load == .unknown {
                    let used = status.memUsed ?? 0
                    status.experiment?.observe(memoryMiB: used, largest: status.processes.first)
                } else if status.load == .idle, let experiment = status.experiment {
                    events.append(.experimentFinished(label: host.label, duration: now.timeIntervalSince(experiment.startedAt)))
                    if settings.archiveEnabled {
                        archive(experiment, label: host.label, end: now)
                    }
                    status.experiment = nil
                }

            }

            // 离线通知：连续多轮才算，恢复时再报一次。
            if status.load == .offline {
                let streak = (offlineStreaks[host.ssh] ?? 0) + 1
                offlineStreaks[host.ssh] = streak
                if streak >= GPUWatcher.offlineNotifyStreak, !offlineNotified.contains(host.ssh) {
                    offlineNotified.insert(host.ssh)
                    events.append(.hostOffline(label: host.label, reason: status.detail.description))
                }
            } else {
                offlineStreaks[host.ssh] = 0
                if offlineNotified.remove(host.ssh) != nil {
                    events.append(.hostBackOnline(label: host.label))
                }
            }

            judges[host.ssh] = judge
            updated[host.ssh] = status
        }

        statuses = settings.hosts.compactMap { host in
            updated[host.ssh] ?? statuses.first { $0.host.ssh == host.ssh }
        }
        updateIdleMode(now: now)
        recordDiagnostics()
        publish()
        if !events.isEmpty {
            DispatchQueue.main.async { [weak self] in
                guard Settings.current.gpuMonitoring else { return }
                events.forEach { self?.onEvent?($0) }
            }
        }
    }

    /// 只有「至少一台能取到数据、且没有任何一台在跑」才计入空闲时长。
    private func updateIdleMode(now: Date) {
        let anyRunning = statuses.contains { $0.load == .running || $0.load == .unknown }
        let anyUsable = statuses.contains { $0.load != .offline && $0.load != .failed && !$0.cards.isEmpty }
        if anyRunning || !anyUsable {
            allIdleSince = nil
        } else if allIdleSince == nil {
            allIdleSince = now
        }
        let threshold = Double(settings.idleStreakLimit) * settings.gpuInterval
        let slow = allIdleSince.map { now.timeIntervalSince($0) >= threshold - 0.5 } ?? false
        guard slow != slowMode else { return }
        slowMode = slow
        // 常驻模式下间隔写在远端命令里，切换快慢需要重建连接（一次握手，很少发生）。
        if settings.gpuKeepAlive { syncStreams() }
    }

    /// 把环境与探测结果落到偏好里（`defaults read com.luxiaogen.nodebar gpuDiagnostics`），
    /// 便于在没有 GUI、无法截图的情况下排查「明明可达却显示离线」。
    private func recordDiagnostics() {
        var lines = [Diagnostics.gpu(settings: settings, statuses: statuses)]
        lines.append(L("间隔=%@s 降频=%@", Int(currentInterval), slowMode))
        for (index, status) in statuses.enumerated() {
            if let connects = streams[status.host.ssh]?.connects {
                lines.append(L("主机 %@ 建连=%@", index + 1, connects))
            }
        }
        // 时间戳放在比较之外：内容不变时不必每轮都写偏好。
        let body = lines.joined(separator: "\n")
        if UserDefaults.standard.string(forKey: "gpuDiagnosticsBody") != body {
            UserDefaults.standard.set(body, forKey: "gpuDiagnosticsBody")
            UserDefaults.standard.set(L("时间 %@\n", Date()) + body, forKey: "gpuDiagnostics")
        }
    }

    private func publish() {
        let snapshot = statuses
        DispatchQueue.main.async { [weak self] in
            self?.onUpdate?(snapshot)
        }
    }
}

/// 诊断只使用固定字段和计数，不拼接主机、路径、配置文本或外部命令的输出。
enum Diagnostics {
    static func gpu(settings: AppSettings, statuses: [GPUHostStatus]) -> String {
        let fds = (try? FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count) ?? -1
        let ssh = FileManager.default.isExecutableFile(atPath: settings.resolvedSSHPath)
        var lines = [L("SSH 可用=%@ FD=%@ Shell未收尾=%@", ssh, fds, Shell.outstanding)]
        if settings.gpuMonitoring {
            let mode = settings.gpuKeepAlive ? L("常驻连接") : L("每次新连接")
            lines.append(L("GPU 模式=%@ 主机数=%@", mode, settings.hosts.count))
            for (index, status) in statuses.enumerated() {
                lines.append(L("主机 %@ %@", index + 1, status.displayLabel))
            }
        } else {
            lines.append(L("GPU 已暂停"))
        }
        return lines.joined(separator: "\n")
    }

    static func report(snapshot: Snapshot, statuses: [GPUHostStatus]) -> String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        return [
            "NodeBar \(version)",
            L("设置问题数=%@", Settings.issues.count),
            L("Tailscale 可用=%@ 链路=%@", Tailscale.binary != nil, snapshot.state.kind),
            gpu(settings: Settings.current, statuses: statuses),
        ].joined(separator: "\n")
    }
}
