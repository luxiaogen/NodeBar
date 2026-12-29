import Cocoa
import Combine
import UserNotifications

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
    var showGuideOnLaunch = false
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    let monitor = LinkMonitor()
    let gpuWatcher = GPUWatcher()
    var pendingNotes = 0
    @Published private(set) var snapshot = Snapshot()
    private(set) var gpuStatuses: [GPUHostStatus] = []
    /// 菜单是否正打开。关着时不重建菜单，只更新状态栏标题——每 2 秒重建一次菜单纯属浪费。
    private var menuIsOpen = false
    /// 上次渲染标题的输入摘要；没变化就不重新生成进度条图片。
    private var lastTitleKey = ""
    private var settingsObserver: NSObjectProtocol?

    private let defaults = UserDefaults.standard
    private let launchAgentLabel = "com.luxiaogen.nodebar"

    private func bool(_ key: String, default value: Bool) -> Bool {
        defaults.object(forKey: key) == nil ? value : defaults.bool(forKey: key)
    }

    var iconOnly: Bool { defaults.bool(forKey: "iconOnly") }
    var showLatency: Bool {
        get { defaults.bool(forKey: "showLatency") }
        set { defaults.set(newValue, forKey: "showLatency"); renderStatusItem() }
    }
    var showGPU: Bool { bool("showGPU", default: true) }
    /// 紧凑显示时省略机器名。
    var compact: Bool { defaults.bool(forKey: "compact") }
    /// 进度条代表利用率还是显存。
    var ringMetric: RingMetric {
        get { RingMetric(rawValue: defaults.string(forKey: "ringMetric") ?? "") ?? .utilization }
        set { defaults.set(newValue.rawValue, forKey: "ringMetric"); renderStatusItem() }
    }
    var autoProbeEnabled: Bool {
        get { bool("autoProbe", default: true) }
        set { defaults.set(newValue, forKey: "autoProbe"); monitor.autoProbe = newValue; renderStatusItem() }
    }
    var pinnedPeerIP: String {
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

        NotificationCenter.default.addObserver(self, selector: #selector(languageChanged),
                                               name: AppLanguage.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(systemLocaleChanged),
                                               name: NSLocale.currentLocaleDidChangeNotification, object: nil)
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
            let region = region == "RustDesk 中继" ? L(region) : region
            Notifier.post(title: L("链路掉到中转"), body: L("%@ 的连接已从直连变为中转（%@），远程可能变卡。", name, region))
        }
        monitor.start()

        gpuWatcher.onUpdate = { [weak self] statuses in
            self?.gpuStatuses = statuses
            self?.refreshUI()
        }
        gpuWatcher.onEvent = { event in
            let settings = Settings.current
            guard settings.gpuMonitoring else { return }
            switch event {
            case .experimentFinished(let label, let duration):
                guard settings.notifyExperimentDone else { return }
                let ran = duration.map { L("，共运行约 %@", Format.duration($0)) } ?? ""
                Notifier.post(title: L("%@ 实验结束", label), body: L("GPU 利用率和显存都已回落到空闲水平%@。", ran))
            case .training(let label, let notice):
                guard (notice.outcome == .lowUsage ? settings.notifyLowUsage : settings.notifyExperimentDone) else { return }
                let duration = Format.duration(notice.end.timeIntervalSince(notice.experiment.startedAt))
                Notifier.post(title: "\(label) · \(notice.summary)", body: "\(notice.name) · \(duration)")
            case .hostOffline(let label, let reason):
                guard settings.notifyHostOffline else { return }
                Notifier.post(title: L("%@ 连不上了", label), body: reason)
            case .hostBackOnline(let label):
                guard settings.notifyHostOffline else { return }
                Notifier.post(title: L("%@ 已恢复连接", label), body: L("GPU 监控已恢复。"))
            }
        }
        gpuWatcher.onArchivePending = { [weak self] count in
            guard let self, self.pendingNotes != count else { return }
            self.pendingNotes = count
            self.refreshUI()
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
        if showGuideOnLaunch {
            PreferencesWindowController.shared.show(tab: .guide)
        }
    }

    @objc private func systemLocaleChanged() {
        if AppLanguage.selection == .system {
            NotificationCenter.default.post(name: AppLanguage.didChange, object: nil)
        }
    }

    @objc private func languageChanged() {
        lastTitleKey = ""
        refreshUI()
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

    func refreshUI() {
        // 二级菜单展开时什么都不动：顶层行的读数一变，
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

    private func renderStatusItem() {
        guard let button = statusItem?.button else { return }
        let metric = ringMetric
        // 摘要只取影响画面的输入；进度条比例取到 1%，更细的变化肉眼看不出。
        let gpuKey = gpuStatuses.map { status in
            let percent = Int((status.ringProgress(metric) ?? -1) * 100)
            return "\(status.host.label):\(status.displayLabel):\(percent):\(AppDelegate.valueText(status, metric: metric))"
        }.joined(separator: ",")
        let key = [
            snapshot.state.kind, String(Settings.current.gpuMonitoring),
            showLatency && !iconOnly ? String(AppDelegate.latency(of: snapshot.state) ?? -1) : "",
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
            var summary = ["NodeBar", AppDelegate.badge(for: snapshot.state).text]
            if !iconOnly, showLatency, let ms = AppDelegate.latency(of: snapshot.state) {
                summary.append("\(ms) ms")
            }
            if !iconOnly && showGPU {
                if Settings.current.gpuMonitoring {
                    summary += gpuStatuses.map {
                        "\($0.host.label) \($0.displayLabel) \(AppDelegate.valueText($0, metric: metric))"
                    }
                } else {
                    summary.append(L("GPU 已暂停"))
                }
            }
            button.setAccessibilityLabel(summary.joined(separator: ", "))
        }
        let tip = tooltip()
        if button.toolTip != tip { button.toolTip = tip }
        button.appearsDisabled = false
    }

    private func tooltip() -> String {
        var lines = ["NodeBar"]
        if !snapshot.peerIP.isEmpty { lines.append(L("节点：%@ %@", snapshot.peerLabel, snapshot.peerIP)) }
        lines.append(linkSummary(snapshot))
        if !Settings.current.gpuMonitoring { lines.append(L("GPU 已暂停")); return lines.joined(separator: "\n") }
        for status in gpuStatuses {
            lines.append(AppDelegate.gpuMenuLine(status))
        }
        return lines.joined(separator: "\n")
    }

    func linkSummary(_ snapshot: Snapshot) -> String {
        let since = snapshot.stateSince.map { L(" · 已持续 %@", Format.duration(Date().timeIntervalSince($0))) } ?? ""
        switch snapshot.state {
        case .direct(_, let ms):
            let latency = ms.map { " · \($0) ms" } ?? ""
            return L("直连%@%@", latency, since)
        case .relay(let region, let ms):
            let cause = snapshot.rdRelay == nil ? "Tailscale (\(region))" : L("RustDesk 中继")
            let latency = ms.map { " · \($0) ms" } ?? ""
            return L("中转 %@%@%@", cause, latency, since)
        case .probing:
            return L("探测中…")
        case .idle:
            return L("待机 · 当前没有活动连接")
        case .unavailable(let reason):
            return L(reason)
        case .notInstalled:
            return L("未找到 Tailscale，可在偏好设置中指定命令路径")
        case .noPeers:
            return L("Tailscale 暂无节点")
        }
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
    var building = NSMenu()

    /// 重建菜单内容。
    ///
    /// 不能直接 `removeAllItems()` 再重新添加：菜单打开时每次数据更新（链路约 2 秒一次、
    /// GPU 每次采样）都会走到这里，删掉父菜单项会让正展开的子菜单当场收起——
    /// 鼠标还没移过去二级菜单就消失了。所以先构造到一份新菜单里，再按「身份」
    /// 把内容同步到现有菜单：身份相同的项原地改标题/状态，对象不变，子菜单保持展开。
    private func rebuildMenu() {
        building = NSMenu()
        building.autoenablesItems = false
        populateMenu(snapshot: snapshot, gpu: gpuStatuses, settings: Settings.current, issues: Settings.issues)
        menu.autoenablesItems = false
        AppDelegate.syncMenu(menu, from: building)
        building = NSMenu()
        // 子菜单也要回调到这里，才知道它们何时展开 / 收起。
        observeSubmenus(menu)
    }

    private func observeSubmenus(_ parent: NSMenu) {
        for child in parent.items.compactMap(\.submenu) {
            child.delegate = self
            observeSubmenus(child)
        }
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

    // MARK: - 开机自启（LaunchAgent）

    private var launchAgentPath: String {
        NSString(string: "~/Library/LaunchAgents/\(launchAgentLabel).plist").expandingTildeInPath
    }

    var launchAtLoginEnabled: Bool {
        FileManager.default.fileExists(atPath: launchAgentPath)
    }

    @objc func toggleLaunchAtLogin() {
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
                title: L("自启已配置（下次登录生效）"),
                message: L("已写入 %@。请注销或重启以启用自启。\n\nlaunchctl 返回：%@", launchAgentPath, bootstrap.text.trimmingCharacters(in: .whitespacesAndNewlines))
            )
        }
    }

    /// 服务是否已在当前图形会话中注册。
    private var isAutostartRegistered: Bool {
        Shell.run("/bin/launchctl", ["print", "gui/\(getuid())/\(launchAgentLabel)"], timeout: 5).ok
    }

    func presentAlert(title: String, message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.addButton(withTitle: L("好"))
        alert.runModal()
    }
}
