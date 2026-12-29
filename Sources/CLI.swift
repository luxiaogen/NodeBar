import Cocoa

// MARK: - 设置文件自检（打印解析结果，并演练宽容解析与往返一致性）

func runConfigTest() {
    print("== 设置文件 ==")
    print("路径 : \(Settings.path)")
    let issues = Settings.issues
    print(issues.isEmpty ? "问题 : 无" : "问题 :\n" + issues.map { "   · \($0.text)" }.joined(separator: "\n"))
    let s = Settings.current
    print("Tailscale 命令 : \(s.tailscaleCLI ?? "自动") → \(Tailscale.binary ?? "未找到")")
    print("RustDesk 应用  : \(s.resolvedRustDeskApp)  存在=\(FileManager.default.fileExists(atPath: s.resolvedRustDeskApp))")
    print("RustDesk 配置  : \(s.resolvedRustDeskConfigDir)  存在=\(FileManager.default.fileExists(atPath: s.resolvedRustDeskConfigDir))")
    print("ssh            : \(s.resolvedSSHPath)")
    print("链路 : 检查 \(s.pollInterval)s / 直连复核 \(s.directRecheck)s / 中转复核 \(s.relayRecheck)s / 活跃 \(Int(s.activityThreshold))B / 端口 直连\(s.rustDeskDirectPort) 中继\(s.rustDeskRelayPort)")
    print("GPU  : 采样 \(s.gpuInterval)s / 空闲 \(s.gpuIdleInterval)s / 降频 \(s.idleStreakLimit) 次 / ssh 超时 \(s.sshTimeout)s")
    print("通知 : 实验结束=\(s.notifyExperimentDone) 离线=\(s.notifyHostOffline) 中转=\(s.notifyRelay)")
    for host in s.hosts {
        print("机器 : \(host.label) ssh=\(host.ssh) busy≥\(host.busyThreshold)% idle≤\(host.idleThreshold)% 显存 \(host.vramBusyThreshold / 1024)/\(host.vramIdleThreshold / 1024)GB smi=\(host.nvidiaSmiCommand)")
    }

    print("\n== 宽容解析演练 ==")
    let sample = """
    【GPU 监控】
    采样间隔 = 45 秒
    空闲采样间隔=3
    [机器:A100]
    SSH目标 = demo@gpu.example   # 行尾注释
    忙碌显存 = 4 GB
    启用 = 是
    [机器：停用的]
    ssh 目标 = off-host
    启用 = 关
    [机器：没目标]
    [奇怪的分组]
    x = 1
    [链路检测]
    检查间隔 = abc
    RustDesk 中继端口 = 70000
    拼错的项 = 1
    """
    let (parsed, sampleIssues) = Settings.parse(sample)
    print("采样间隔=\(parsed.gpuInterval)（期望 45）  空闲间隔=\(parsed.gpuIdleInterval)（3 低于下限→默认 120）")
    print("机器=\(parsed.hosts.map { "\($0.label)@\($0.ssh) 显存忙碌=\($0.vramBusyThreshold / 1024)GB" })（期望仅 A100、4GB）")
    print("检查间隔=\(parsed.pollInterval)（写错→默认 2）  中继端口=\(parsed.rustDeskRelayPort)（越界→默认 21117）")
    for issue in sampleIssues { print("   · \(issue.text)") }

    print("\n== 往返一致性（生成 → 解析）==")
    let (roundTrip, roundIssues) = Settings.parse(Settings.render(s))
    let same = roundTrip.hosts.map { $0.ssh } == s.hosts.map { $0.ssh }
        && roundTrip.gpuInterval == s.gpuInterval && roundTrip.pollInterval == s.pollInterval
        && roundTrip.tailscaleCLI == s.tailscaleCLI && roundTrip.rustDeskRelayPort == s.rustDeskRelayPort
    print("问题数=\(roundIssues.count)  一致=\(same ? "是" : "否")")
}

/// 演练偏好窗口的保存路径：停用的机器必须原样保留，否则在窗口里点一次保存就会把它删掉。
func runSaveRoundTrip() {
    var s = AppSettings()
    var off = GPUHost(label: "停用", ssh: "off-host", busy: 40, vramBusyGb: 5.5)
    off.enabled = false
    s.configuredHosts = [GPUHost(label: "A", ssh: "a", nvidiaSmi: "/usr/bin/nvidia-smi"), off]
    s.tailscaleCLI = "~/bin/tailscale"; s.gpuKeepAlive = false; s.notifyRelay = true; s.activityThreshold = 8192
    let (back, issues) = Settings.parse(Settings.render(s))
    let ok = back.configuredHosts.count == 2 && back.hosts.count == 1
        && back.configuredHosts[1].enabled == false && back.configuredHosts[1].vramBusyThreshold == 5.5 * 1024
        && back.configuredHosts[1].busyThreshold == 40 && back.configuredHosts[0].nvidiaSmi == "/usr/bin/nvidia-smi"
        && back.tailscaleCLI == "~/bin/tailscale" && back.gpuKeepAlive == false && back.notifyRelay
        && back.activityThreshold == 8192
    print("偏好保存往返：问题数=\(issues.count) 停用机器保留=\(back.configuredHosts.count == 2) 全部一致=\(ok ? "是" : "否")")
}

// MARK: - 自检模式（无需 GUI，用于验证探测逻辑）

func runSelfTest() {
    print("== 环境 ==")
    print("tailscale CLI : \(Tailscale.binary ?? "未找到")")
    let server = RustDesk.serverInfo()
    print("RustDesk ID   : \(server.rendezvous ?? "-")")
    print("RustDesk 中继 : \(server.relay ?? "-")")
    print("上次连接目标  : \(RustDesk.lastRemoteID() ?? "-")")

    let peers: [TailPeer]
    switch Tailscale.peers() {
    case .success(let current): peers = current
    case .failure(.missing): print("未安装 Tailscale"); peers = []
    case .failure(.failed(let reason)): print(reason); peers = []
    }
    print("\n== Tailscale 节点 (\(peers.count)) ==")
    for peer in peers {
        print(String(
            format: "%-10@ %-16@ online=%@ relay=%-4@ curAddr=%@ tx=%.0f rx=%.0f",
            peer.shortName as NSString,
            peer.ip4 as NSString,
            peer.online ? "Y" : "N",
            peer.relay as NSString,
            peer.curAddr.isEmpty ? "-" : peer.curAddr as NSString,
            peer.tx, peer.rx
        ))
    }

    print("\n== RustDesk 连接 ==")
    let sessions = RustDesk.sessions()
    if sessions.isEmpty { print("(无已建立连接)") }
    for session in sessions {
        print("\(session.kind.label)\t\(session.remoteHost):\(session.remotePort)")
    }

    print("\n== 链路探测 (tailscale ping --c 5) ==")
    for peer in peers where peer.online {
        let started = Date()
        let route = Tailscale.ping(peer.ip4, count: 5, timeout: 20)
        let cost = Int(Date().timeIntervalSince(started) * 1000)
        let desc: String
        switch route {
        case .direct(let endpoint, let ms): desc = "直连 \(endpoint) \(ms.map { "\($0)ms" } ?? "")"
        case .relay(let region, let ms): desc = "中转 DERP(\(region)) \(ms.map { "\($0)ms" } ?? "")"
        case .failed(let message): desc = "失败: \(message)"
        }
        print("→ \(peer.shortName) (\(peer.ip4)): \(desc)  [耗时 \(cost)ms]")
    }
}

// MARK: - GPU 监控自检（无 GUI）

func runGPUTest() {
    let config = Settings.current
    print("== 配置 ==")
    print("文件     : \(Settings.path)")
    for issue in Settings.issues { print("设置问题 : \(issue.text)") }
    print("采样间隔 : \(Int(config.gpuInterval))s（连续 \(config.idleStreakLimit) 次全空闲后降为 \(Int(config.gpuIdleInterval))s）")
    if config.hosts.isEmpty { print("监控机器 : （未配置）") }
    for host in config.hosts {
        print(String(
            format: "   %-8@ ssh=%-20@ busy≥%.0f%%  idle≤%.0f%%",
            host.label as NSString,
            host.ssh as NSString,
            host.busyThreshold,
            host.idleThreshold
        ))
    }

    guard config.gpuMonitoring else { print("GPU 监控已暂停"); return }
    guard !config.hosts.isEmpty else {
        print("\n无监控目标。")
        return
    }

    print("\n== 探测 ==")
    for host in config.hosts {
        let started = Date()
        let result = GPUProbe.probe(host: host)
        let cost = Int(Date().timeIntervalSince(started) * 1000)
        switch result {
        case .ok(let cards, _, _):
            print("\(host.label)  [\(cost)ms]  \(cards.count) 张卡")
            for card in cards {
                print(String(
                    format: "     卡%d  %@  %.0f%%  %.1f/%.1f GB",
                    card.index,
                    card.name as NSString,
                    card.util,
                    card.memUsed / 1024,
                    card.memTotal / 1024
                ))
                let load = card.workload(host)
                print("     \(card.availability(host))" + (card.snapshot == nil ? "" :
                      " · 桌面 \(load.desktopMiB) MiB · 计算 \(load.computeMiB) MiB · 可用 \(card.freeMiB.map(Format.gb) ?? "—") GB"))
            }
        case .offline(let reason):
            print("\(host.label)  [\(cost)ms]  离线 — \(reason)")
        case .failure(let message):
            print("\(host.label)  [\(cost)ms]  异常 — \(message)")
        }
    }

    let demo = GPUHost(label: "demo", ssh: "demo", busy: 30, idle: 10, vramBusyGb: 3, vramIdleGb: 2)

    print("\n== 判定演练 A：利用率大起大落（显存始终 1.5 GB，属常态基线）==")
    var judge = GPULoadJudge()
    var state: GPULoad = .unknown
    for (index, util) in [0.0, 0, 95, 92, 96, 3, 0, 1, 0, 0, 0, 45].enumerated() {
        state = judge.next(cards: [GPUCard(index: 0, name: "Demo", util: util, memUsed: 1536, memTotal: 16384)], previous: state, host: demo)
        print(String(format: "   第%2d 帧  利用率 %3.0f%%  显存 1.5GB  →  %@",
                     index + 1, util, state.label as NSString))
    }

    print("\n== 判定演练 B：利用率掉到 0，但显存仍被占 7 GB（实验进程还活着）==")
    judge = GPULoadJudge()
    state = .unknown
    for (index, util) in [98.0, 0, 0, 0, 0, 0, 0, 0].enumerated() {
        state = judge.next(cards: [GPUCard(index: 0, name: "Demo", util: util, memUsed: 7168, memTotal: 16384)], previous: state, host: demo)
        print(String(format: "   第%2d 帧  利用率 %3.0f%%  显存 7.0GB  →  %@",
                     index + 1, util, state.label as NSString))
    }

    print("\n== 判定演练 C：实验真的结束（显存回落到 1.2 GB）==")
    for (index, util) in [0.0, 0, 0, 0].enumerated() {
        state = judge.next(cards: [GPUCard(index: 0, name: "Demo", util: util, memUsed: 1229, memTotal: 16384)], previous: state, host: demo)
        print(String(format: "   第%2d 帧  利用率 %3.0f%%  显存 1.2GB  →  %@",
                     index + 1, util, state.label as NSString))
    }
}

// MARK: - 观测模式（无 GUI，把状态机的每次变化打印到终端）

func describe(_ snapshot: Snapshot) -> String {
    let target = snapshot.peerIP.isEmpty ? "无目标" : "\(snapshot.peerLabel) \(snapshot.peerIP)"
    let detail: String
    switch snapshot.state {
    case .direct(let endpoint, let ms): detail = "直连 \(endpoint)\(ms.map { " \($0)ms" } ?? "")"
    case .relay(let region, let ms): detail = "中转 \(region)\(ms.map { " \($0)ms" } ?? "")"
    case .probing: detail = "探测中"
    case .idle: detail = "待机"
    case .notInstalled: detail = "未安装 Tailscale"
    case .noPeers: detail = "暂无节点"
    case .unavailable(let reason): detail = "失败(\(reason))"
    }
    var session = "无会话"
    if let rd = snapshot.rdSession { session = "RustDesk \(rd.kind.label) → \(rd.remoteHost):\(rd.remotePort)" }
    return "\(detail)  |  \(target)  |  \(session)  |  活跃=\(snapshot.active ? "Y" : "N")"
}

func describeGPU(_ status: GPUHostStatus) -> String {
    switch status.load {
    case .offline:
        return "\(status.host.label)=离线"
    case .failed:
        return "\(status.host.label)=异常(\(status.detail))"
    default:
        let peak = status.peakUtil.map { String(format: "%.0f%%", $0) } ?? "—"
        return "\(status.host.label)=\(peak)[\(status.displayLabel)]"
    }
}

func runWatch(seconds: TimeInterval) {
    let defaults = UserDefaults.standard
    let monitor = LinkMonitor()
    monitor.pinnedPeerIP = defaults.string(forKey: "pinnedPeer") ?? ""
    monitor.autoProbe = defaults.object(forKey: "autoProbe") as? Bool ?? true

    let formatter = DateFormatter()
    formatter.dateFormat = "HH:mm:ss"
    var previous = ""

    monitor.onUpdate = { snapshot in
        let line = describe(snapshot)
        if line != previous {
            previous = line
            print("[\(formatter.string(from: Date()))] \(line)")
            fflush(stdout)
        }
    }

    let gpu = GPUWatcher(journalDirectory: nil)
    var previousGPU = ""
    gpu.onUpdate = { statuses in
        let line = statuses.map(describeGPU).joined(separator: "  ")
        if line != previousGPU {
            previousGPU = line
            print("[\(formatter.string(from: Date()))] GPU  \(line)")
            fflush(stdout)
        }
    }

    print("观测 \(Int(seconds))s，仅在状态变化时输出…")
    Settings.startWatching()
    monitor.start()
    gpu.start()
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    monitor.stop()
    gpu.stop()
}

// MARK: - 诊断模式：从 AppKit 内部确认状态项到底落在哪个屏幕

func runDiagnose() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.button?.title = "● " + L("直连")

    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
        print("statusItem.isVisible = \(item.isVisible)")
        if let window = item.button?.window {
            print("window.isVisible     = \(window.isVisible)")
            print("window.frame         = \(window.frame)")
            print("window.screen        = \(window.screen?.localizedName ?? "nil")")
            let occlusion = window.occlusionState
            print("window.occlusion     = \(occlusion.contains(.visible) ? "visible" : "被遮挡/不可见")")
        } else {
            print("button.window        = nil（状态项窗口未创建）")
        }
        print("--- 当前所有屏幕 ---")
        for screen in NSScreen.screens {
            print("\(screen.localizedName): frame=\(screen.frame) visibleFrame=\(screen.visibleFrame)")
        }
        exit(0)
    }
    app.run()
}

/// 时序采样：判断状态项是一开始就被放到屏外，还是先出现在屏内、随后被移走。
func runTrace() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.button?.title = "● " + L("直连")

    let samples: [Double] = [0.05, 0.3, 1.0, 2.0, 4.0, 7.0]
    for (index, delay) in samples.enumerated() {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            let window = item.button?.window
            let frame = window.map { "\($0.frame)" } ?? "nil"
            let screen = window?.screen?.localizedName ?? "nil"
            let occlusion = (window?.occlusionState.contains(.visible) ?? false) ? "visible" : "hidden"
            print(String(format: "t=%.2fs  frame=%@  screen=%@  occl=%@", delay, frame, screen, occlusion))
            fflush(stdout)
            if index == samples.count - 1 { exit(0) }
        }
    }
    app.run()
}
