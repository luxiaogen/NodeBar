import Cocoa

extension AppDelegate {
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
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular),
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

    func populateMenu() {

        appendIssuesSection()
        appendLinkSection()
        appendGPUSection()

        building.addItem(.separator())
        building.addItem(actionItem(L("立即检测"), #selector(refreshNow), symbol: "arrow.clockwise", key: "r"))
        building.addItem(peerPickerItem())
        building.addItem(displayOptionsItem())
        building.addItem(notificationOptionsItem())

        building.addItem(.separator())
        let settings = Settings.current
        let rustDesk = actionItem(L("打开 RustDesk"), #selector(openRustDesk))
        rustDesk.image = AppDelegate.appIcon(settings.resolvedRustDeskApp)
        building.addItem(rustDesk)
        let tailscale = actionItem(L("打开 Tailscale"), #selector(openTailscale))
        tailscale.image = AppDelegate.appIcon(settings.resolvedTailscaleApp)
        building.addItem(tailscale)
        building.addItem(settingsItem())

        building.addItem(.separator())
        let quit = NSMenuItem(title: L("退出 NodeBar"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.image = AppDelegate.symbol("power")
        building.addItem(quit)
    }

    /// 设置文件有问题时置顶提示，并能直接点开文件改。
    private func appendIssuesSection() {
        let issues = Settings.issues
        guard !issues.isEmpty else { return }
        let item = NSMenuItem(title: L("设置文件有 %@ 处问题", issues.count), action: nil, keyEquivalent: "")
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
        sub.addItem(actionItem(L("打开偏好设置…"), #selector(openPreferences), symbol: "slider.horizontal.3"))
        item.submenu = sub
        building.addItem(item)
        building.addItem(.separator())
    }

    private func appendLinkSection() {
        building.addItem(AppDelegate.sectionHeader(L("远程链路")))

        let (color, _) = AppDelegate.badge(for: snapshot.state)
        let name = snapshot.peerIP.isEmpty ? L("暂无目标节点") : "\(snapshot.peerLabel)  \(snapshot.peerIP)"
        let peerItem = NSMenuItem(title: name, action: nil, keyEquivalent: "")
        peerItem.identifier = NSUserInterfaceItemIdentifier("peer")   // 标题随状态变，身份不能跟着变
        peerItem.attributedTitle = AppDelegate.attributedMenuLine(name, color: color)
        if !snapshot.peerIP.isEmpty {
            let sub = NSMenu()
            sub.autoenablesItems = false
            sub.addItem(actionItem(L("用 RustDesk 连接"), #selector(connectRustDesk(_:)),
                                   symbol: "display", object: snapshot.peerIP))
            sub.addItem(actionItem(L("复制 IP（%@）", snapshot.peerIP), #selector(copyText(_:)),
                                   symbol: "doc.on.doc", object: snapshot.peerIP))
            if let dns = snapshot.peer?.dnsName, !dns.isEmpty {
                let trimmed = dns.hasSuffix(".") ? String(dns.dropLast()) : dns
                sub.addItem(actionItem(L("复制域名（%@）", trimmed), #selector(copyText(_:)),
                                       symbol: "link", object: trimmed))
            }
            peerItem.submenu = sub
        } else {
            peerItem.isEnabled = false
        }
        building.addItem(peerItem)

        building.addItem(AppDelegate.detailItem(linkSummary()))
        if let history = snapshot.history {
            building.addItem(AppDelegate.detailItem(L("历史记录 · %@有 %@ 个节点在线", Format.ago(history.date), history.online)))
        }
        if case .direct(let endpoint, _) = snapshot.state {
            building.addItem(AppDelegate.detailItem(L("路径 %@", endpoint)))
        }
        if case .relay = snapshot.state, snapshot.rdRelay == nil {
            building.addItem(AppDelegate.detailItem(L("NAT 打洞未成功，流量经 Tailscale 中继转发")))
        }
        if let session = snapshot.rdSession {
            building.addItem(AppDelegate.detailItem("RustDesk \(session.kind.label) → \(session.remoteHost):\(session.remotePort)"))
        } else {
            building.addItem(AppDelegate.detailItem(L("RustDesk 未连接")))
        }
        if let relay = snapshot.relayServer {
            building.addItem(AppDelegate.detailItem(L("服务器 %@", relay)))
        }
        if !autoProbeEnabled {
            building.addItem(AppDelegate.detailItem(L("自动探测已关闭（设置 ▸ 自动探测）")))
        }
    }

    // MARK: - GPU 菜单区

    private func appendGPUSection() {
        building.addItem(.separator())
        let enabled = Settings.current.gpuMonitoring
        let updated = (enabled ? gpuUpdatedAt : nil).map { L(" · 更新于 %@", Format.ago($0)) } ?? ""
        building.addItem(AppDelegate.sectionHeader("GPU\(updated)"))

        building.addItem(actionItem(L("启用 GPU 后台监控"), #selector(toggleMonitoring), on: enabled))
        if !enabled {
            building.addItem(AppDelegate.detailItem(L("已暂停，SSH 采样已停止")))
            building.addItem(actionItem(L("管理机器…"), #selector(openMachines), symbol: "gearshape"))
            return
        }
        if Settings.current.hosts.isEmpty {
            building.addItem(AppDelegate.detailItem(L("还没有要监控的机器")))
            building.addItem(actionItem(L("添加机器…"), #selector(openMachines), symbol: "plus"))
            return
        }
        if gpuStatuses.isEmpty {
            building.addItem(AppDelegate.detailItem(L("首次采样中…")))
            return
        }
        for status in gpuStatuses {
            building.addItem(gpuHostItem(status))
        }
    }

    /// 机器行：一行概览，子菜单里放逐卡明细与操作。
    private func gpuHostItem(_ status: GPUHostStatus) -> NSMenuItem {
        let item = AppDelegate.gpuMenuItem(for: status, metric: ringMetric)
        item.identifier = NSUserInterfaceItemIdentifier("gpu|\(status.host.label)|\(status.host.ssh)")
        item.isEnabled = true
        let sub = NSMenu()
        sub.autoenablesItems = false

        if status.load == .offline || status.load == .failed {
            sub.addItem(AppDelegate.detailItem(status.detail.description))
            if let seen = status.updatedAt {
                sub.addItem(AppDelegate.detailItem(L("最后一次取到数据：%@", Format.ago(seen))))
            }
        } else {
            for card in status.cards {
                sub.addItem(AppDelegate.detailItem(String(
                    format: L("卡%d  %@ · %.0f%% · %@/%@ GB"),
                    card.index, card.name as NSString, card.util,
                    Format.gb(card.memUsed) as NSString, Format.gb(card.memTotal) as NSString
                )))
            }
            if let since = status.busySince {
                sub.addItem(AppDelegate.detailItem(L("本轮已运行 %@", Format.duration(Date().timeIntervalSince(since)))))
            }
            if !status.processes.isEmpty {
                sub.addItem(.separator())
                sub.addItem(AppDelegate.sectionHeader(L("计算进程 · 显存 · 已运行")))
                for process in status.processes.prefix(5) {
                    sub.addItem(AppDelegate.detailItem(process.menuLine))
                }
                if status.processes.count > 5 {
                    sub.addItem(AppDelegate.detailItem(L("另有 %@ 个进程", status.processes.count - 5)))
                }
                sub.addItem(.separator())
            }
        }
        let host = status.host
        sub.addItem(AppDelegate.detailItem(
            L("单卡阈值：利用率 ≥%@%% 或显存 ≥%@GB 为运行中", Int(host.busyThreshold), Format.gb(host.vramBusyThreshold))
        ))
        sub.addItem(.separator())
        sub.addItem(actionItem(L("在%@中 SSH 登录", Settings.current.sshTerminal.displayName), #selector(sshLogin(_:)), symbol: "terminal", object: host.ssh))
        sub.addItem(actionItem(L("复制 ssh %@", host.ssh), #selector(copyText(_:)),
                               symbol: "doc.on.doc", object: "ssh \(host.ssh)"))
        sub.addItem(actionItem(L("立即刷新 GPU"), #selector(refreshGPU), symbol: "arrow.clockwise"))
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
            .font: NSFont.monospacedDigitSystemFont(ofSize: NSFont.menuFont(ofSize: 0).pointSize, weight: .regular),
        ]))
        return line
    }

    static func gpuMenuItem(for status: GPUHostStatus, metric: RingMetric = .utilization) -> NSMenuItem {
        let item = NSMenuItem(title: gpuMenuLine(status), action: nil, keyEquivalent: "")
        item.isEnabled = false
        item.attributedTitle = attributedMenuLine(gpuMenuLine(status), color: gpuMenuColor(status, metric: metric))
        return item
    }

    static func gpuMenuLine(_ status: GPUHostStatus) -> String {
        guard status.load != .offline, status.load != .failed else {
            return "\(status.host.label)  \(status.load.label) (\(status.detail))"
        }
        let peak = status.peakUtil.map { String(format: "%.0f%%", $0) } ?? "—"
        let cards = status.cards.count > 1 ? L("（%@ 卡峰值）", status.cards.count) : ""
        let memory = status.memUsed.map { used in
            status.memTotal.map { " · \(Format.gb(used))/\(Format.gb($0)) GB" } ?? ""
        } ?? ""
        let ran = (status.load == .running ? status.busySince : nil)
            .map { L(" · 已跑 %@", Format.duration(Date().timeIntervalSince($0))) } ?? ""
        return "\(status.host.label)  \(peak)\(cards) · \(status.load.label)\(memory)\(ran)"
    }

    private static func gpuMenuColor(_ status: GPUHostStatus, metric: RingMetric) -> NSColor {
        switch status.load {
        case .offline, .failed: return .systemRed
        case .unknown, .running, .idle:
            return (status.ringProgress(metric) ?? 0) >= highLoadProgress ? .systemOrange : .secondaryLabelColor
        }
    }

    // MARK: - 子菜单

    private func peerPickerItem() -> NSMenuItem {
        let item = NSMenuItem(title: L("监控节点"), action: nil, keyEquivalent: "")
        item.image = AppDelegate.symbol("scope")
        let sub = NSMenu()
        sub.autoenablesItems = false
        sub.addItem(actionItem(L("自动（跟随活动连接）"), #selector(pinAuto), on: pinnedPeerIP.isEmpty))
        sub.addItem(.separator())
        if snapshot.peers.isEmpty {
            let text: String
            switch snapshot.state {
            case .unavailable, .notInstalled, .noPeers: text = linkSummary()
            default: text = L("没有在线的 Tailscale 节点")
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
        let item = NSMenuItem(title: L("菜单栏显示"), action: nil, keyEquivalent: "")
        item.image = AppDelegate.symbol("menubar.rectangle")
        let sub = NSMenu()
        sub.autoenablesItems = false
        sub.addItem(actionItem(L("紧凑显示"), #selector(toggleCompact), on: compact))
        sub.addItem(actionItem(L("显示延迟"), #selector(toggleLatency), on: showLatency))
        sub.addItem(actionItem(L("显示 GPU"), #selector(toggleShowGPU), on: showGPU))
        sub.addItem(actionItem(L("仅显示链路图标"), #selector(toggleIconOnly), on: iconOnly))
        sub.addItem(.separator())
        sub.addItem(AppDelegate.sectionHeader(L("进度条指标")))
        sub.addItem(actionItem(L("GPU 利用率（此刻在不在算）"), #selector(setRingMetric(_:)),
                               object: RingMetric.utilization.rawValue, on: ringMetric == .utilization))
        sub.addItem(actionItem(L("显存占用（实验还在不在）"), #selector(setRingMetric(_:)),
                               object: RingMetric.memory.rawValue, on: ringMetric == .memory))
        item.submenu = sub
        return item
    }

    private func notificationOptionsItem() -> NSMenuItem {
        let settings = Settings.current
        let item = NSMenuItem(title: L("通知"), action: nil, keyEquivalent: "")
        item.image = AppDelegate.symbol("bell")
        let sub = NSMenu()
        sub.autoenablesItems = false
        sub.addItem(actionItem(L("实验结束"), #selector(toggleNotification(_:)),
                               object: "实验结束", on: settings.notifyExperimentDone))
        sub.addItem(actionItem(L("机器离线 / 恢复"), #selector(toggleNotification(_:)),
                               object: "机器离线", on: settings.notifyHostOffline))
        sub.addItem(actionItem(L("链路从直连掉到中转"), #selector(toggleNotification(_:)),
                               object: "链路转为中转", on: settings.notifyRelay))
        sub.addItem(.separator())
        sub.addItem(actionItem(L("发送一条测试通知"), #selector(testNotification), symbol: "bell.badge"))
        if !Notifier.available {
            sub.addItem(AppDelegate.detailItem(L("需以 .app 方式运行才能发通知")))
        }
        item.submenu = sub
        return item
    }

    private func settingsItem() -> NSMenuItem {
        let item = NSMenuItem(title: L("设置"), action: nil, keyEquivalent: "")
        item.image = AppDelegate.symbol("gearshape")
        let sub = NSMenu()
        sub.autoenablesItems = false
        sub.addItem(actionItem(L("偏好设置…"), #selector(openPreferences), symbol: "slider.horizontal.3", key: ","))
        sub.addItem(actionItem(L("上手指南…"), #selector(openGuide), symbol: "book"))
        sub.addItem(.separator())
        sub.addItem(actionItem(L("用文本编辑打开设置文件"), #selector(openSettingsFile), symbol: "square.and.pencil"))
        sub.addItem(actionItem(L("在 Finder 中显示"), #selector(revealSettingsFile), symbol: "folder"))
        sub.addItem(actionItem(L("重新载入设置"), #selector(reloadSettings), symbol: "arrow.triangle.2.circlepath"))
        sub.addItem(.separator())
        sub.addItem(actionItem(L("自动探测链路"), #selector(toggleAutoProbe), on: autoProbeEnabled))
        sub.addItem(actionItem(L("开机自动启动"), #selector(toggleLaunchAtLogin), on: launchAtLoginEnabled))
        sub.addItem(.separator())
        sub.addItem(actionItem(L("复制诊断信息（已脱敏）"), #selector(copyDiagnostics), symbol: "stethoscope"))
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
        Notifier.post(title: L("NodeBar 测试通知"), body: L("能看到这条，说明实验结束等提醒可以正常送达。"))
    }

    @objc private func openPreferences() { PreferencesWindowController.shared.show() }
    @objc private func openGuide() { PreferencesWindowController.shared.show(tab: .guide) }
    @objc private func openMachines() { PreferencesWindowController.shared.show(tab: .machines) }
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
            presentAlert(title: L("找不到 kitty"), message: L("%@ 不存在或不是 kitty 应用。可在「偏好设置 → 程序位置」中修改，或改用「终端」。", app.path))
            return
        }
        // ssh 异常退出时停住窗口，否则报错一闪而过看不到。
        let wrapper = #""$1" "$2"; rc=$?; if (( rc != 0 )); then echo; read -k 1 "?ssh ($rc) · $3"; fi"#
        let process = Process()
        process.executableURL = binary
        process.arguments = [
            "--single-instance", "--instance-group=nodebar-ssh",
            "--title", "ssh \(target)",
            "/bin/zsh", "-c", wrapper, "nodebar-ssh", settings.resolvedSSHPath, target, L("按任意键关闭…"),
        ]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            presentAlert(title: L("无法打开 kitty"), message: "\(error.localizedDescription)")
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
            presentAlert(title: L("无法打开终端"), message: "\(error.localizedDescription)")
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
}
