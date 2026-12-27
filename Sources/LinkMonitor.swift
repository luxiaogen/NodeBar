import Foundation

/// 链路状态。
enum LinkState {
    case idle
    case notInstalled
    case noPeers
    case probing
    case direct(endpoint: String, ms: Int?)
    case relay(region: String, ms: Int?)
    case unavailable(String)

    var isDirect: Bool { if case .direct = self { return true }; return false }
    var isRelay: Bool { if case .relay = self { return true }; return false }

    /// 粗粒度类别，用来判断「状态是否真的变了」（延迟抖动不算变化）。
    var kind: String {
        switch self {
        case .idle: return "idle"
        case .notInstalled: return "notInstalled"
        case .noPeers: return "noPeers"
        case .probing: return "probing"
        case .direct: return "direct"
        case .relay: return "relay"
        case .unavailable: return "unavailable"
        }
    }
}

/// 一次刷新后的完整视图，供菜单栏渲染。
struct Snapshot {
    var peer: TailPeer?
    var peerLabel: String = "—"
    var peerIP: String = ""
    var state: LinkState = .idle
    /// 非 Tailscale 的直连目标（例如经由 subnet 路由或局域网地址）。
    var nonTailscaleTarget: String?
    var rdSession: RDSession?
    var rdRelay: RDSession?
    var rdLastID: String?
    var active: Bool = false
    var relayServer: String?
    var rendezvousServer: String?
    var note: String = ""
    var updatedAt: Date?
    /// 在线节点列表，供菜单直接使用（避免在打开菜单时再拉起子进程）。
    var peers: [TailPeer] = []
    var history: (online: Int, date: Date)?
    /// 当前链路类别（直连/中转…）从何时开始，用于显示「已直连 12 分钟」。
    var stateSince: Date?
}

/// 探测策略（两级信号，兼顾准确性与开销）：
///
/// 1. **观测信号（零成本、每 2s）**：`tailscale status --json` 的 `CurAddr`。
///    该字段反映当前实际使用的直连端点；非空即表示流量正走 P2P 直连，为空则表示走 DERP 中继。
///    它不产生任何网络流量，是稳态下最忠实的状态来源。
///
/// 2. **诊断信号（按需）**：`tailscale ping`。它打印每个响应实际经过的路径，
///    当 CurAddr 为空但链路活跃时用它区分"尚未建立直连"与"确实只能中转"。
///    注意首包几乎必定走 DERP，必须看是否出现过 `via <公网IP:端口>`，不能据首行判定。
///
/// 3. 仅在链路活跃时才发探测包；空闲时完全不产生流量。
final class LinkMonitor {
    var onUpdate: ((Snapshot) -> Void)?
    /// 正在使用的连接从直连掉到中转时回调（主线程）。参数：节点名、中转说明。
    var onRelayFallback: ((String, String) -> Void)?

    /// 两个开关由主线程写、工作队列读，用锁保护，避免 String 的数据竞争。
    private let optionLock = NSLock()
    private var _pinnedPeerIP = ""
    private var _autoProbe = true

    /// 固定监控某个 Tailscale IP；为空表示自动跟随当前活动连接。
    var pinnedPeerIP: String {
        get { optionLock.lock(); defer { optionLock.unlock() }; return _pinnedPeerIP }
        set { optionLock.lock(); _pinnedPeerIP = newValue; optionLock.unlock() }
    }
    var autoProbe: Bool {
        get { optionLock.lock(); defer { optionLock.unlock() }; return _autoProbe }
        set { optionLock.lock(); _autoProbe = newValue; optionLock.unlock() }
    }

    private let work = DispatchQueue(label: "link.monitor.work")
    private var timer: Timer?
    private var settingsObserver: NSObjectProtocol?
    /// 已排队但尚未执行的常规检查。`tailscale ping` 一次可能十几秒，
    /// 期间定时器照常触发；不合并的话会在队列里堆起一串检查，ping 结束后连续爆发执行。
    private let pendingLock = NSLock()
    private var regularPending = false

    private var previousCounters: [String: (rx: Double, tx: Double)] = [:]
    private var lastOnline: (online: Int, date: Date)?
    private var lastProbeAt = Date.distantPast
    private var currentState: LinkState = .idle
    private var latencyCache: [String: Int] = [:]
    private var lastSnapshot = Snapshot()
    private var stateSince: Date?
    private var stateKind = ""
    private var stateTarget = ""

    /// 在主线程调用。
    func start() {
        armTimer()
        settingsObserver = NotificationCenter.default.addObserver(
            forName: Settings.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            if abs((self.timer?.timeInterval ?? 0) - Settings.current.pollInterval) > 0.01 { self.armTimer() }
            self.requestTick(deep: false)
        }
        requestTick(deep: true)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
        settingsObserver = nil
    }

    private func armTimer() {
        timer?.invalidate()
        let timer = Timer(timeInterval: Settings.current.pollInterval, repeats: true) { [weak self] _ in
            self?.requestTick(deep: false)
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// 手动触发一次完整检测。
    func probeNow() {
        requestTick(deep: true, force: true)
    }

    private func requestTick(deep: Bool, force: Bool = false) {
        if !force {
            pendingLock.lock()
            let alreadyQueued = regularPending
            regularPending = true
            pendingLock.unlock()
            if alreadyQueued { return }
        }
        work.async { [weak self] in
            guard let self else { return }
            if !force {
                self.pendingLock.lock()
                self.regularPending = false
                self.pendingLock.unlock()
            }
            if force {
                // 完整探测可能耗时数秒（复核 DERP 时更久），先给出"探测中"反馈。
                self.lastSnapshot.state = .probing
                self.publish(self.lastSnapshot)
            }
            self.tick(deep: deep, force: force)
        }
    }

    private func publish(_ snapshot: Snapshot) {
        DispatchQueue.main.async { [weak self] in
            self?.onUpdate?(snapshot)
        }
    }

    // MARK: - 主循环

    private func tick(deep: Bool, force: Bool) {
        let now = Date()
        let settings = Settings.current
        let activityThreshold = settings.activityThreshold
        let pinnedPeerIP = self.pinnedPeerIP
        let autoProbe = self.autoProbe

        let peers: [TailPeer]
        let statusProblem: LinkState?
        switch Tailscale.peers() {
        case .success(let current):
            peers = current
            statusProblem = current.isEmpty ? .noPeers : nil
        case .failure(.missing):
            peers = []
            statusProblem = .notInstalled
        case .failure(.failed(let reason)):
            peers = []
            statusProblem = .unavailable(reason)
        }
        let onlinePeers = peers.filter { $0.online }
        if peers.isEmpty {
            latencyCache.removeAll()
            if case .noPeers = statusProblem { lastOnline = nil }
        } else {
            lastOnline = (onlinePeers.count, now)
        }

        let sessions = RustDesk.sessions()
        let realSessions = sessions.filter { $0.kind != .idServer }
        let lastID = RustDesk.lastRemoteID()
        let server = RustDesk.serverInfo()

        // 1) 各节点流量增量，用于识别"哪个节点正在被真正使用"
        var deltas: [String: Double] = [:]
        for peer in onlinePeers {
            let key = peer.ip4
            if let previous = previousCounters[key] {
                deltas[key] = max(0, (peer.rx - previous.rx) + (peer.tx - previous.tx))
            } else {
                deltas[key] = 0
            }
            previousCounters[key] = (peer.rx, peer.tx)
        }
        previousCounters = previousCounters.filter { key, _ in onlinePeers.contains { $0.ip4 == key } }

        // 2) 选定监控目标：固定节点 > RustDesk 会话目标 > 流量最大的节点 > 上次连接目标
        var targetPeer: TailPeer?
        var nonTailscale: String?
        if !pinnedPeerIP.isEmpty {
            targetPeer = peers.first { $0.ip4 == pinnedPeerIP }
        } else if let session = realSessions.first(where: { $0.kind == .direct }) {
            targetPeer = peers.first { $0.ip4 == session.remoteHost }
            if targetPeer == nil, !RustDesk.isTailscaleIP(session.remoteHost) {
                nonTailscale = session.remoteHost
            }
        } else if let busiest = deltas.filter({ $0.value > activityThreshold }).max(by: { $0.value < $1.value }) {
            targetPeer = peers.first { $0.ip4 == busiest.key }
        } else if !peers.isEmpty {
            if let lastID { targetPeer = peers.first { $0.ip4 == lastID } }
            if targetPeer == nil, let recent = RustDesk.recentTailscalePeerIP() {
                targetPeer = peers.first { $0.ip4 == recent }
            }
        }

        // 3) 活跃判定
        var active = !realSessions.isEmpty
        if !pinnedPeerIP.isEmpty { active = true }
        if let peer = targetPeer, (deltas[peer.ip4] ?? 0) > activityThreshold { active = true }

        // 4) 状态判定：RustDesk 层中继优先级最高（经 hbbr 转发时无论 Tailscale 如何都不是直连）
        let relaySession = realSessions.first { $0.kind == .relay }
        let targetIP = targetPeer?.ip4 ?? nonTailscale ?? ""
        if targetIP != stateTarget || lastSnapshot.rdRelay != nil {
            currentState = .idle
            lastProbeAt = .distantPast
        }
        let state: LinkState
        if relaySession != nil {
            state = .relay(region: "RustDesk 中继", ms: nil)
        } else if let address = nonTailscale {
            state = .direct(endpoint: address, ms: nil)
        } else if let statusProblem {
            state = statusProblem
        } else if !active && !force {
            state = .idle
        } else if let peer = targetPeer, peer.online {
            if !peer.curAddr.isEmpty && !force {
                state = .direct(endpoint: peer.curAddr, ms: latencyCache[peer.ip4])
            } else if autoProbe || force {
                let interval = currentState.isRelay ? settings.relayRecheck : settings.directRecheck
                if force || now.timeIntervalSince(lastProbeAt) >= interval {
                    lastProbeAt = now
                    state = probe(peer: peer, deep: deep)
                } else {
                    state = currentState
                }
            } else {
                state = .unavailable("没有直连端点，自动探测已关闭")
            }
        } else if active {
            state = .unavailable("目标节点离线或不在当前网络中")
        } else {
            state = .idle
        }
        currentState = state
        if !active || statusProblem != nil || targetPeer?.online != true { lastProbeAt = .distantPast }

        // 5) 组装快照
        var label = targetPeer?.shortName ?? nonTailscale ?? "—"
        if let peer = targetPeer, let alias = RustDesk.peerInfo(for: peer.ip4).alias, !alias.isEmpty {
            label = alias
        }

        var snapshot = Snapshot()
        snapshot.peer = targetPeer
        snapshot.peerLabel = label
        snapshot.peerIP = targetIP
        snapshot.state = state
        snapshot.nonTailscaleTarget = nonTailscale
        snapshot.rdSession = realSessions.first
        snapshot.rdRelay = relaySession
        snapshot.rdLastID = lastID
        snapshot.active = active
        snapshot.relayServer = server.relay ?? server.rendezvous
        snapshot.rendezvousServer = server.rendezvous
        snapshot.updatedAt = now
        snapshot.peers = onlinePeers
        if statusProblem != nil { snapshot.history = lastOnline }

        // 状态持续时间 + 「直连 → 中转」回落提醒。只比较类别，延迟变化不算。
        let kind = state.kind
        let target = snapshot.peerIP
        if kind != stateKind || target != stateTarget {
            let fellBack = stateKind == "direct" && kind == "relay" && target == stateTarget && active
            stateKind = kind
            stateTarget = target
            stateSince = now
            if fellBack, case .relay(let region, _) = state {
                let name = label
                DispatchQueue.main.async { [weak self] in self?.onRelayFallback?(name, region) }
            }
        }
        snapshot.stateSince = stateSince

        lastSnapshot = snapshot
        publish(snapshot)
    }

    /// 用 `tailscale ping` 判定链路。返回可达的最优状态。
    private func probe(peer: TailPeer, deep: Bool) -> LinkState {
        switch Tailscale.ping(peer.ip4, count: deep ? 5 : 1, timeout: deep ? 16 : 6) {
        case .direct(let endpoint, let ms):
            latencyCache[peer.ip4] = ms
            return .direct(endpoint: endpoint, ms: ms)
        case .relay(let region, _):
            // 首包走 DERP 属正常现象，必须复核后再判定为中转。
            switch Tailscale.ping(peer.ip4, count: 5, timeout: 16) {
            case .direct(let endpoint, let ms):
                latencyCache[peer.ip4] = ms
                return .direct(endpoint: endpoint, ms: ms)
            case .relay(let confirmed, let ms):
                latencyCache[peer.ip4] = ms
                return .relay(region: confirmed.isEmpty ? region : confirmed, ms: ms)
            case .failed(let message):
                return .unavailable(message)
            }
        case .failed(let message):
            return .unavailable(message)
        }
    }
}
