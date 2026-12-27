import AppKit
import SwiftUI

// MARK: - 偏好设置窗口
//
// 界面语言作为显示偏好即时保存。其他设置来自设置文件，窗口读取 `Settings.current` 编辑一份草稿，
// 点「保存」后用 `Settings.save` 整体重写文件，热重载链路与手改文件完全相同。
// 文件被外部修改时，窗口里若没有未保存的改动会自动跟上。

final class PreferencesModel: ObservableObject {
    @Published var language = AppLanguage.selection {
        didSet { AppLanguage.selection = language }
    }
    @Published var draft: AppSettings
    @Published private(set) var saved: AppSettings
    @Published var selectedHost: UUID?
    @Published var issues: [SettingsIssue] = Settings.issues

    private var observer: NSObjectProtocol?

    init() {
        let current = Settings.current
        draft = current
        saved = current
        selectedHost = current.configuredHosts.first?.id
        observer = NotificationCenter.default.addObserver(
            forName: Settings.didChange, object: nil, queue: .main
        ) { [weak self] _ in self?.externalChange() }
    }

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    var isDirty: Bool { Settings.render(draft) != Settings.render(saved) }

    /// 保存前的校验结果；有问题时禁止保存，避免写出一份读回来会被丢弃的配置。
    var validationErrors: [String] {
        var errors: [String] = []
        let directory = (draft.archiveDirectory as NSString).expandingTildeInPath
        if draft.archiveDirectory.contains(where: { $0.isNewline }) {
            errors.append(L("归档目录不能包含换行符"))
        } else if draft.archiveEnabled && !directory.hasPrefix("/") {
            errors.append(L("请选择实验归档目录"))
        }
        var seen = Set<String>()
        for host in draft.configuredHosts {
            let name = host.label.trimmingCharacters(in: .whitespaces)
            let ssh = host.ssh.trimmingCharacters(in: .whitespaces)
            if name.isEmpty { errors.append(L("有一台机器没有填写显示名")) }
            let displayName = name.isEmpty ? L("未命名") : name
            if ssh.isEmpty { errors.append(L("机器「%@」没有填写 SSH 目标", displayName)) }
            if !ssh.isEmpty, !seen.insert(ssh).inserted { errors.append(L("SSH 目标「%@」重复", ssh)) }
            if host.idleThreshold > host.busyThreshold { errors.append(L("「%@」的空闲利用率大于忙碌利用率", name)) }
            if host.vramIdleThreshold > host.vramBusyThreshold { errors.append(L("「%@」的空闲显存大于忙碌显存", name)) }
        }
        return errors
    }

    func save() {
        guard validationErrors.isEmpty else { return }
        var cleaned = draft
        cleaned.configuredHosts = cleaned.configuredHosts.map { host in
            var host = host
            host.label = host.label.trimmingCharacters(in: .whitespaces)
            host.ssh = host.ssh.trimmingCharacters(in: .whitespaces)
            return host
        }
        if cleaned.gpuIdleInterval < cleaned.gpuInterval { cleaned.gpuIdleInterval = cleaned.gpuInterval }
        Settings.save(cleaned)
    }

    func revert() {
        let keep = selectedHost
        draft = saved
        selectedHost = draft.configuredHosts.contains { $0.id == keep } ? keep : draft.configuredHosts.first?.id
    }

    func restoreDefaults() {
        var defaults = AppSettings()
        defaults.configuredHosts = draft.configuredHosts
        draft = defaults
    }

    func addHost() {
        let host = GPUHost(label: L("新机器"), ssh: "")
        draft.configuredHosts.append(host)
        selectedHost = host.id
    }

    func removeSelectedHost() {
        guard let id = selectedHost, let index = draft.configuredHosts.firstIndex(where: { $0.id == id }) else { return }
        draft.configuredHosts.remove(at: index)
        let next = min(index, draft.configuredHosts.count - 1)
        selectedHost = next >= 0 ? draft.configuredHosts[next].id : nil
    }

    func moveSelectedHost(by offset: Int) {
        guard let id = selectedHost, let index = draft.configuredHosts.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        guard draft.configuredHosts.indices.contains(target) else { return }
        draft.configuredHosts.swapAt(index, target)
    }

    /// 文件被外部改了：没有未保存改动就直接跟上，否则保留用户正在编辑的草稿。
    private func externalChange() {
        let latest = Settings.current
        issues = Settings.issues
        // 文件重新解析后 UUID 会变：按 SSH 目标沿用旧身份，列表选中项不跳。
        var remapped = latest
        remapped.configuredHosts = latest.configuredHosts.map { host in
            var host = host
            if let old = saved.configuredHosts.first(where: { $0.ssh == host.ssh }) { host.id = old.id }
            return host
        }
        let wasDirty = isDirty
        saved = remapped
        if !wasDirty { revert() }
    }
}

final class PreferencesWindowController: NSWindowController, NSWindowDelegate {
    static let shared = PreferencesWindowController()

    private let model = PreferencesModel()

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 660, height: 574),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false
        )
        window.title = L("NodeBar 偏好设置")
        window.contentMinSize = NSSize(width: 620, height: 500)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.contentViewController = NSHostingController(rootView: PreferencesView(model: model))
        window.setContentSize(NSSize(width: 660, height: 574))
        window.center()
        window.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(refreshLanguage),
                                               name: AppLanguage.didChange, object: nil)
    }

    @objc private func refreshLanguage() {
        window?.title = L("NodeBar 偏好设置")
        model.objectWillChange.send()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// 菜单栏程序没有 Dock 图标，打开窗口时临时切成普通应用，否则窗口可能跑到其它应用后面、⌘Tab 也找不到。
    func show(tab: PreferencesTab? = nil) {
        if let tab { model.objectWillChange.send(); PreferencesView.requestedTab = tab }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard model.isDirty else { return true }
        let alert = NSAlert()
        alert.messageText = L("要保存对设置的修改吗？")
        alert.informativeText = L("不保存的话，这次的修改会丢失。")
        alert.addButton(withTitle: L("保存"))
        alert.addButton(withTitle: L("取消"))
        alert.addButton(withTitle: L("不保存"))
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            guard model.validationErrors.isEmpty else { return false }
            model.save()
            return true
        case .alertThirdButtonReturn:
            model.revert()
            return true
        default:
            return false
        }
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}

// MARK: - 视图

enum PreferencesTab: Hashable {
    case machines, link, notify, paths
}

struct PreferencesView: View {
    @ObservedObject var model: PreferencesModel
    @State private var tab: PreferencesTab = .machines
    static var requestedTab: PreferencesTab?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Picker(L("语言"), selection: $model.language) {
                    ForEach(AppLanguage.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .fixedSize()
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            if !model.issues.isEmpty { issuesBanner }
            TabView(selection: $tab) {
                MachinesPane(model: model)
                    .tabItem { Label(L("GPU 机器"), systemImage: "cpu") }
                    .tag(PreferencesTab.machines)
                LinkPane(settings: $model.draft)
                    .tabItem { Label(L("链路与采样"), systemImage: "point.3.connected.trianglepath.dotted") }
                    .tag(PreferencesTab.link)
                NotifyPane(settings: $model.draft)
                    .tabItem { Label(L("通知与归档"), systemImage: "bell") }
                    .tag(PreferencesTab.notify)
                PathsPane(settings: $model.draft)
                    .tabItem { Label(L("程序位置"), systemImage: "folder") }
                    .tag(PreferencesTab.paths)
            }
            .id(AppLanguage.current)
            .padding([.horizontal, .top], 12)
            Divider().padding(.top, 8)
            footer
        }
        .environment(\.locale, Locale(identifier: AppLanguage.current.rawValue))
        .onAppear {
            if let requested = PreferencesView.requestedTab { tab = requested; PreferencesView.requestedTab = nil }
        }
    }

    private var issuesBanner: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(L("设置文件里有 %@ 处问题，相关项已按默认值处理", model.issues.count), systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .font(.callout.weight(.semibold))
            ForEach(Array(model.issues.prefix(3).enumerated()), id: \.offset) { _, issue in
                Text(issue.text).font(.caption).foregroundStyle(.secondary)
            }
            Text(L("在这里保存一次，会写出一份干净的设置文件。")).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.orange.opacity(0.1))
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Menu {
                Button(L("用文本编辑打开设置文件")) { Settings.openInTextEditor() }
                Button(L("在 Finder 中显示")) { Settings.revealInFinder() }
                Divider()
                Button(L("恢复本页以外的全部默认值（保留机器）")) { model.restoreDefaults() }
            } label: {
                Label(L("更多"), systemImage: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            if let error = model.validationErrors.first {
                Label(error, systemImage: "xmark.octagon.fill")
                    .foregroundStyle(.red)
                    .font(.caption)
                    .lineLimit(2)
            } else if model.isDirty {
                Text(L("有未保存的修改")).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button(L("还原")) { model.revert() }
                .disabled(!model.isDirty)
            Button(L("保存")) { model.save() }
                .keyboardShortcut("s", modifiers: .command)
                .buttonStyle(.borderedProminent)
                .disabled(!model.isDirty || !model.validationErrors.isEmpty)
        }
        .padding(12)
    }
}

// MARK: GPU 机器

private struct MachinesPane: View {
    @ObservedObject var model: PreferencesModel

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $model.selectedHost) {
                    ForEach(model.draft.configuredHosts) { host in
                        HStack(spacing: 6) {
                            Circle()
                                .fill(host.enabled ? Color.green : Color.secondary.opacity(0.4))
                                .frame(width: 7, height: 7)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(host.label.isEmpty ? L("未命名") : host.label)
                                Text(host.ssh.isEmpty ? L("未填写 SSH 目标") : host.ssh)
                                    .font(.caption)
                                    .foregroundStyle(host.ssh.isEmpty ? Color.red : Color.secondary)
                            }
                        }
                        .tag(host.id)
                    }
                }
                .listStyle(.bordered(alternatesRowBackgrounds: false))
                HStack(spacing: 0) {
                    Button { model.addHost() } label: { Image(systemName: "plus").frame(width: 24, height: 20) }
                        .help(L("添加机器"))
                    Button { model.removeSelectedHost() } label: { Image(systemName: "minus").frame(width: 24, height: 20) }
                        .disabled(model.selectedHost == nil)
                        .help(L("删除选中的机器"))
                    Spacer()
                    Button { model.moveSelectedHost(by: -1) } label: { Image(systemName: "chevron.up").frame(width: 22, height: 20) }
                        .help(L("上移（菜单栏里的顺序）"))
                    Button { model.moveSelectedHost(by: 1) } label: { Image(systemName: "chevron.down").frame(width: 22, height: 20) }
                        .help(L("下移"))
                }
                .buttonStyle(.borderless)
                .padding(.vertical, 4)
            }
            .frame(width: 180)

            Divider().padding(.horizontal, 12)

            if let index = model.draft.configuredHosts.firstIndex(where: { $0.id == model.selectedHost }) {
                HostEditor(host: $model.draft.configuredHosts[index])
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "cpu").font(.largeTitle).foregroundStyle(.secondary)
                    Text(model.draft.configuredHosts.isEmpty ? L("还没有要监控的机器") : L("在左侧选择一台机器"))
                        .foregroundStyle(.secondary)
                    if model.draft.configuredHosts.isEmpty {
                        Button(L("添加机器")) { model.addHost() }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(12)
    }
}

private struct HostEditor: View {
    @Binding var host: GPUHost

    var body: some View {
        Form {
            Section {
                TextField(L("显示名"), text: $host.label, prompt: Text(L("例如 A")))
                TextField(L("SSH 目标"), text: $host.ssh, prompt: Text(L("~/.ssh/config 里的别名，或 用户@地址")))
                Toggle(L("启用监控"), isOn: $host.enabled)
            } footer: {
                Text(L("显示名会出现在菜单栏上，越短越好。SSH 目标需要能免密登录。"))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section(L("单卡判定阈值")) {
                NumberRow(title: L("忙碌利用率"), unit: "%", range: 0...100, step: 5, value: optional($host.busy, 30),
                          hint: L("利用率 ≥ 这个值 → 运行中"))
                NumberRow(title: L("空闲利用率"), unit: "%", range: 0...100, step: 5, value: optional($host.idle, 10),
                          hint: L("利用率 ≤ 这个值 → 才可能判为空闲"))
                NumberRow(title: L("忙碌显存"), unit: "GB", range: 0...200, step: 0.5, value: optional($host.vramBusyGb, 3),
                          hint: L("显存 ≥ 这个值 → 运行中（比利用率更可靠）"))
                NumberRow(title: L("空闲显存"), unit: "GB", range: 0...200, step: 0.5, value: optional($host.vramIdleGb, 2),
                          hint: L("填比机器平时的基础占用略高一点"))
            }

            Section(L("高级")) {
                TextField("nvidia-smi", text: Binding(
                    get: { host.nvidiaSmi ?? "nvidia-smi" },
                    set: { host.nvidiaSmi = $0.trimmingCharacters(in: .whitespaces).isEmpty || $0 == "nvidia-smi" ? nil : $0 }
                ))
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private func optional(_ binding: Binding<Double?>, _ fallback: Double) -> Binding<Double> {
        Binding(get: { binding.wrappedValue ?? fallback }, set: { binding.wrappedValue = $0 })
    }
}

/// 数字输入 + 步进器 + 单位 + 一行说明。
private struct NumberRow: View {
    let title: String
    let unit: String
    let range: ClosedRange<Double>
    let step: Double
    @Binding var value: Double
    var hint: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                TextField("", value: Binding(
                    get: { value },
                    set: { value = min(range.upperBound, max(range.lowerBound, $0)) }
                ), format: .number.precision(.fractionLength(0...1)))
                    .multilineTextAlignment(.trailing)
                    .frame(width: 64)
                    .textFieldStyle(.roundedBorder)
                Text(unit).foregroundStyle(.secondary).frame(width: 28, alignment: .leading)
                Stepper("", value: $value, in: range, step: step).labelsHidden()
            }
            if let hint { Text(hint).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

// MARK: 链路与采样

private struct LinkPane: View {
    @Binding var settings: AppSettings

    var body: some View {
        Form {
            Section {
                NumberRow(title: L("检查间隔"), unit: L("秒"), range: 1...600, step: 1, value: $settings.pollInterval,
                          hint: L("读一次本机 Tailscale / RustDesk 状态，不发任何网络包"))
                NumberRow(title: L("直连复核间隔"), unit: L("秒"), range: 2...3600, step: 1, value: $settings.directRecheck,
                          hint: L("连接活跃时用 tailscale ping 复核链路的间隔"))
                NumberRow(title: L("中转复核间隔"), unit: L("秒"), range: 2...3600, step: 5, value: $settings.relayRecheck)
                NumberRow(title: L("活跃流量阈值"), unit: "KB", range: 0...100_000, step: 1, value: Binding(
                    get: { settings.activityThreshold / 1024 },
                    set: { settings.activityThreshold = $0 * 1024 }
                ), hint: L("一个检查间隔内流量超过它，才算正在使用这台机器"))
            } header: { Text(L("链路检测")) }

            Section {
                IntRow(title: L("直连端口"), range: 1...65535, value: $settings.rustDeskDirectPort)
                IntRow(title: L("中继端口（hbbr）"), range: 1...65535, value: $settings.rustDeskRelayPort)
            } header: { Text("RustDesk") } footer: {
                Text(L("改过 RustDesk 服务器端口才需要动。")).font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle(L("启用 GPU 后台监控"), isOn: $settings.gpuMonitoring)
                Toggle(isOn: $settings.gpuKeepAlive) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("保持连接（推荐）"))
                        Text(L("每台机器复用一条 SSH 连接采集 GPU 和进程信息。关闭后每次采样都要重新连接。"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                NumberRow(title: L("采样间隔"), unit: L("秒"), range: 5...3600, step: 5, value: $settings.gpuInterval)
                NumberRow(title: L("空闲采样间隔"), unit: L("秒"), range: 5...7200, step: 10, value: $settings.gpuIdleInterval,
                          hint: L("所有机器持续空闲后改用这个更长的间隔，有机器开跑立即恢复"))
                IntRow(title: L("降频前连续空闲次数"), range: 1...1000, value: $settings.idleStreakLimit)
                NumberRow(title: L("SSH 超时"), unit: L("秒"), range: 2...120, step: 1, value: $settings.sshTimeout,
                          hint: L("连不上会自动重试一次，再不行才判为离线"))
            } header: { Text(L("GPU 采样")) }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

private struct IntRow: View {
    let title: String
    let range: ClosedRange<Int>
    @Binding var value: Int

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            TextField("", value: Binding(
                get: { value },
                set: { value = min(range.upperBound, max(range.lowerBound, $0)) }
            ), format: .number.grouping(.never))
                .multilineTextAlignment(.trailing)
                .frame(width: 80)
                .textFieldStyle(.roundedBorder)
            Stepper("", value: $value, in: range).labelsHidden()
        }
    }
}

// MARK: 通知

private struct NotifyPane: View {
    @Binding var settings: AppSettings

    var body: some View {
        Form {
            Section {
                toggle(L("实验结束"), L("机器从运行中变为空闲时提醒，附带本轮运行时长"), $settings.notifyExperimentDone)
                toggle(L("机器离线 / 恢复"), L("连续两轮连不上才提醒，一次网络抖动不会打扰你"), $settings.notifyHostOffline)
                toggle(L("链路从直连掉到中转"), L("正在使用的连接改走中转时提醒（中转通常更卡）"), $settings.notifyRelay)
            }

            Section {
                Toggle(L("实验结束自动归档"), isOn: $settings.archiveEnabled)
                if settings.archiveEnabled {
                    PathRow(title: L("归档目录"), path: $settings.archiveDirectory, chooseDirectory: true)
                }
            } header: { Text(L("实验记录")) } footer: {
                Text(L("连续三帧空闲后生成 Markdown 笔记，包含主机显示名和进程短名。可选择 Obsidian 文件夹，关闭通知仍会归档。"))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Button(L("发送一条测试通知")) {
                        Notifier.post(title: L("NodeBar 测试通知"), body: L("能看到这条，说明提醒可以正常送达。"))
                    }
                    Button(L("打开系统通知设置")) {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
                if !Notifier.available {
                    Text(L("当前不是以 .app 方式运行，通知只会打印到终端。")).font(.caption).foregroundStyle(.secondary)
                }
            } footer: {
                Text(L("收不到的话，到「系统设置 → 通知」里允许 NodeBar。")).font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private func toggle(_ title: String, _ detail: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: 程序位置

private struct PathsPane: View {
    @Binding var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Picker(L("Tailscale 命令"), selection: Binding(
                    get: { settings.tailscaleCLI == nil },
                    set: { settings.tailscaleCLI = $0 ? nil : (settings.tailscaleCLI ?? Tailscale.candidates.first) }
                )) {
                    Text(L("自动查找")).tag(true)
                    Text(L("指定路径")).tag(false)
                }
                if settings.tailscaleCLI != nil {
                    PathRow(title: L("路径"), path: Binding(
                        get: { settings.tailscaleCLI ?? "" },
                        set: { settings.tailscaleCLI = $0 }
                    ), chooseDirectory: false, mustBeExecutable: true)
                }
                PathRow(title: L("Tailscale 应用"), path: $settings.tailscaleApp, chooseDirectory: false, allowsPackages: true)
            } header: { Text("Tailscale") }

            Section {
                PathRow(title: L("RustDesk 应用"), path: $settings.rustDeskApp, chooseDirectory: false, allowsPackages: true)
                PathRow(title: L("RustDesk 配置目录"), path: $settings.rustDeskConfigDir, chooseDirectory: true)
            } header: { Text("RustDesk") } footer: {
                Text(L("应用位置也用来识别 RustDesk 进程，装在别处时必须改这里。")).font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Picker(L("用哪个终端打开"), selection: $settings.sshTerminal) {
                    ForEach(SSHTerminal.allCases, id: \.self) { Text($0 == .terminal ? L("终端.app") : "kitty").tag($0) }
                }
                if settings.sshTerminal == .kitty {
                    PathRow(title: L("kitty 应用"), path: $settings.kittyApp, chooseDirectory: false, allowsPackages: true)
                }
            } header: { Text(L("SSH 登录")) } footer: {
                Text(L("菜单里「SSH 登录」打开的终端。kitty 的多个登录窗口会共用同一个 kitty 进程。"))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                PathRow(title: L("ssh 命令"), path: $settings.sshPath, chooseDirectory: false, mustBeExecutable: true)
                TextField(L("命令搜索路径"), text: $settings.searchPath)
            } header: { Text(L("其它")) } footer: {
                Text(L("从菜单栏启动的程序拿不到终端里的 PATH，这里列出查找外部命令的目录，用英文冒号分隔。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

/// 路径输入框 + 「选择…」按钮 + 存在性提示。
private struct PathRow: View {
    let title: String
    @Binding var path: String
    let chooseDirectory: Bool
    var allowsPackages = false
    var mustBeExecutable = false

    private var expanded: String { NSString(string: path).expandingTildeInPath }

    private var problem: String? {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: expanded, isDirectory: &isDirectory) else { return L("找不到这个位置") }
        if mustBeExecutable, !fm.isExecutableFile(atPath: expanded) { return L("不是可执行文件") }
        if chooseDirectory, !isDirectory.boolValue { return L("不是文件夹") }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                TextField(title, text: $path)
                Button(L("选择…")) { choose() }
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = chooseDirectory || allowsPackages
        panel.canChooseFiles = !chooseDirectory
        panel.treatsFilePackagesAsDirectories = !allowsPackages
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: (expanded as NSString).deletingLastPathComponent)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // 用户目录下的路径写成 ~ 形式，文件里更好读。
        let home = NSHomeDirectory()
        path = url.path.hasPrefix(home) ? "~" + url.path.dropFirst(home.count) : url.path
    }
}
