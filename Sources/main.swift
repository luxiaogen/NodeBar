import Cocoa
import SwiftUI
import UserNotifications

// 纯示例渲染无需读取或迁移真实主机。
if !CommandLine.arguments.contains("--title-preview") { Settings.load() }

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

/// 把偏好窗口的各页离屏渲染成 PNG（无屏幕录制权限时检查布局用）。
func runPreferencesPreview() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let controller = PreferencesWindowController.shared
    guard let window = controller.window else { return }
    window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
    let tabs: [(PreferencesTab, String)] = [(.machines, "machines"), (.link, "link"), (.notify, "notify"), (.paths, "paths")]
    for (tab, name) in tabs {
        PreferencesView.requestedTab = tab
        window.contentViewController = NSHostingController(rootView: PreferencesView(model: PreferencesModel()))
        window.setContentSize(NSSize(width: 640, height: 520))
        window.orderFront(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
        view.cacheDisplay(in: view.bounds, to: rep)
        let path = "/tmp/nodebar-prefs-\(name).png"
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        print("偏好窗口预览 -> \(path)")
    }
}

if CommandLine.arguments.contains("--prefs-preview") {
    runPreferencesPreview()
    exit(0)
}

if CommandLine.arguments.contains("--config") {
    runSaveRoundTrip()
    runConfigTest()
    exit(0)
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

if CommandLine.arguments.contains("--selftest") {
    runSelfTest()
    exit(0)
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

if CommandLine.arguments.contains("--gpu") {
    runGPUTest()
    exit(0)
}

// MARK: - 状态栏标题预览（把真实渲染结果画成图片，供无法截图时检查视觉效果）

func runTitlePreview() {
    _ = NSApplication.shared

    func host(_ label: String, _ load: GPULoad, _ util: Double?) -> GPUHostStatus {
        var status = GPUHostStatus(host: GPUHost(label: label, ssh: label, busy: nil, idle: nil))
        status.load = load
        if let util {
            let total: Double = label == "A" ? 32607 : 24564
            status.cards = [GPUCard(index: 0, name: "GPU", util: util,
                                    memUsed: load == .running ? 7168 : 1024, memTotal: total)]
        }
        switch load {
        case .offline: status.detail = "SSH 不可达"
        case .failed: status.detail = "nvidia-smi 未返回可用数据"
        default: break
        }
        return status
    }
    func snapshot(_ state: LinkState) -> Snapshot {
        var value = Snapshot()
        value.state = state
        value.peerLabel = "A"
        return value
    }

    let rows: [(title: String, snapshot: Snapshot, gpu: [GPUHostStatus], compact: Bool)] = [
        ("直连 · 一台在跑", snapshot(.direct(endpoint: "192.0.2.1:41641", ms: 12)),
         [host("A", .running, 99), host("B", .idle, 4)], true),
        ("待机 · 两台空闲", snapshot(.idle),
         [host("A", .idle, 0), host("B", .idle, 2)], true),
        ("中转 · 一台离线", snapshot(.relay(region: "hkg", ms: 48)),
         [host("A", .offline, nil), host("B", .running, 42)], true),
        ("探测中 · 待定 / 异常", snapshot(.probing),
         [host("A", .unknown, 21), host("B", .failed, nil)], true),
        ("完整模式（关掉紧凑）", snapshot(.direct(endpoint: "192.0.2.1:41641", ms: 12)),
         [host("A", .running, 99), host("B", .idle, 4)], false),
        ("圆环=显存", snapshot(.direct(endpoint: "192.0.2.1:41641", ms: 12)),
         [host("A", .running, 99), host("B", .idle, 4)], true),
    ]

    // 用与状态栏完全相同的组装函数，预览才有意义。
    let titles = rows.map {
        AppDelegate.makeTitle(snapshot: $0.snapshot, gpu: $0.gpu, iconOnly: false,
                              compact: $0.compact, showLatency: true, showGPU: true,
                              metric: $0.title == "圆环=显存" ? .memory : .utilization)
    }
    for (index, row) in rows.enumerated() {
        let width = titles[index].size().width
        print(String(format: "  %-22@ 标题宽 %.0fpt → 状态项约 %.0fpt",
                     row.title as NSString, width, width + 12))
    }

    let rowHeight: CGFloat = 26
    let canvasWidth: CGFloat = 300
    let scale: CGFloat = 2
    let canvasHeight = rowHeight * CGFloat(rows.count) * 2

    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(canvasWidth * scale),
        pixelsHigh: Int(canvasHeight * scale),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ) else {
        print("预览位图创建失败")
        return
    }
    rep.size = NSSize(width: canvasWidth, height: canvasHeight)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // 上排浅色外观、下排深色外观，确认配色在两种菜单栏下都成立。
    let blocks: [(NSAppearance?, NSColor)] = [
        (NSAppearance(named: .aqua), NSColor(white: 0.93, alpha: 1)),
        (NSAppearance(named: .darkAqua), NSColor(white: 0.16, alpha: 1)),
    ]

    for (blockIndex, block) in blocks.enumerated() {
        block.0?.performAsCurrentDrawingAppearance {
            for (index, _) in rows.enumerated() {
                let slot = blockIndex * rows.count + index
                let y = canvasHeight - CGFloat(slot + 1) * rowHeight
                block.1.setFill()
                NSRect(x: 0, y: y, width: canvasWidth, height: rowHeight).fill()
                titles[index].draw(at: NSPoint(x: 8, y: y + 6))
            }
        }
    }

    NSGraphicsContext.restoreGraphicsState()

    let path = "/tmp/nodebar-title-preview.png"
    guard let png = rep.representation(using: .png, properties: [:]) else {
        print("PNG 编码失败")
        return
    }
    try? png.write(to: URL(fileURLWithPath: path))
    print("预览已写入 \(path)")

    // 菜单行预览：确认状态色只落在行首圆点上、正文对比度足够。
    let menuItems = [
        host("A", .running, 98),
        host("B", .idle, 3),
        host("B", .offline, nil),
        host("B", .failed, nil),
    ].map { AppDelegate.gpuMenuItem(for: $0).attributedTitle ?? NSAttributedString(string: "") }

    let menuRowHeight: CGFloat = 24
    let menuWidth: CGFloat = 300
    let menuHeight = menuRowHeight * CGFloat(menuItems.count) * 2

    if let menuRep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(menuWidth * 2), pixelsHigh: Int(menuHeight * 2),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ) {
        menuRep.size = NSSize(width: menuWidth, height: menuHeight)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: menuRep)

        let menuBlocks: [(NSAppearance?, NSColor)] = [
            (NSAppearance(named: .aqua), NSColor(white: 0.95, alpha: 1)),
            (NSAppearance(named: .darkAqua), NSColor(white: 0.20, alpha: 1)),
        ]
        for (blockIndex, block) in menuBlocks.enumerated() {
            block.0?.performAsCurrentDrawingAppearance {
                for (index, title) in menuItems.enumerated() {
                    let slot = blockIndex * menuItems.count + index
                    let y = menuHeight - CGFloat(slot + 1) * menuRowHeight
                    block.1.setFill()
                    NSRect(x: 0, y: y, width: menuWidth, height: menuRowHeight).fill()
                    title.draw(at: NSPoint(x: 20, y: y + 6))
                }
            }
        }
        NSGraphicsContext.restoreGraphicsState()

        if let menuPNG = menuRep.representation(using: .png, properties: [:]) {
            let menuPath = "/tmp/nodebar-menu-preview.png"
            try? menuPNG.write(to: URL(fileURLWithPath: menuPath))
            print("菜单行预览 -> \(menuPath)")
        }
    }
}

if CommandLine.arguments.contains("--title-preview") {
    runTitlePreview()
    exit(0)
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
        return "\(status.host.label)=\(peak)[\(status.load.label)]"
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

    let gpu = GPUWatcher()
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

if CommandLine.arguments.contains("--watch") {
    let index = CommandLine.arguments.firstIndex(of: "--watch")!
    let seconds = CommandLine.arguments.count > index + 1
        ? (TimeInterval(CommandLine.arguments[index + 1]) ?? 20)
        : 20
    runWatch(seconds: seconds)
    exit(0)
}

// MARK: - 诊断模式：从 AppKit 内部确认状态项到底落在哪个屏幕

func runDiagnose() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    item.button?.title = "● 直连"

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
    item.button?.title = "● 直连"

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

if CommandLine.arguments.contains("--trace") {
    runTrace()
}

if CommandLine.arguments.contains("--diag") {
    runDiagnose()
}

/// 菜单事件时间线：子菜单何时展开 / 收起、期间来了哪些更新。
/// 读取：`defaults read com.luxiaogen.nodebar menuTrace`（只保留最近 80 条）。
enum MenuTrace {
    private static var lines: [String] = []
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    static func log(_ event: String) {
        lines.append("\(formatter.string(from: Date())) \(event)")
        if lines.count > 80 { lines.removeFirst(lines.count - 80) }
        UserDefaults.standard.set(lines.joined(separator: "\n"), forKey: "menuTrace")
    }
}

// MARK: - 应用

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private let monitor = LinkMonitor()
    private let gpuWatcher = GPUWatcher()
    private var snapshot = Snapshot()
    private var gpuStatuses: [GPUHostStatus] = []
    private var gpuUpdatedAt: Date?
    /// 菜单是否正打开。关着时不重建菜单，只更新状态栏标题——每 2 秒重建一次菜单纯属浪费。
    private var menuIsOpen = false
    /// 上次渲染标题的输入摘要；没变化就不重新生成圆环图片。
    private var lastTitleKey = ""
    private var settingsObserver: NSObjectProtocol?

    private let defaults = UserDefaults.standard
    private let launchAgentLabel = "com.luxiaogen.nodebar"

    private func bool(_ key: String, default value: Bool) -> Bool {
        defaults.object(forKey: key) == nil ? value : defaults.bool(forKey: key)
    }

    private var iconOnly: Bool {
        get { defaults.bool(forKey: "iconOnly") }
        set { defaults.set(newValue, forKey: "iconOnly"); renderStatusItem() }
    }
    private var showLatency: Bool {
        get { bool("showLatency", default: true) }
        set { defaults.set(newValue, forKey: "showLatency"); renderStatusItem() }
    }
    private var showGPU: Bool {
        get { bool("showGPU", default: true) }
        set { defaults.set(newValue, forKey: "showGPU"); renderStatusItem() }
    }
    /// 紧凑显示：菜单栏只留圆点与占用率，机器名与状态词收进菜单。
    private var compact: Bool {
        get { bool("compact", default: true) }
        set { defaults.set(newValue, forKey: "compact"); renderStatusItem() }
    }
    /// 圆环代表利用率还是显存。
    private var ringMetric: RingMetric {
        get { RingMetric(rawValue: defaults.string(forKey: "ringMetric") ?? "") ?? .utilization }
        set { defaults.set(newValue.rawValue, forKey: "ringMetric"); renderStatusItem() }
    }
    private var autoProbeEnabled: Bool {
        get { bool("autoProbe", default: true) }
        set { defaults.set(newValue, forKey: "autoProbe"); monitor.autoProbe = newValue; renderStatusItem() }
    }
    private var pinnedPeerIP: String {
        get { defaults.string(forKey: "pinnedPeer") ?? "" }
        set { defaults.set(newValue, forKey: "pinnedPeer"); monitor.pinnedPeerIP = newValue; monitor.probeNow() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.imagePosition = .noImage
        statusItem.menu = menu
        menu.delegate = self

        if Notifier.available {
            UNUserNotificationCenter.current().delegate = self
            Notifier.requestAuthorization()
        }

        Settings.startWatching()
        settingsObserver = NotificationCenter.default.addObserver(
            forName: Settings.didChange, object: nil, queue: .main
        ) { [weak self] _ in self?.refreshUI() }

        monitor.pinnedPeerIP = pinnedPeerIP
        monitor.autoProbe = autoProbeEnabled
        monitor.onUpdate = { [weak self] snapshot in
            self?.snapshot = snapshot
            self?.refreshUI()
        }
        monitor.onRelayFallback = { name, region in
            guard Settings.current.notifyRelay else { return }
            Notifier.post(title: "链路掉到中转", body: "\(name) 的连接已从直连变为中转（\(region)），远程可能变卡。")
        }
        monitor.start()

        gpuWatcher.onUpdate = { [weak self] statuses in
            self?.gpuStatuses = statuses
            self?.gpuUpdatedAt = statuses.isEmpty ? nil : Date()
            self?.refreshUI()
        }
        gpuWatcher.onEvent = { event in
            let settings = Settings.current
            guard settings.gpuMonitoring else { return }
            switch event {
            case .experimentFinished(let label, let duration):
                guard settings.notifyExperimentDone else { return }
                let ran = duration.map { "，共运行约 \(Format.duration($0))" } ?? ""
                Notifier.post(title: "\(label) 实验结束", body: "GPU 利用率和显存都已回落到空闲水平\(ran)。")
            case .hostOffline(let label, let reason):
                guard settings.notifyHostOffline else { return }
                Notifier.post(title: "\(label) 连不上了", body: reason)
            case .hostBackOnline(let label):
                guard settings.notifyHostOffline else { return }
                Notifier.post(title: "\(label) 已恢复连接", body: "GPU 监控已恢复。")
            }
        }
        gpuWatcher.start()
        // 睡眠后常驻 ssh 连接多半已失效，唤醒时立刻重建，而不是等保活超时。
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.gpuWatcher.probeNow()
            self?.monitor.probeNow()
        }
        renderStatusItem()
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor.stop()
        gpuWatcher.stop()
    }

    /// 应用处于前台时也显示横幅（菜单打开时本应用算前台）。
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    /// 当前展开着的二级菜单。非空时冻结一切界面更新（见 refreshUI）。
    private var openSubmenus = Set<ObjectIdentifier>()
    /// 冻结期间来过更新，解冻时补一次。
    private var pendingRefresh = false

    private func refreshUI() {
        // 二级菜单展开时什么都不动：顶层行的文字（「已跑 3分12秒」「更新于 5秒前」）一变，
        // 菜单宽度就跟着变，AppKit 重新布局时会把展开的子菜单收起；状态栏标题变宽同理。
        // 只复用菜单项对象不够——实测仍会收起。等子菜单关掉再补上这次更新。
        if menuIsOpen && !openSubmenus.isEmpty {
            pendingRefresh = true
            MenuTrace.log("更新推迟（子菜单展开中）")
            return
        }
        pendingRefresh = false
        renderStatusItem()
        if menuIsOpen {
            MenuTrace.log("菜单打开中，同步内容")
            rebuildMenu()
        }
    }

    // MARK: - 菜单栏渲染

    private static func badge(for state: LinkState) -> (color: NSColor, text: String) {
        switch state {
        case .direct: return (NSColor.systemGreen, "直连")
        case .relay: return (NSColor.systemOrange, "中转")
        case .probing: return (NSColor.systemBlue, "探测中")
        case .idle: return (NSColor.tertiaryLabelColor, "待机")
        case .notInstalled: return (NSColor.tertiaryLabelColor, "未安装")
        case .noPeers: return (NSColor.tertiaryLabelColor, "暂无节点")
        case .unavailable: return (NSColor.systemRed, "未知")
        }
    }

    private static func latency(of state: LinkState) -> Int? {
        switch state {
        case .direct(_, let ms): return ms
        case .relay(_, let ms): return ms
        default: return nil
        }
    }

    // MARK: 状态栏视觉规范
    //
    // 原则（与菜单行一致）：**颜色只落在图形上，文字一律用系统标签色**。
    // 彩色数字在浅色菜单栏上对比度不足（绿字尤甚），而颜色本就由圆环/圆点表达，
    // 数字只需要清楚。单位只缩小、不减淡（菜单栏半透明，灰字会融进背景）。

    /// 环形进度图标的直径（pt）。菜单栏高度仅 22pt，再大就压不住了。
    static let ringDiameter: CGFloat = 14
    /// 环与数字之间的间距（pt）。
    static let ringGap: CGFloat = 2.5
    /// 链路圆点直径（pt）。
    static let dotDiameter: CGFloat = 8
    /// 数字视觉中心相对基线的抬升量（pt）：11pt 数字大写高度的一半。
    private static let baselineLift: CGFloat = 3.9

    enum RingStyle {
        /// 正常：底环 + 进度弧。
        case solid
        /// 虚线空环：连不上（离线），与「0%」的实线空环一眼可分。
        case dashed
        /// 红环内嵌「!」：能连上但取不到数据。
        case alert
    }

    private static let numberFont = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
    private static let unitFont = NSFont.systemFont(ofSize: 9, weight: .bold)
    private static let wordFont = NSFont.systemFont(ofSize: 11, weight: .medium)
    private static let labelFont = NSFont.systemFont(ofSize: 10, weight: .semibold)

    /// 数字 + 小号单位，例如 `99` `%`、`12` `ms`。
    private static func valueText(_ number: String, unit: String) -> NSAttributedString {
        let text = NSMutableAttributedString(string: number, attributes: [
            .font: numberFont, .foregroundColor: NSColor.labelColor,
        ])
        if !unit.isEmpty {
            // 单位与数字同色：菜单栏是半透明材质，次级灰色会直接融进背景。只靠字号区分主次。
            text.append(NSAttributedString(string: unit, attributes: [
                .font: unitFont, .foregroundColor: NSColor.labelColor,
            ]))
        }
        return text
    }

    private static func word(_ text: String, color: NSColor = .labelColor, font: NSFont = wordFont) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
    }

    /// 以图片附件插入，并把图形中心对齐到数字的视觉中线。
    private static func attachment(_ image: NSImage) -> NSAttributedString {
        let attachment = NSTextAttachment()
        attachment.image = image
        attachment.bounds = NSRect(x: 0, y: baselineLift - image.size.height / 2,
                                   width: image.size.width, height: image.size.height)
        return NSAttributedString(attachment: attachment)
    }

    /// 精确宽度的空白（空格宽度随字体变化，排版不稳定）。
    private static func spacer(_ width: CGFloat) -> NSAttributedString {
        attachment(NSImage(size: NSSize(width: width, height: 1), flipped: false) { _ in true })
    }

    /// 链路与 GPU 之间的细分隔线。
    private static func divider() -> NSAttributedString {
        attachment(NSImage(size: NSSize(width: 1, height: 12), flipped: false) { rect in
            NSColor.tertiaryLabelColor.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 0.5, yRadius: 0.5).fill()
            return true
        })
    }

    /// 链路圆点：有结论时实心；待机 / 探测中为空心（表示「此刻没有在用 / 尚无结论」）。
    static func linkDot(for state: LinkState) -> NSImage {
        let (color, _) = badge(for: state)
        let hollow: Bool
        switch state {
        case .idle, .probing, .notInstalled, .noPeers: hollow = true
        default: hollow = false
        }
        let d = dotDiameter
        return NSImage(size: NSSize(width: d, height: d), flipped: false) { _ in
            if hollow {
                let path = NSBezierPath(ovalIn: NSRect(x: 0.8, y: 0.8, width: d - 1.6, height: d - 1.6))
                path.lineWidth = 1.6
                color.setStroke()
                path.stroke()
            } else {
                color.setFill()
                NSBezierPath(ovalIn: NSRect(x: 0, y: 0, width: d, height: d)).fill()
            }
            return true
        }
    }

    /// 画一个环形进度：同色低透明底环 + 从正上方顺时针填充的圆弧。
    ///
    /// 用 `NSImage(size:flipped:drawingHandler:)` 而非 `lockFocus` —— 绘制块在每次绘制时
    /// 重新执行，Retina 下保持锐利，动态颜色也会随菜单栏深浅自动解析。
    static func ringImage(
        progress: Double,
        color: NSColor,
        diameter: CGFloat,
        canvasWidth: CGFloat? = nil,
        style: RingStyle = .solid
    ) -> NSImage {
        let width = canvasWidth ?? diameter
        let filled = max(0, min(1, progress))
        let lineWidth: CGFloat = 2.4
        return NSImage(size: NSSize(width: width, height: diameter), flipped: false) { _ in
            let center = NSPoint(x: diameter / 2, y: diameter / 2)
            let radius = (diameter - lineWidth) / 2

            let track = NSBezierPath()
            track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
            track.lineWidth = lineWidth

            switch style {
            case .dashed:
                track.lineWidth = 1.6
                // 周长约 35pt，切成 8 段，刚好首尾衔接。
                let segment = (2 * .pi * radius) / 8
                track.setLineDash([segment * 0.55, segment * 0.45], count: 2, phase: 0)
                color.setStroke()
                track.stroke()
            case .alert:
                color.withAlphaComponent(0.35).setStroke()
                track.stroke()
                let mark = NSAttributedString(string: "!", attributes: [
                    .font: NSFont.systemFont(ofSize: 9, weight: .heavy),
                    .foregroundColor: color,
                ])
                let size = mark.size()
                mark.draw(at: NSPoint(x: center.x - size.width / 2, y: center.y - size.height / 2 + 0.3))
            case .solid:
                // 底环也用状态色：低占用时弧很短，中性灰底环会让整枚图标看起来是灰的。
                // 深色菜单栏上 30% 的底环几乎看不见，适当加深。
                let dark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                color.withAlphaComponent(dark ? 0.45 : 0.3).setStroke()
                track.stroke()
                if filled > 0.001 {
                    let arc = NSBezierPath()
                    arc.appendArc(withCenter: center, radius: radius,
                                  startAngle: 90, endAngle: 90 - 360 * filled, clockwise: true)
                    arc.lineWidth = lineWidth
                    arc.lineCapStyle = .round
                    color.setStroke()
                    arc.stroke()
                }
            }
            return true
        }
    }

    private static func gpuColor(_ load: GPULoad) -> NSColor {
        switch load {
        case .running: return .systemOrange
        case .idle: return .systemGreen
        case .failed: return .systemRed
        case .unknown, .offline: return .secondaryLabelColor
        }
    }

    /// 数值拆成「数字 + 单位」。无数据返回 nil。
    private static func valueParts(_ status: GPUHostStatus, metric: RingMetric) -> (number: String, unit: String)? {
        switch metric {
        case .utilization:
            guard let peak = status.peakUtil else { return nil }
            return ("\(Int(peak.rounded()))", "%")
        case .memory:
            guard let used = status.memUsed else { return nil }
            let gb = used / 1024
            return (gb < 10 ? String(format: "%.1f", gb) : "\(Int(gb.rounded()))", "G")
        }
    }

    /// 文本摘要，用于判断标题是否需要重绘。
    private static func valueText(_ status: GPUHostStatus, compact: Bool, metric: RingMetric) -> String {
        valueParts(status, metric: metric).map { $0.number + $0.unit } ?? "-"
    }

    /// 单台机器：[机器名] 圆环 数值。
    private static func gpuPiece(_ status: GPUHostStatus, compact: Bool, metric: RingMetric) -> NSAttributedString {
        let piece = NSMutableAttributedString()
        if !compact {
            piece.append(word(status.host.label, font: labelFont))
            piece.append(spacer(3))
        }
        let color = gpuColor(status.load)
        let canvas = ringDiameter + ringGap
        switch status.load {
        case .offline:
            piece.append(attachment(ringImage(progress: 0, color: .tertiaryLabelColor, diameter: ringDiameter,
                                              canvasWidth: compact ? ringDiameter : canvas, style: .dashed)))
            if !compact { piece.append(word("离线")) }
        case .failed:
            piece.append(attachment(ringImage(progress: 0, color: color, diameter: ringDiameter,
                                              canvasWidth: compact ? ringDiameter : canvas, style: .alert)))
            if !compact { piece.append(word("异常", color: .systemRed)) }
        case .unknown, .running, .idle:
            let progress = status.ringProgress(metric) ?? 0
            piece.append(attachment(ringImage(progress: progress, color: color, diameter: ringDiameter,
                                              canvasWidth: canvas)))
            if let parts = valueParts(status, metric: metric) {
                piece.append(valueText(parts.number, unit: parts.unit))
            } else {
                piece.append(word("…"))
            }
        }
        return piece
    }

    /// 组装状态栏标题。独立成静态方法，让 `--title-preview` 能用同一套代码渲染预览图。
    ///
    /// 布局：`● 12ms │ ◔99%  ◔4%`
    static func makeTitle(
        snapshot: Snapshot,
        gpu: [GPUHostStatus],
        iconOnly: Bool,
        compact: Bool,
        showLatency: Bool,
        showGPU: Bool,
        metric: RingMetric = .utilization,
        monitoring: Bool = true
    ) -> NSAttributedString {
        let title = NSMutableAttributedString()
        title.append(attachment(linkDot(for: snapshot.state)))
        guard !iconOnly else { return title }

        // 紧凑模式省掉链路状态文字——圆点颜色已经表达了它。
        if !compact {
            title.append(spacer(4))
            title.append(word(badge(for: snapshot.state).text))
        }
        if showLatency, let ms = latency(of: snapshot.state), ms > 0 {
            title.append(spacer(4))
            title.append(valueText("\(ms)", unit: "ms"))
        }

        guard showGPU, !gpu.isEmpty || !monitoring else { return title }
        title.append(spacer(5))
        title.append(divider())
        title.append(spacer(5))
        if !monitoring {
            title.append(word("GPU 已暂停", color: .secondaryLabelColor))
            return title
        }
        for (index, status) in gpu.enumerated() {
            if index > 0 { title.append(spacer(compact ? 7 : 8)) }
            title.append(gpuPiece(status, compact: compact, metric: metric))
        }
        return title
    }

    private func renderStatusItem() {
        guard let button = statusItem?.button else { return }
        let metric = ringMetric
        // 摘要只取影响画面的输入；圆环比例取到 1%，更细的变化肉眼看不出。
        let gpuKey = gpuStatuses.map { status in
            "\(status.host.label):\(status.load.label):\(Int(((status.ringProgress(metric) ?? -1) * 100).rounded())):\(valueKey(status, metric))"
        }.joined(separator: ",")
        let key = [
            snapshot.state.kind, String(Settings.current.gpuMonitoring),
            "\(AppDelegate.latency(of: snapshot.state) ?? -1)",
            "\(iconOnly)\(compact)\(showLatency)\(showGPU)\(metric.rawValue)",
            gpuKey,
        ].joined(separator: "|")

        if key != lastTitleKey {
            lastTitleKey = key
            button.attributedTitle = AppDelegate.makeTitle(
                snapshot: snapshot,
                gpu: gpuStatuses,
                iconOnly: iconOnly,
                compact: compact,
                showLatency: showLatency,
                showGPU: showGPU,
                metric: metric,
                monitoring: Settings.current.gpuMonitoring
            )
        }
        let tip = tooltip()
        if button.toolTip != tip { button.toolTip = tip }
        button.appearsDisabled = false
    }

    private func valueKey(_ status: GPUHostStatus, _ metric: RingMetric) -> String {
        AppDelegate.valueText(status, compact: compact, metric: metric)
    }

    private func tooltip() -> String {
        var lines = ["NodeBar"]
        if !snapshot.peerIP.isEmpty { lines.append("节点：\(snapshot.peerLabel) \(snapshot.peerIP)") }
        lines.append(linkSummary())
        if !Settings.current.gpuMonitoring { lines.append("GPU 已暂停"); return lines.joined(separator: "\n") }
        for status in gpuStatuses {
            lines.append(AppDelegate.gpuMenuLine(status))
        }
        return lines.joined(separator: "\n")
    }

    private func linkSummary() -> String {
        let since = snapshot.stateSince.map { " · 已持续 \(Format.duration(Date().timeIntervalSince($0)))" } ?? ""
        switch snapshot.state {
        case .direct(_, let ms):
            return "直连（打洞成功）\(ms.map { " · \($0)ms" } ?? "")\(since)"
        case .relay(let region, let ms):
            let cause = snapshot.rdRelay == nil ? "DERP(\(region))" : region
            return "中转 \(cause)\(ms.map { " · \($0)ms" } ?? "")\(since)"
        case .probing:
            return "探测中…"
        case .idle:
            return "待机（无活动连接，不发探测包）"
        case .unavailable(let reason):
            return reason
        case .notInstalled:
            return "未找到 Tailscale，可在偏好设置中指定命令路径"
        case .noPeers:
            return "Tailscale 暂无节点"
        }
    }

    // MARK: - 菜单构造工具

    private static func symbol(_ name: String) -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        image?.isTemplate = true
        return image
    }

    private static func sectionHeader(_ title: String) -> NSMenuItem {
        if #available(macOS 14.0, *) { return NSMenuItem.sectionHeader(title: title) }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        item.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
        return item
    }

    /// 次要信息行：缩进、灰色、略小，不可点。
    private static func detailItem(_ text: String, symbol name: String? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        item.isEnabled = false
        item.indentationLevel = 1
        item.attributedTitle = NSAttributedString(string: text, attributes: [
            .font: NSFont.menuFont(ofSize: 12),
            .foregroundColor: NSColor.secondaryLabelColor,
        ])
        if let name { item.image = symbol(name) }
        return item
    }

    private func actionItem(_ title: String, _ action: Selector, symbol name: String? = nil,
                            key: String = "", object: Any? = nil, on: Bool? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.representedObject = object
        if let name { item.image = AppDelegate.symbol(name) }
        if let on { item.state = on ? .on : .off }
        return item
    }

    private static func appIcon(_ path: String) -> NSImage? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: path)
        icon.size = NSSize(width: 16, height: 16)
        return icon
    }

    // MARK: - 菜单

    func menuWillOpen(_ menu: NSMenu) {
        if menu === self.menu {
            menuIsOpen = true
            MenuTrace.log("主菜单打开")
        } else {
            openSubmenus.insert(ObjectIdentifier(menu))
            MenuTrace.log("子菜单打开")
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        if menu === self.menu {
            menuIsOpen = false
            openSubmenus.removeAll()
            MenuTrace.log("主菜单关闭")
        } else {
            openSubmenus.remove(ObjectIdentifier(menu))
            MenuTrace.log("子菜单关闭")
        }
        if pendingRefresh && openSubmenus.isEmpty {
            // 不在关闭回调里同步改菜单，留到下一轮 runloop。
            DispatchQueue.main.async { [weak self] in
                guard let self, self.pendingRefresh, self.openSubmenus.isEmpty else { return }
                self.refreshUI()
            }
        }
    }

    /// AppKit 在菜单即将打开时调用。
    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        rebuildMenu()
    }

    /// 正在构造的新菜单；构造完再同步到 `menu` 上。
    private var building = NSMenu()

    /// 重建菜单内容。
    ///
    /// 不能直接 `removeAllItems()` 再重新添加：菜单打开时每次数据更新（链路约 2 秒一次、
    /// GPU 每次采样）都会走到这里，删掉父菜单项会让正展开的子菜单当场收起——
    /// 鼠标还没移过去二级菜单就消失了。所以先构造到一份新菜单里，再按「身份」
    /// 把内容同步到现有菜单：身份相同的项原地改标题/状态，对象不变，子菜单保持展开。
    private func rebuildMenu() {
        building = NSMenu()
        building.autoenablesItems = false
        populateMenu()
        menu.autoenablesItems = false
        AppDelegate.syncMenu(menu, from: building)
        building = NSMenu()
        // 子菜单也要回调到这里，才知道它们何时展开 / 收起。
        for item in menu.items { item.submenu?.delegate = self }
    }

    /// 菜单项的身份：显式 identifier 优先，其次「动作 + 参数」，再次「带子菜单的标题」。
    /// 返回 nil 的项（说明行、分隔线）每次直接替换——它们不可点，替换无副作用。
    private static func menuKey(_ item: NSMenuItem) -> String? {
        if let id = item.identifier?.rawValue { return "id|\(id)" }
        if let action = item.action {
            return "act|\(NSStringFromSelector(action))|\(item.representedObject.map { "\($0)" } ?? "")"
        }
        if item.hasSubmenu { return "sub|\(item.title)" }
        return nil
    }

    /// 把 `source` 的内容同步到 `target`，尽量复用 `target` 里身份相同的项（递归处理子菜单）。
    static func syncMenu(_ target: NSMenu, from source: NSMenu) {
        let fresh = source.items
        source.removeAllItems()   // 新项要能挂到 target 上，必须先脱离 source

        var reusable: [String: NSMenuItem] = [:]
        for old in target.items {
            if let key = menuKey(old), reusable[key] == nil { reusable[key] = old }
        }

        var final: [NSMenuItem] = []
        for new in fresh {
            if let key = menuKey(new), let old = reusable.removeValue(forKey: key),
               old.hasSubmenu == new.hasSubmenu {
                copyAppearance(from: new, to: old)
                if let oldSub = old.submenu, let newSub = new.submenu {
                    oldSub.autoenablesItems = newSub.autoenablesItems
                    syncMenu(oldSub, from: newSub)
                }
                final.append(old)
            } else {
                final.append(new)
            }
        }

        // 先删掉不再需要的旧项，剩下的复用项相对顺序与 final 一致，再按位插入新项。
        let keep = Set(final.map(ObjectIdentifier.init))
        for old in target.items.reversed() where !keep.contains(ObjectIdentifier(old)) {
            target.removeItem(old)
        }
        for (index, item) in final.enumerated() {
            if index < target.numberOfItems, target.item(at: index) === item { continue }
            if item.menu === target { target.removeItem(item) }
            target.insertItem(item, at: index)
        }
    }

    private static func copyAppearance(from new: NSMenuItem, to old: NSMenuItem) {
        if old.title != new.title { old.title = new.title }
        if old.attributedTitle != new.attributedTitle { old.attributedTitle = new.attributedTitle }
        old.image = new.image
        if old.state != new.state { old.state = new.state }
        if old.isEnabled != new.isEnabled { old.isEnabled = new.isEnabled }
        old.indentationLevel = new.indentationLevel
        old.toolTip = new.toolTip
        old.target = new.target
        old.action = new.action
        old.representedObject = new.representedObject
        old.keyEquivalent = new.keyEquivalent
        old.keyEquivalentModifierMask = new.keyEquivalentModifierMask
    }

    private func populateMenu() {

        appendIssuesSection()
        appendLinkSection()
        appendGPUSection()

        building.addItem(.separator())
        building.addItem(actionItem("立即检测", #selector(refreshNow), symbol: "arrow.clockwise", key: "r"))
        building.addItem(peerPickerItem())
        building.addItem(displayOptionsItem())
        building.addItem(notificationOptionsItem())

        building.addItem(.separator())
        let settings = Settings.current
        let rustDesk = actionItem("打开 RustDesk", #selector(openRustDesk))
        rustDesk.image = AppDelegate.appIcon(settings.resolvedRustDeskApp)
        building.addItem(rustDesk)
        let tailscale = actionItem("打开 Tailscale", #selector(openTailscale))
        tailscale.image = AppDelegate.appIcon(settings.resolvedTailscaleApp)
        building.addItem(tailscale)
        building.addItem(settingsItem())

        building.addItem(.separator())
        let quit = NSMenuItem(title: "退出 NodeBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.image = AppDelegate.symbol("power")
        building.addItem(quit)
    }

    /// 设置文件有问题时置顶提示，并能直接点开文件改。
    private func appendIssuesSection() {
        let issues = Settings.issues
        guard !issues.isEmpty else { return }
        let item = NSMenuItem(title: "设置文件有 \(issues.count) 处问题", action: nil, keyEquivalent: "")
        item.identifier = NSUserInterfaceItemIdentifier("issues")
        item.image = AppDelegate.symbol("exclamationmark.triangle.fill")
        item.image?.isTemplate = false
        let sub = NSMenu()
        sub.autoenablesItems = false
        for issue in issues.prefix(20) {
            let line = NSMenuItem(title: issue.text, action: nil, keyEquivalent: "")
            line.isEnabled = false
            sub.addItem(line)
        }
        sub.addItem(.separator())
        sub.addItem(actionItem("打开偏好设置…", #selector(openPreferences), symbol: "slider.horizontal.3"))
        item.submenu = sub
        building.addItem(item)
        building.addItem(.separator())
    }

    private func appendLinkSection() {
        building.addItem(AppDelegate.sectionHeader("远程链路"))

        let (color, _) = AppDelegate.badge(for: snapshot.state)
        let name = snapshot.peerIP.isEmpty ? "暂无目标节点" : "\(snapshot.peerLabel)  \(snapshot.peerIP)"
        let peerItem = NSMenuItem(title: name, action: nil, keyEquivalent: "")
        peerItem.identifier = NSUserInterfaceItemIdentifier("peer")   // 标题随状态变，身份不能跟着变
        peerItem.attributedTitle = AppDelegate.attributedMenuLine(name, color: color)
        if !snapshot.peerIP.isEmpty {
            let sub = NSMenu()
            sub.autoenablesItems = false
            sub.addItem(actionItem("用 RustDesk 连接", #selector(connectRustDesk(_:)),
                                   symbol: "display", object: snapshot.peerIP))
            sub.addItem(actionItem("复制 IP（\(snapshot.peerIP)）", #selector(copyText(_:)),
                                   symbol: "doc.on.doc", object: snapshot.peerIP))
            if let dns = snapshot.peer?.dnsName, !dns.isEmpty {
                let trimmed = dns.hasSuffix(".") ? String(dns.dropLast()) : dns
                sub.addItem(actionItem("复制域名（\(trimmed)）", #selector(copyText(_:)),
                                       symbol: "link", object: trimmed))
            }
            peerItem.submenu = sub
        } else {
            peerItem.isEnabled = false
        }
        building.addItem(peerItem)

        building.addItem(AppDelegate.detailItem(linkSummary()))
        if let history = snapshot.history {
            building.addItem(AppDelegate.detailItem("历史记录 · \(Format.ago(history.date))有 \(history.online) 个节点在线"))
        }
        if case .direct(let endpoint, _) = snapshot.state {
            building.addItem(AppDelegate.detailItem("路径 \(endpoint)"))
        }
        if case .relay = snapshot.state, snapshot.rdRelay == nil {
            building.addItem(AppDelegate.detailItem("NAT 打洞未成功，流量经 Tailscale 中继转发"))
        }
        if let session = snapshot.rdSession {
            building.addItem(AppDelegate.detailItem("RustDesk \(session.kind.label) → \(session.remoteHost):\(session.remotePort)"))
        } else {
            building.addItem(AppDelegate.detailItem("RustDesk 未连接"))
        }
        if let relay = snapshot.relayServer {
            building.addItem(AppDelegate.detailItem("服务器 \(relay)"))
        }
        if !autoProbeEnabled {
            building.addItem(AppDelegate.detailItem("自动探测已关闭（设置 ▸ 自动探测）"))
        }
    }

    // MARK: - GPU 菜单区

    private func appendGPUSection() {
        building.addItem(.separator())
        let enabled = Settings.current.gpuMonitoring
        let updated = (enabled ? gpuUpdatedAt : nil).map { " · 更新于 \(Format.ago($0))" } ?? ""
        building.addItem(AppDelegate.sectionHeader("GPU\(updated)"))

        building.addItem(actionItem("启用 GPU 后台监控", #selector(toggleMonitoring), on: enabled))
        if !enabled {
            building.addItem(AppDelegate.detailItem("已暂停，SSH 采样已停止"))
            building.addItem(actionItem("管理机器…", #selector(openPreferences), symbol: "gearshape"))
            return
        }
        if Settings.current.hosts.isEmpty {
            building.addItem(AppDelegate.detailItem("还没有要监控的机器"))
            building.addItem(actionItem("添加机器…", #selector(openPreferences), symbol: "plus"))
            return
        }
        if gpuStatuses.isEmpty {
            building.addItem(AppDelegate.detailItem("首次采样中…"))
            return
        }
        for status in gpuStatuses {
            building.addItem(gpuHostItem(status))
        }
    }

    /// 机器行：一行概览，子菜单里放逐卡明细与操作。
    private func gpuHostItem(_ status: GPUHostStatus) -> NSMenuItem {
        let item = AppDelegate.gpuMenuItem(for: status)
        item.identifier = NSUserInterfaceItemIdentifier("gpu|\(status.host.label)|\(status.host.ssh)")
        item.isEnabled = true
        let sub = NSMenu()
        sub.autoenablesItems = false

        if status.load == .offline || status.load == .failed {
            sub.addItem(AppDelegate.detailItem(status.detail))
            if let seen = status.updatedAt {
                sub.addItem(AppDelegate.detailItem("最后一次取到数据：\(Format.ago(seen))"))
            }
        } else {
            for card in status.cards {
                sub.addItem(AppDelegate.detailItem(String(
                    format: "卡%d  %@ · %.0f%% · %@/%@ GB",
                    card.index, card.name as NSString, card.util,
                    Format.gb(card.memUsed) as NSString, Format.gb(card.memTotal) as NSString
                )))
            }
            if let since = status.busySince {
                sub.addItem(AppDelegate.detailItem("本轮已运行 \(Format.duration(Date().timeIntervalSince(since)))"))
            }
            if !status.processes.isEmpty {
                sub.addItem(.separator())
                sub.addItem(AppDelegate.sectionHeader("计算进程 · 显存 · 已运行"))
                for process in status.processes.prefix(5) {
                    sub.addItem(AppDelegate.detailItem(process.menuLine))
                }
                if status.processes.count > 5 {
                    sub.addItem(AppDelegate.detailItem("另有 \(status.processes.count - 5) 个进程"))
                }
                sub.addItem(.separator())
            }
        }
        let host = status.host
        sub.addItem(AppDelegate.detailItem(
            "单卡阈值：利用率 ≥\(Int(host.busyThreshold))% 或显存 ≥\(Format.gb(host.vramBusyThreshold))GB 为运行中"
        ))
        sub.addItem(.separator())
        sub.addItem(actionItem("在\(Settings.current.sshTerminal.displayName)中 SSH 登录", #selector(sshLogin(_:)), symbol: "terminal", object: host.ssh))
        sub.addItem(actionItem("复制 ssh \(host.ssh)", #selector(copyText(_:)),
                               symbol: "doc.on.doc", object: "ssh \(host.ssh)"))
        sub.addItem(actionItem("立即刷新 GPU", #selector(refreshGPU), symbol: "arrow.clockwise"))
        item.submenu = sub
        return item
    }

    /// 菜单行的统一构造：状态色只落在行首圆点上，正文用系统标签色。
    ///
    /// 不给整行着色——整行着色在浅色菜单背景上对比度过低（实测浅橙几乎糊成一片），
    /// 而颜色在这里本是冗余信息（同一行已写明「运行中／空闲」），不该为它牺牲可读性。
    static func attributedMenuLine(_ text: String, color: NSColor) -> NSAttributedString {
        let line = NSMutableAttributedString(string: "●", attributes: [
            .foregroundColor: color,
            .font: NSFont.systemFont(ofSize: 9, weight: .bold),
        ])
        line.append(NSAttributedString(string: " " + text, attributes: [
            .foregroundColor: NSColor.labelColor,
            .font: NSFont.menuFont(ofSize: 0),
        ]))
        return line
    }

    static func gpuMenuItem(for status: GPUHostStatus) -> NSMenuItem {
        let item = NSMenuItem(title: gpuMenuLine(status), action: nil, keyEquivalent: "")
        item.isEnabled = false
        item.attributedTitle = attributedMenuLine(gpuMenuLine(status), color: gpuMenuColor(status))
        return item
    }

    static func gpuMenuLine(_ status: GPUHostStatus) -> String {
        guard status.load != .offline, status.load != .failed else {
            return "\(status.host.label)  \(status.load.label)（\(status.detail)）"
        }
        let peak = status.peakUtil.map { String(format: "%.0f%%", $0) } ?? "—"
        let cards = status.cards.count > 1 ? "（\(status.cards.count) 卡峰值）" : ""
        let memory = status.memUsed.map { used in
            status.memTotal.map { " · \(Format.gb(used))/\(Format.gb($0)) GB" } ?? ""
        } ?? ""
        let ran = (status.load == .running ? status.busySince : nil)
            .map { " · 已跑 \(Format.duration(Date().timeIntervalSince($0)))" } ?? ""
        return "\(status.host.label)  \(peak)\(cards) · \(status.load.label)\(memory)\(ran)"
    }

    private static func gpuMenuColor(_ status: GPUHostStatus) -> NSColor {
        switch status.load {
        case .running: return .systemOrange
        case .idle: return .systemGreen
        case .failed: return .systemRed
        case .offline, .unknown: return .secondaryLabelColor
        }
    }

    // MARK: - 子菜单

    private func peerPickerItem() -> NSMenuItem {
        let item = NSMenuItem(title: "监控节点", action: nil, keyEquivalent: "")
        item.image = AppDelegate.symbol("scope")
        let sub = NSMenu()
        sub.autoenablesItems = false
        sub.addItem(actionItem("自动（跟随活动连接）", #selector(pinAuto), on: pinnedPeerIP.isEmpty))
        sub.addItem(.separator())
        if snapshot.peers.isEmpty {
            let text: String
            switch snapshot.state {
            case .unavailable, .notInstalled, .noPeers: text = linkSummary()
            default: text = "没有在线的 Tailscale 节点"
            }
            sub.addItem(AppDelegate.detailItem(text))
        }
        for peer in snapshot.peers {
            let alias = RustDesk.peerInfo(for: peer.ip4).alias
            sub.addItem(actionItem("\(alias ?? peer.shortName)  (\(peer.ip4))", #selector(pinPeer(_:)),
                                   object: peer.ip4, on: pinnedPeerIP == peer.ip4))
        }
        item.submenu = sub
        return item
    }

    private func displayOptionsItem() -> NSMenuItem {
        let item = NSMenuItem(title: "菜单栏显示", action: nil, keyEquivalent: "")
        item.image = AppDelegate.symbol("menubar.rectangle")
        let sub = NSMenu()
        sub.autoenablesItems = false
        sub.addItem(actionItem("紧凑显示", #selector(toggleCompact), on: compact))
        sub.addItem(actionItem("显示延迟", #selector(toggleLatency), on: showLatency))
        sub.addItem(actionItem("显示 GPU", #selector(toggleShowGPU), on: showGPU))
        sub.addItem(actionItem("仅显示圆点", #selector(toggleIconOnly), on: iconOnly))
        sub.addItem(.separator())
        sub.addItem(AppDelegate.sectionHeader("圆环表示"))
        sub.addItem(actionItem("GPU 利用率（此刻在不在算）", #selector(setRingMetric(_:)),
                               object: RingMetric.utilization.rawValue, on: ringMetric == .utilization))
        sub.addItem(actionItem("显存占用（实验还在不在）", #selector(setRingMetric(_:)),
                               object: RingMetric.memory.rawValue, on: ringMetric == .memory))
        item.submenu = sub
        return item
    }

    private func notificationOptionsItem() -> NSMenuItem {
        let settings = Settings.current
        let item = NSMenuItem(title: "通知", action: nil, keyEquivalent: "")
        item.image = AppDelegate.symbol("bell")
        let sub = NSMenu()
        sub.autoenablesItems = false
        sub.addItem(actionItem("实验结束", #selector(toggleNotification(_:)),
                               object: "实验结束", on: settings.notifyExperimentDone))
        sub.addItem(actionItem("机器离线 / 恢复", #selector(toggleNotification(_:)),
                               object: "机器离线", on: settings.notifyHostOffline))
        sub.addItem(actionItem("链路从直连掉到中转", #selector(toggleNotification(_:)),
                               object: "链路转为中转", on: settings.notifyRelay))
        sub.addItem(.separator())
        sub.addItem(actionItem("发送一条测试通知", #selector(testNotification), symbol: "bell.badge"))
        if !Notifier.available {
            sub.addItem(AppDelegate.detailItem("需以 .app 方式运行才能发通知"))
        }
        item.submenu = sub
        return item
    }

    private func settingsItem() -> NSMenuItem {
        let item = NSMenuItem(title: "设置", action: nil, keyEquivalent: "")
        item.image = AppDelegate.symbol("gearshape")
        let sub = NSMenu()
        sub.autoenablesItems = false
        sub.addItem(actionItem("偏好设置…", #selector(openPreferences), symbol: "slider.horizontal.3", key: ","))
        sub.addItem(.separator())
        sub.addItem(actionItem("用文本编辑打开设置文件", #selector(openSettingsFile), symbol: "square.and.pencil"))
        sub.addItem(actionItem("在 Finder 中显示", #selector(revealSettingsFile), symbol: "folder"))
        sub.addItem(actionItem("重新载入设置", #selector(reloadSettings), symbol: "arrow.triangle.2.circlepath"))
        sub.addItem(.separator())
        sub.addItem(actionItem("自动探测链路", #selector(toggleAutoProbe), on: autoProbeEnabled))
        sub.addItem(actionItem("开机自动启动", #selector(toggleLaunchAtLogin), on: launchAtLoginEnabled))
        sub.addItem(.separator())
        sub.addItem(actionItem("复制诊断信息（已脱敏）", #selector(copyDiagnostics), symbol: "stethoscope"))
        item.submenu = sub
        return item
    }

    // MARK: - 动作

    @objc private func refreshNow() {
        monitor.probeNow()
        gpuWatcher.probeNow()
    }
    @objc private func refreshGPU() { gpuWatcher.probeNow() }
    @objc private func toggleAutoProbe() { autoProbeEnabled.toggle() }
    @objc private func toggleLatency() { showLatency.toggle() }
    @objc private func toggleIconOnly() { iconOnly.toggle() }
    @objc private func toggleMonitoring() {
        Settings.setValue(Settings.current.gpuMonitoring ? "关" : "开", forKey: "启用监控", inSection: "GPU 监控")
    }
    @objc private func toggleShowGPU() { showGPU.toggle() }
    @objc private func toggleCompact() { compact.toggle() }
    @objc private func setRingMetric(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let metric = RingMetric(rawValue: raw) else { return }
        ringMetric = metric
    }

    /// 通知开关写回设置文件（而不是偏好），保证「设置文件 = 唯一真相」。
    @objc private func toggleNotification(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        let settings = Settings.current
        let current: Bool
        switch key {
        case "实验结束": current = settings.notifyExperimentDone
        case "机器离线": current = settings.notifyHostOffline
        default: current = settings.notifyRelay
        }
        Settings.setValue(current ? "关" : "开", forKey: key, inSection: "通知")
    }

    @objc private func testNotification() {
        Notifier.post(title: "NodeBar 测试通知", body: "能看到这条，说明实验结束等提醒可以正常送达。")
    }

    @objc private func openPreferences() { PreferencesWindowController.shared.show() }
    @objc private func openSettingsFile() { Settings.openInTextEditor() }
    @objc private func revealSettingsFile() { Settings.revealInFinder() }
    @objc private func reloadSettings() { Settings.forceReload() }

    @objc private func copyText(_ sender: NSMenuItem) {
        guard let text = sender.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc private func copyDiagnostics() {
        let report = Diagnostics.report(snapshot: snapshot, statuses: gpuStatuses)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
    }

    @objc private func connectRustDesk(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let encoded = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "rustdesk://connection/new/\(encoded)")
        else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func sshLogin(_ sender: NSMenuItem) {
        guard let target = sender.representedObject as? String else { return }
        let settings = Settings.current
        switch settings.sshTerminal {
        case .kitty: sshLoginInKitty(target, settings: settings)
        case .terminal: sshLoginInTerminal(target, ssh: settings.resolvedSSHPath)
        }
    }

    /// 直接以 ssh 作为 kitty 窗口的程序启动。`--single-instance` + 独立实例组：
    /// 多次登录共用一个 kitty 进程（各开一个窗口），且不会混进用户自己平时开的 kitty。
    private func sshLoginInKitty(_ target: String, settings: AppSettings) {
        let app = URL(fileURLWithPath: settings.resolvedKittyApp)
        let binary = app.appendingPathComponent("Contents/MacOS/kitty")
        guard FileManager.default.isExecutableFile(atPath: binary.path) else {
            presentAlert(title: "找不到 kitty", message: "\(app.path) 不存在或不是 kitty 应用。可在「偏好设置 → 程序位置」中修改，或改用「终端」。")
            return
        }
        // ssh 异常退出时停住窗口，否则报错一闪而过看不到。
        let wrapper = #""$1" "$2"; rc=$?; if (( rc != 0 )); then echo; read -k 1 "?ssh 已退出（$rc），按任意键关闭…"; fi"#
        let process = Process()
        process.executableURL = binary
        process.arguments = [
            "--single-instance", "--instance-group=nodebar-ssh",
            "--title", "ssh \(target)",
            "/bin/zsh", "-c", wrapper, "nodebar-ssh", settings.resolvedSSHPath, target,
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            presentAlert(title: "无法打开 kitty", message: "\(error.localizedDescription)")
        }
    }

    /// 生成一个一次性的 .command 脚本交给「终端」打开——不需要申请自动化（AppleScript）权限。
    private func sshLoginInTerminal(_ target: String, ssh: String) {
        let safeName = target.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        let path = (NSTemporaryDirectory() as NSString).appendingPathComponent("nodebar-ssh-\(safeName).command")
        let script = """
        #!/bin/zsh
        rm -f -- "$0"
        exec \(Format.shellQuote(ssh)) \(Format.shellQuote(target))

        """
        // 指定用 终端.app 打开：.command 的默认程序可能已被改成 kitty 等。
        let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        do {
            try script.write(toFile: path, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path)
            NSWorkspace.shared.open([URL(fileURLWithPath: path)], withApplicationAt: terminal,
                                    configuration: NSWorkspace.OpenConfiguration())
        } catch {
            presentAlert(title: "无法打开终端", message: "\(error.localizedDescription)")
        }
    }

    @objc private func pinAuto() { pinnedPeerIP = "" }
    @objc private func pinPeer(_ sender: NSMenuItem) {
        guard let ip = sender.representedObject as? String else { return }
        pinnedPeerIP = (pinnedPeerIP == ip) ? "" : ip
    }

    @objc private func openRustDesk() {
        NSWorkspace.shared.open(URL(fileURLWithPath: Settings.current.resolvedRustDeskApp))
    }

    @objc private func openTailscale() {
        NSWorkspace.shared.open(URL(fileURLWithPath: Settings.current.resolvedTailscaleApp))
    }

    // MARK: - 开机自启（LaunchAgent）

    private var launchAgentPath: String {
        NSString(string: "~/Library/LaunchAgents/\(launchAgentLabel).plist").expandingTildeInPath
    }

    private var launchAtLoginEnabled: Bool {
        FileManager.default.fileExists(atPath: launchAgentPath)
    }

    @objc private func toggleLaunchAtLogin() {
        if launchAtLoginEnabled {
            _ = Shell.run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(launchAgentLabel)"], timeout: 5)
            try? FileManager.default.removeItem(atPath: launchAgentPath)
            return
        }

        guard let executable = Bundle.main.executablePath else { return }
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(launchAgentLabel)</string>
            <key>ProgramArguments</key>
            <array>
                <string>\(executable)</string>
            </array>
            <key>RunAtLoad</key>
            <true/>
            <key>ProcessType</key>
            <string>Interactive</string>
        </dict>
        </plist>
        """
        let directory = (launchAgentPath as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        try? plist.write(toFile: launchAgentPath, atomically: true, encoding: .utf8)

        // 尝试立即激活。失败也无妨：~/Library/LaunchAgents 里的 plist 会在下次登录时被 launchd 自动加载。
        let bootstrap = Shell.run("/bin/launchctl", ["bootstrap", "gui/\(getuid())", launchAgentPath], timeout: 5)
        if !bootstrap.ok && !isAutostartRegistered {
            presentAlert(
                title: "自启已配置（下次登录生效）",
                message: """
                配置已写入：
                ~/Library/LaunchAgents/\(launchAgentLabel).plist

                当前会话无法立即激活，注销或重启后会自动启动。
                若希望立即生效，可在「系统设置 → 通用 → 登录项与扩展」中手动添加本应用。

                launchctl 返回：\(bootstrap.text.trimmingCharacters(in: .whitespacesAndNewlines))
                """
            )
        }
    }

    /// 服务是否已在当前图形会话中注册。
    private var isAutostartRegistered: Bool {
        Shell.run("/bin/launchctl", ["print", "gui/\(getuid())/\(launchAgentLabel)"], timeout: 5).ok
    }

    private func presentAlert(title: String, message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: "好")
        alert.runModal()
    }
}

if let old = UserDefaults(suiteName: "com.luxiaogen.linkstatus") {
    Settings.migratePreferences(from: old, to: .standard)
}
let application = NSApplication.shared
let appDelegate = AppDelegate()
application.delegate = appDelegate
application.setActivationPolicy(.accessory)
application.run()
