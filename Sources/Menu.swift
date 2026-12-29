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

    /// 只读数据用系统文本标签，避免 NSMenu 把显存和进程读数淡化成禁用色。
    private static func detailItem(_ text: String) -> NSMenuItem {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        item.isEnabled = false
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingMiddle
        label.sizeToFit()
        let row = NSView(frame: NSRect(x: 0, y: 0, width: min(480, ceil(label.frame.width) + 32), height: 22))
        label.frame = row.bounds.insetBy(dx: 14, dy: 3)
        label.autoresizingMask = [.width]
        label.toolTip = text
        row.addSubview(label)
        item.view = row
        return item
    }

    private func actionItem(_ title: String, _ action: Selector, symbol name: String? = nil,
                            key: String = "", object: Any? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.representedObject = object
        if let name { item.image = AppDelegate.symbol(name) }
        return item
    }

    private static func appIcon(_ path: String) -> NSImage? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: path)
        icon.size = NSSize(width: 16, height: 16)
        return icon
    }

    func populateMenu(snapshot: Snapshot, gpu: [GPUHostStatus], settings: AppSettings, issues: [SettingsIssue]) {
        building.addItem(linkItem(snapshot))
        appendGPUSection(gpu, settings: settings)
        if pendingNotes > 0 {
            let title = settings.archiveEnabled ? L("%@ 条记录待归档，将自动重试", pendingNotes) : L("归档已暂停，%@ 条记录待写入", pendingNotes)
            building.addItem(actionItem(title, #selector(openArchiveSettings), symbol: "exclamationmark.triangle"))
        }

        building.addItem(.separator())
        building.addItem(actionItem(L("立即刷新"), #selector(refreshNow), symbol: "arrow.clockwise", key: "r"))
        let rustDesk = actionItem(L("打开 RustDesk"), #selector(openRustDesk))
        rustDesk.image = AppDelegate.appIcon(settings.resolvedRustDeskApp)
        building.addItem(rustDesk)
        let tailscale = actionItem(L("打开 Tailscale"), #selector(openTailscale))
        tailscale.image = AppDelegate.appIcon(settings.resolvedTailscaleApp)
        building.addItem(tailscale)

        building.addItem(.separator())
        building.addItem(actionItem(L("偏好设置…"), #selector(openPreferences), symbol: "gearshape", key: ","))
        building.addItem(helpItem(issues))
        building.addItem(.separator())
        let quit = NSMenuItem(title: L("退出 NodeBar"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.image = AppDelegate.symbol("power")
        building.addItem(quit)
    }

    private func helpItem(_ issues: [SettingsIssue]) -> NSMenuItem {
        let item = NSMenuItem(title: L("帮助与诊断"), action: nil, keyEquivalent: "")
        item.image = AppDelegate.symbol(issues.isEmpty ? "questionmark.circle" : "exclamationmark.triangle")
        let sub = NSMenu()
        sub.autoenablesItems = false
        if !issues.isEmpty {
            sub.addItem(AppDelegate.sectionHeader(L("设置文件有 %@ 处问题", issues.count)))
            for issue in issues.prefix(20) { sub.addItem(AppDelegate.detailItem(issue.text)) }
            sub.addItem(actionItem(L("打开偏好设置…"), #selector(openPreferences), symbol: "gearshape"))
            sub.addItem(.separator())
        }
        sub.addItem(actionItem(L("上手指南…"), #selector(openGuide), symbol: "book"))
        sub.addItem(.separator())
        sub.addItem(actionItem(L("复制诊断信息（已脱敏）"), #selector(copyDiagnostics), symbol: "stethoscope"))
        sub.addItem(actionItem(L("重新载入设置"), #selector(reloadSettings), symbol: "arrow.triangle.2.circlepath"))
        item.submenu = sub
        return item
    }

    private func linkItem(_ snapshot: Snapshot) -> NSMenuItem {
        let session = snapshot.rdRelay ?? snapshot.rdSession
        let named = !snapshot.peerLabel.isEmpty && snapshot.peerLabel != "—" && snapshot.peerLabel != snapshot.peerIP
        let name: String
        switch snapshot.state {
        case .notInstalled, .noPeers: name = "Tailscale"
        default: name = session != nil ? "RustDesk" : (named ? snapshot.peerLabel : "Tailscale")
        }
        let state: String
        let icon: String
        switch snapshot.state {
        case .unavailable: state = L("无法检测"); icon = "exclamationmark.triangle"
        case .notInstalled: state = L("未安装"); icon = "exclamationmark.triangle"
        case .relay: state = L("中转"); icon = "arrow.triangle.branch"
        default: state = AppDelegate.badge(for: snapshot.state).text; icon = "link"
        }
        let latency = AppDelegate.latency(of: snapshot.state).map { " · \($0) ms" } ?? ""
        let title = "\(name) · \(state)\(latency)"
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.identifier = NSUserInterfaceItemIdentifier("peer")
        item.image = AppDelegate.symbol(icon)
        item.attributedTitle = NSAttributedString(string: title, attributes: [.font: AppDelegate.menuFont])
        let sub = NSMenu()
        sub.autoenablesItems = false
        if named { sub.addItem(AppDelegate.sectionHeader(snapshot.peerLabel)) }
        sub.addItem(AppDelegate.detailItem(linkSummary(snapshot)))
        if let session {
            sub.addItem(AppDelegate.detailItem("RustDesk · \(session.kind.label) · \(session.remoteHost):\(session.remotePort)"))
        } else {
            sub.addItem(AppDelegate.detailItem(L("RustDesk 未连接")))
        }
        if let history = snapshot.history {
            sub.addItem(AppDelegate.detailItem(L("上次检测 · %@ · %@ 个节点在线", Format.ago(history.date), history.online)))
        }
        if !autoProbeEnabled { sub.addItem(AppDelegate.detailItem(L("自动探测已关闭"))) }

        if !snapshot.peerIP.isEmpty {
            sub.addItem(.separator())
            sub.addItem(actionItem(L("用 RustDesk 连接"), #selector(connectRustDesk(_:)),
                                   symbol: "display", object: snapshot.peerIP))
            sub.addItem(actionItem(L("复制 IP（%@）", snapshot.peerIP), #selector(copyText(_:)),
                                   symbol: "doc.on.doc", object: snapshot.peerIP))
            if let dns = snapshot.peer?.dnsName, !dns.isEmpty {
                let trimmed = dns.hasSuffix(".") ? String(dns.dropLast()) : dns
                sub.addItem(actionItem(L("复制域名（%@）", trimmed), #selector(copyText(_:)),
                                       symbol: "link", object: trimmed))
            }
        }
        var details: [String] = []
        if case .direct(let endpoint, _) = snapshot.state, !endpoint.isEmpty {
            details.append(L("连接地址 %@", endpoint))
        }
        if let relay = snapshot.relayServer { details.append(L("服务器 %@", relay)) }
        if !details.isEmpty {
            sub.addItem(.separator())
            for text in details { sub.addItem(Self.detailItem(text)) }
        }
        item.submenu = sub
        return item
    }

    @objc private func openArchiveSettings() {
        PreferencesWindowController.shared.show(tab: .notify)
    }

    // MARK: - GPU 菜单区

    private func appendGPUSection(_ gpu: [GPUHostStatus], settings: AppSettings) {
        guard settings.gpuMonitoring else {
            building.addItem(actionItem(L("GPU 监控已暂停…"), #selector(openMonitoring), symbol: "pause.circle"))
            return
        }
        let hosts = settings.hosts
        guard !hosts.isEmpty else {
            let title = settings.configuredHosts.isEmpty ? L("添加 GPU 机器…") : L("管理机器…")
            building.addItem(actionItem(title, #selector(openMachines), symbol: "plus"))
            return
        }
        // 首次采样可能乱序返回，按配置顺序为仍在检测的机器保留位置。
        let byTarget = Dictionary(uniqueKeysWithValues: gpu.map { ($0.host.ssh, $0) })
        let statuses = hosts.map { byTarget[$0.ssh] ?? GPUHostStatus(host: $0) }
        let visible = statuses.prefix(5)
        let remaining = statuses.dropFirst(5)
        let visibleWidth = Self.labelWidth(visible)
        for row in visible { building.addItem(gpuHostItem(row, labelWidth: visibleWidth)) }
        if !remaining.isEmpty {
            let title = remaining.count == 1 ? L("其余 1 台机器") : L("其余 %@ 台机器", remaining.count)
            let more = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            more.identifier = NSUserInterfaceItemIdentifier("moreHosts")
            let alert = remaining.contains { $0.load == .offline || $0.load == .failed }
            more.image = Self.symbol(alert ? "exclamationmark.triangle" : "ellipsis.circle")
            let sub = NSMenu()
            sub.autoenablesItems = false
            let width = Self.labelWidth(remaining)
            for row in remaining { sub.addItem(gpuHostItem(row, labelWidth: width)) }
            more.submenu = sub
            building.addItem(more)
        }
    }

    private func gpuHostItem(_ status: GPUHostStatus, labelWidth: CGFloat) -> NSMenuItem {
        let item = Self.gpuMenuItem(for: status, metric: ringMetric, labelWidth: labelWidth)
        item.identifier = NSUserInterfaceItemIdentifier("gpu|\(status.host.label)|\(status.host.ssh)")
        item.isEnabled = true
        let host = status.host
        let sub = NSMenu()
        sub.autoenablesItems = false
        sub.addItem(Self.sectionHeader("\(host.label) · \(status.displayLabel)"))
        if status.load == .offline || status.load == .failed {
            sub.addItem(Self.detailItem(status.detail.description))
            if let seen = status.updatedAt {
                sub.addItem(Self.detailItem(L("最后一次取到数据：%@", Format.ago(seen))))
            }
        } else {
            for card in status.cards {
                sub.addItem(Self.detailItem(String(
                    format: L("卡%d  %@ · %.0f%% · %@/%@ GB"),
                    card.index, card.name as NSString, card.util,
                    Format.gb(card.memUsed) as NSString, Format.gb(card.memTotal) as NSString
                )))
                var detail = card.availability(host)
                if let free = card.freeMiB { detail += L(" · 可用 %@ GB", Format.gb(free)) }
                if card.snapshot != nil {
                    let load = card.workload(host)
                    detail += L(" · 桌面 %@ MiB · 计算 %@ MiB", load.desktopMiB, load.computeMiB)
                }
                sub.addItem(Self.detailItem(detail))
            }
            if let since = status.busySince {
                sub.addItem(Self.detailItem(L("本轮已运行 %@", Format.duration(Date().timeIntervalSince(since)))))
            }
            if let hint = status.loadHint { sub.addItem(Self.detailItem(hint)) }
            if !status.processes.isEmpty {
                sub.addItem(.separator())
                sub.addItem(Self.sectionHeader(L("活跃进程 · 显存 · 已运行")))
                for process in status.processes.prefix(5) {
                    let prefix = process.cardIndex.map { L("卡 %@ · ", $0) } ?? ""
                    let pid = process.pid.map { " · PID \($0)" } ?? ""
                    sub.addItem(Self.detailItem(prefix + process.menuLine + pid))
                }
                if status.processes.count > 5 {
                    sub.addItem(Self.detailItem(L("另有 %@ 个进程", status.processes.count - 5)))
                }
            }
        }
        sub.addItem(.separator())
        sub.addItem(actionItem(L("在%@中 SSH 登录", Settings.current.sshTerminal.displayName), #selector(sshLogin(_:)), symbol: "terminal", object: host.ssh))
        sub.addItem(actionItem(L("复制 SSH 命令"), #selector(copyText(_:)), symbol: "doc.on.doc", object: "ssh \(host.ssh)"))
        sub.addItem(actionItem(L("刷新 GPU"), #selector(refreshGPU), symbol: "arrow.clockwise"))
        sub.addItem(.separator())
        sub.addItem(Self.detailItem(L("运行：有计算进程、利用率 ≥%@%% 或非桌面显存 ≥%@ GB", Int(host.busyThreshold), Format.gb(host.vramBusyThreshold))))
        sub.addItem(Self.detailItem(L("空闲：无计算进程、利用率 ≤%@%% 且非桌面显存 ≤%@ GB", Int(host.idleThreshold), Format.gb(host.vramIdleThreshold))))
        if let date = status.updatedAt, status.load != .offline, status.load != .failed {
            sub.addItem(Self.detailItem(L("更新于 %@", Format.ago(date))))
        }
        item.submenu = sub
        return item
    }

    private static let menuFont = NSFont.monospacedDigitSystemFont(ofSize: NSFont.menuFont(ofSize: 0).pointSize, weight: .regular)

    private static func labelWidth(_ rows: ArraySlice<GPUHostStatus>) -> CGFloat {
        let width = rows.map { ($0.host.label as NSString).size(withAttributes: [.font: menuFont]).width }.max() ?? 0
        return ceil(max(16, width))
    }

    static func gpuMenuLine(_ status: GPUHostStatus) -> String {
        guard status.load != .offline, status.load != .failed, let peak = status.peakUtil, let used = status.memUsed else {
            return "\(status.host.label)\t—\t\(status.displayLabel)"
        }
        return "\(status.host.label)\t\(Int(peak.rounded()))%\t\(status.displayLabel)\t\(Format.gb(used)) GB"
    }

    static func gpuMenuItem(for status: GPUHostStatus, metric: RingMetric = .utilization, labelWidth: CGFloat = 16) -> NSMenuItem {
        let line = gpuMenuLine(status)
        let item = NSMenuItem(title: line, action: nil, keyEquivalent: "")
        item.isEnabled = false
        let paragraph = NSMutableParagraphStyle()
        let stateWidth: CGFloat = AppLanguage.current == .english ? 92 : 64
        paragraph.tabStops = [
            NSTextTab(textAlignment: .right, location: labelWidth + 44),
            NSTextTab(textAlignment: .left, location: labelWidth + 58),
            NSTextTab(textAlignment: .right, location: labelWidth + 58 + stateWidth + 58)
        ]
        item.attributedTitle = NSAttributedString(string: line, attributes: [.font: menuFont, .paragraphStyle: paragraph])
        let color = gpuMenuColor(status, metric: metric)
        item.image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 4.5, dy: 4.5)).fill()
            return true
        }
        return item
    }

    private static func gpuMenuColor(_ status: GPUHostStatus, metric: RingMetric) -> NSColor {
        switch status.load {
        case .offline, .failed: return .systemRed
        case .unknown, .running, .idle:
            return (status.ringProgress(metric) ?? 0) >= highLoadProgress ? .systemOrange : .secondaryLabelColor
        }
    }

    // MARK: - 动作

    @objc private func refreshNow() {
        monitor.probeNow()
        gpuWatcher.probeNow()
    }
    @objc private func refreshGPU() { gpuWatcher.probeNow() }

    @objc private func openMonitoring() { PreferencesWindowController.shared.show(tab: .link) }
    @objc private func openPreferences() { PreferencesWindowController.shared.show() }
    @objc private func openGuide() { PreferencesWindowController.shared.show(tab: .guide) }
    @objc private func openMachines() { PreferencesWindowController.shared.show(tab: .machines) }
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

    @objc private func openRustDesk() {
        NSWorkspace.shared.open(URL(fileURLWithPath: Settings.current.resolvedRustDeskApp))
    }

    @objc private func openTailscale() {
        NSWorkspace.shared.open(URL(fileURLWithPath: Settings.current.resolvedTailscaleApp))
    }
}
