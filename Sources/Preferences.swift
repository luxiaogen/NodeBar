import AppKit
import SwiftUI

// MARK: - 偏好设置窗口
//
// 界面语言、常规选项、节点选择和自动探测即时保存。其他设置来自设置文件，窗口读取 `Settings.current` 编辑一份草稿，
// 点「保存」后用 `Settings.save` 整体重写文件，热重载链路与手改文件完全相同。
// 文件被外部修改时，窗口里若没有未保存的改动会自动跟上。

private extension GPUHost {
    var invalidUtilizationRange: Bool { idleThreshold > busyThreshold }
    var invalidMemoryRange: Bool { vramIdleThreshold > vramBusyThreshold }
}

final class PreferencesModel: ObservableObject {
    @Published var tab: PreferencesTab = .general
    @Published private(set) var peers: [TailPeer] = []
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
        if let app = NSApp?.delegate as? AppDelegate {
            app.$snapshot.map(\.peers)
                .removeDuplicates { a, b in
                    a.elementsEqual(b) { $0.ip4 == $1.ip4 && $0.shortName == $1.shortName }
                }
                .assign(to: &$peers)
        }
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
            if host.desktopNames.contains(where: { $0.isNewline || "#\"".contains($0) }) {
                errors.append(L("桌面进程请用逗号分隔，不要使用换行、井号或引号。"))
            }
            if host.invalidUtilizationRange { errors.append(L("请在「%@」的运行和空闲条件中调低空闲利用率，不能高于运行时的利用率。", name)) }
            if host.invalidMemoryRange { errors.append(L("请在「%@」的运行和空闲条件中调低空闲显存，不能高于运行时的显存。", name)) }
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

    func openGPUSetup() {
        guard draft.gpuMonitoring else { tab = .link; return }
        if draft.configuredHosts.isEmpty { addHost() }
        tab = .machines
    }

    // 切页或还原后，SwiftUI 可能仍会读取正在消失的编辑器。按身份绑定，避免持有过期下标。
    func binding(for host: GPUHost) -> Binding<GPUHost> {
        Binding(get: {
            self.draft.configuredHosts.first { $0.id == host.id } ?? host
        }, set: { edited in
            guard let index = self.draft.configuredHosts.firstIndex(where: { $0.id == host.id }) else { return }
            self.draft.configuredHosts[index] = edited
        })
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
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 570),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered, defer: false
        )
        window.title = L("NodeBar 偏好设置")
        window.contentMinSize = NSSize(width: 720, height: 500)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.contentViewController = NSHostingController(rootView: PreferencesView(model: model))
        window.setContentSize(NSSize(width: 760, height: 570))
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
        if let tab { model.tab = tab }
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
    case general, machines, link, notify, paths, guide
}

struct PreferencesView: View {
    @ObservedObject var model: PreferencesModel

    var body: some View {
        VStack(spacing: 0) {
            if !model.issues.isEmpty { issuesBanner }
            TabView(selection: $model.tab) {
                GeneralPane()
                    .tabItem { Label(L("常规"), systemImage: "gearshape") }
                    .tag(PreferencesTab.general)
                MachinesPane(model: model)
                    .tabItem { Label(L("GPU 机器"), systemImage: "cpu") }
                    .tag(PreferencesTab.machines)
                LinkPane(settings: $model.draft, peers: model.peers)
                    .tabItem { Label(L("监控设置"), systemImage: "point.3.connected.trianglepath.dotted") }
                    .tag(PreferencesTab.link)
                NotifyPane(settings: $model.draft)
                    .tabItem { Label(L("通知与归档"), systemImage: "bell") }
                    .tag(PreferencesTab.notify)
                PathsPane(settings: $model.draft)
                    .tabItem { Label(L("程序位置"), systemImage: "folder") }
                    .tag(PreferencesTab.paths)
                GuidePane(model: model)
                    .tabItem { Label(L("上手指南"), systemImage: "book") }
                    .tag(PreferencesTab.guide)
            }
            .id(AppLanguage.current)
            Divider()
            footer
        }
        .environment(\.locale, Locale(identifier: AppLanguage.current.rawValue))
    }

    private var issuesBanner: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(L("设置文件里有 %@ 处问题，相关项已按默认值处理", model.issues.count), systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.primary, .orange)
                .font(.callout.weight(.semibold))
            ForEach(Array(model.issues.prefix(3).enumerated()), id: \.offset) { _, issue in
                Text(issue.text).preferenceNote()
            }
            Text(L("在这里保存一次，会写出一份干净的设置文件。")).preferenceNote()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.orange.opacity(0.1))
    }

    private var footer: some View {
        let error = model.validationErrors.first
        let dirty = model.isDirty
        return VStack(alignment: .leading, spacing: 8) {
            if let error {
                Label(error, systemImage: "exclamationmark.circle.fill")
                    .foregroundStyle(.primary, .red)
                    .font(.callout.weight(.medium))
                    .lineLimit(2)
                    .help(error)
            }
            HStack(spacing: 12) {
                HStack(spacing: 4) {
                    Image(systemName: "globe").accessibilityHidden(true)
                    Picker(L("语言"), selection: $model.language) {
                        ForEach(AppLanguage.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 142)
                }
                .help(L("界面语言立即生效"))
                Menu {
                    Button(L("用文本编辑打开设置文件")) { Settings.openInTextEditor() }
                    Button(L("在 Finder 中显示")) { Settings.revealInFinder() }
                    Divider()
                    Button(L("恢复默认设置（保留机器）")) { model.restoreDefaults() }
                } label: {
                    Label(L("更多"), systemImage: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                Spacer()
                if dirty && error == nil {
                    Text(L("有未保存的修改")).preferenceNote()
                }
                Button(L("还原")) { model.revert() }
                    .disabled(!dirty)
                Button(L("保存")) { model.save() }
                    .keyboardShortcut("s", modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(!dirty || error != nil)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
}

extension Text {
    func preferenceNote() -> some View {
        font(.callout).foregroundStyle(.primary.opacity(0.76)).lineSpacing(2)
    }
}

struct PaneHeading: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(.primary)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: GPU 机器

private struct MachinesPane: View {
    @ObservedObject var model: PreferencesModel

    var body: some View {
        let hosts = model.draft.configuredHosts
        let index = hosts.firstIndex { $0.id == model.selectedHost }
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack {
                    Text(L("主机")).font(.headline)
                    Spacer()
                    Text(String(hosts.count)).monospacedDigit().foregroundStyle(.primary.opacity(0.72))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                List(selection: $model.selectedHost) {
                    ForEach(hosts) { host in
                        let status = host.enabled ? L("已启用监控") : L("已停用监控")
                        HStack(spacing: 10) {
                            Image(systemName: host.enabled ? "desktopcomputer" : "pause.circle")
                                .font(.title3)
                                .frame(width: 22)
                                .accessibilityLabel(status)
                                .help(status)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(host.label.isEmpty ? L("未命名") : host.label)
                                    .fontWeight(.medium)
                                Text(host.ssh.isEmpty ? L("未填写 SSH 目标") : host.ssh)
                                    .font(.system(.callout, design: .monospaced))
                                    .foregroundStyle(.primary.opacity(0.72))
                            }
                            .lineLimit(1)
                            .truncationMode(.middle)
                        }
                        .padding(.vertical, 6)
                        .listRowSeparator(.hidden)
                        .tag(host.id)
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                Divider()
                HStack(spacing: 4) {
                    hostButton("plus", L("添加机器")) { model.addHost() }
                    hostButton("minus", L("删除选中的机器")) { model.removeSelectedHost() }
                        .disabled(index == nil)
                    Spacer()
                    hostButton("chevron.up", L("上移（菜单栏里的顺序）")) { model.moveSelectedHost(by: -1) }
                        .disabled(index == nil || index == hosts.indices.first)
                    hostButton("chevron.down", L("下移")) { model.moveSelectedHost(by: 1) }
                        .disabled(index == nil || index == hosts.indices.last)
                }
                .buttonStyle(.borderless)
                .padding(8)
            }
            .frame(width: 184)
            .background(.quaternary.opacity(0.45))
            Divider()

            if let index {
                HostEditor(host: model.binding(for: hosts[index]),
                           taken: SSHAliases.taken(in: hosts, except: hosts[index].id))
                    .id(hosts[index].id)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "desktopcomputer").font(.largeTitle).foregroundStyle(.primary.opacity(0.72))
                    Text(hosts.isEmpty ? L("还没有要监控的机器") : L("在左侧选择一台机器"))
                        .font(.headline)
                    if hosts.isEmpty {
                        Button(L("添加机器")) { model.addHost() }.buttonStyle(.borderedProminent)
                        Button(L("上手指南")) { model.tab = .guide }.buttonStyle(.link)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func hostButton(_ icon: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).frame(width: 28, height: 24) }
            .accessibilityLabel(title)
            .help(title)
    }
}

private struct HostEditor: View {
    @Binding var host: GPUHost
    let taken: Set<String>
    @State private var editingRules = false
    @State private var calibrating = false
    @State private var advanced = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    PaneHeading(title: L("主机连接"))
                    Spacer()
                    Toggle(L("启用监控"), isOn: $host.enabled).toggleStyle(.switch)
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L("显示名"))
                            TextField(L("显示名"), text: $host.label, prompt: Text(L("例如 A")))
                                .help(host.label)
                        }
                        .frame(width: 118)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L("SSH 目标"))
                            SSHTargetField(host: $host, taken: taken)
                        }
                    }
                    .labelsHidden()
                    .zIndex(1)
                    Text(L("选择 SSH 别名或输入 user@host。请确保登录时无需输入密码。"))
                        .preferenceNote()
                }
                .zIndex(1)
                Divider()
                PaneHeading(title: L("如何判断实验状态"))
                Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 10) {
                    GridRow {
                        Text(L("运行中")).fontWeight(.medium)
                        Text(L("发现计算进程，或利用率达到 %@%%，或扣除桌面后显存达到 %@ GB。",
                               host.busyThreshold.formatted(), (host.vramBusyThreshold / 1024).formatted()))
                    }
                    GridRow {
                        Text(L("实验结束")).fontWeight(.medium)
                        Text(L("连续 3 次确认进程已释放 GPU。无计算进程时，利用率 ≤ %@%% 且扣除桌面后显存 ≤ %@ GB 视为空闲。",
                               host.idleThreshold.formatted(), (host.vramIdleThreshold / 1024).formatted()))
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(L("校准桌面显存…")) { calibrating = true }
                        .disabled(host.ssh.isEmpty || host.ssh.hasPrefix("-") || !host.enabled)
                    if host.previousBaselines != nil {
                        Button(L("撤销上次校准")) { host.undoCalibration() }
                    }
                }
                .sheet(isPresented: $calibrating) { CalibrationSheet(host: $host) }
                DisclosureGroup(L("调整运行和空闲条件"), isExpanded: $editingRules) {
                    thresholds.padding(.top, 8)
                    HStack {
                        Text(L("桌面进程"))
                        Spacer()
                        Button(L("恢复默认名单")) { host.desktopNames = GPUHost.defaultDesktopNames }
                    }
                    TextField(L("桌面进程"), text: $host.desktopNames, axis: .vertical).lineLimit(2...5)
                    Text(L("按程序名匹配，用逗号分隔。只扣除名单内的图形和混合进程，纯计算进程始终计入。")).preferenceNote()
                }
                DisclosureGroup(L("高级设置"), isExpanded: $advanced) {
                    HStack {
                        Text(L("读取 GPU 的命令"))
                        TextField("nvidia-smi", text: Binding(
                            get: { host.nvidiaSmi ?? "nvidia-smi" },
                            set: { host.nvidiaSmi = $0.trimmingCharacters(in: .whitespaces).isEmpty || $0 == "nvidia-smi" ? nil : $0 }
                        ))
                        .font(.system(.body, design: .monospaced))
                    }
                    .padding(.top, 6)
                    Text(L("只有远程机器找不到 nvidia-smi 时，才需要填写它的完整路径。")).preferenceNote()
                }
            }
            .textFieldStyle(.roundedBorder)
            .frame(maxWidth: 620)
            .padding(20)
        }
        .onAppear {
            editingRules = host.invalidUtilizationRange || host.invalidMemoryRange
            advanced = host.nvidiaSmiCommand != "nvidia-smi"
        }
    }

    private var thresholds: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
            GridRow {
                Text(L("状态")).frame(width: 118, alignment: .leading)
                metric(L("利用率"), invalid: host.invalidUtilizationRange)
                metric(L("显存"), invalid: host.invalidMemoryRange)
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(.primary.opacity(0.72))
            Divider().gridCellUnsizedAxes(.horizontal)
            GridRow {
                Text(L("运行中"))
                NumberField(title: L("忙碌利用率"), unit: "%", range: 0...100, step: 5,
                            value: optional($host.busy, host.busyThreshold), relation: "≥")
                NumberField(title: L("忙碌显存"), unit: "GB", range: 0...200, step: 0.5,
                            value: optional($host.vramBusyGb, host.vramBusyThreshold / 1024), relation: "≥")
            }
            GridRow {
                Text(L("空闲"))
                NumberField(title: L("空闲利用率"), unit: "%", range: 0...100, step: 5,
                            value: optional($host.idle, host.idleThreshold), relation: "≤")
                NumberField(title: L("空闲显存"), unit: "GB", range: 0...200, step: 0.5,
                            value: optional($host.vramIdleGb, host.vramIdleThreshold / 1024), relation: "≤")
            }
        }
    }

    private func metric(_ title: String, invalid: Bool) -> some View {
        HStack(spacing: 4) {
            if invalid {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(.red)
                    .accessibilityLabel(L("空闲阈值过高"))
            }
            Text(title)
        }
        .padding(.leading, 20)
        .frame(minWidth: 148, maxWidth: 210, alignment: .leading)
    }

    private func optional(_ binding: Binding<Double?>, _ fallback: Double) -> Binding<Double> {
        Binding(get: { binding.wrappedValue ?? fallback }, set: { binding.wrappedValue = $0 })
    }
}

private struct NumberField: View {
    let title: String
    let unit: String
    let range: ClosedRange<Double>
    let step: Double
    @Binding var value: Double
    var width: CGFloat = 54
    var relation: String?

    var body: some View {
        HStack(spacing: 6) {
            if let relation { Text(relation).frame(width: 14) }
            TextField(title, value: Binding(
                get: { value },
                set: { value = min(range.upperBound, max(range.lowerBound, $0)) }
            ), format: .number.grouping(.never).precision(.fractionLength(0...1)))
                .labelsHidden()
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .frame(width: width)
                .textFieldStyle(.roundedBorder)
            Text(unit).foregroundStyle(.primary.opacity(0.72)).frame(width: 24, alignment: .leading)
            Stepper(title, value: $value, in: range, step: step).labelsHidden()
        }
        .fixedSize()
    }
}

private struct NumberRow: View {
    let title: String
    let unit: String
    let range: ClosedRange<Double>
    let step: Double
    @Binding var value: Double
    var hint: String? = nil

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                if let hint { Text(hint).preferenceNote() }
            }
            Spacer()
            NumberField(title: title, unit: unit, range: range, step: step, value: $value, width: 78)
        }
    }
}

// MARK: 常规

private struct GeneralPane: View {
    @AppStorage("showGPU") private var showGPU = true
    @AppStorage("compact") private var compact = false
    @AppStorage("showLatency") private var showLatency = false
    @AppStorage("iconOnly") private var iconOnly = false
    @AppStorage("ringMetric") private var metric = RingMetric.utilization
    @State private var launchAtLogin = false

    private var app: AppDelegate? { NSApp.delegate as? AppDelegate }

    var body: some View {
        Form {
            Section {
                Toggle(L("登录时自动启动"), isOn: Binding(get: { launchAtLogin }, set: { enabled in
                    guard let app else { return }
                    if enabled != app.launchAtLoginEnabled { app.toggleLaunchAtLogin() }
                    launchAtLogin = app.launchAtLoginEnabled
                }))
            } header: { PaneHeading(title: L("启动")) }
            Section {
                Toggle(L("显示 GPU"), isOn: $showGPU)
                    .disabled(iconOnly)
                Toggle(L("显示主机标签"), isOn: Binding(get: { !compact }, set: { compact = !$0 }))
                    .disabled(iconOnly || !showGPU)
                Toggle(L("在菜单栏显示链路延迟"), isOn: $showLatency)
                    .disabled(iconOnly)
                Toggle(L("仅显示链路图标"), isOn: $iconOnly)
                Picker(L("进度条显示"), selection: $metric) {
                    Text(L("GPU 利用率")).tag(RingMetric.utilization)
                    Text(L("显存占用")).tag(RingMetric.memory)
                }
                .disabled(iconOnly || !showGPU)
            } header: { PaneHeading(title: L("菜单栏显示")) } footer: {
                Text(L("显示选项立即生效。单台机器自动隐藏标签。隐藏 GPU 读数不会停止后台采样。")).preferenceNote()
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .onAppear { launchAtLogin = app?.launchAtLoginEnabled ?? false }
        .onChange(of: [showGPU, compact, showLatency, iconOnly]) { _ in app?.refreshUI() }
        .onChange(of: metric) { _ in app?.refreshUI() }
    }
}

private func detailRows<Content: View>(@ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 12, content: content)
        .padding(.leading, 14)
        .padding(.vertical, 8)
}

// MARK: 监控设置

private struct LinkPane: View {
    @Binding var settings: AppSettings
    let peers: [TailPeer]
    @AppStorage("pinnedPeer") private var pinned = ""
    @AppStorage("autoProbe") private var autoProbe = true

    var body: some View {
        Form {
            Section {
                Picker(L("监控设备"), selection: $pinned) {
                    Text(L("自动跟随正在使用的设备")).tag("")
                    if !pinned.isEmpty && !peers.contains(where: { $0.ip4 == pinned }) {
                        Text(L("%@（当前不可用）", pinned)).tag(pinned)
                    }
                    ForEach(peers, id: \.ip4) { peer in
                        Text(verbatim: "\(RustDesk.peerInfo(for: peer.ip4).alias ?? peer.shortName)  (\(peer.ip4))").tag(peer.ip4)
                    }
                }
                .onChange(of: pinned) { (NSApp.delegate as? AppDelegate)?.pinnedPeerIP = $0 }
                Toggle(L("自动检测直连或中转"), isOn: $autoProbe)
                    .onChange(of: autoProbe) { (NSApp.delegate as? AppDelegate)?.autoProbeEnabled = $0 }
            } header: { PaneHeading(title: L("远程连接")) } footer: {
                Text(L("这两项立即生效。关闭自动检测后，可在菜单中点「立即刷新」。")).preferenceNote()
            }
            Section {
                Toggle(L("启用 GPU 后台监控"), isOn: $settings.gpuMonitoring)
                if settings.gpuMonitoring {
                    NumberRow(title: L("刷新间隔"), unit: L("秒"), range: 5...3600, step: 5, value: $settings.gpuInterval)
                }
            } header: { PaneHeading(title: L("GPU 监控")) } footer: {
                Text(L("保存后生效。关闭监控会停止读取 GPU，也会暂停实验结束提醒和自动归档。")).preferenceNote()
            }

            Section {
                DisclosureGroup(L("网络检测与 RustDesk 端口")) {
                    detailRows {
                        NumberRow(title: L("本机状态检查间隔"), unit: L("秒"), range: 1...600, step: 1, value: $settings.pollInterval,
                                  hint: L("只查看本机的 Tailscale 和 RustDesk 状态，不联系远程设备。"))
                        NumberRow(title: L("直连时的检查间隔"), unit: L("秒"), range: 2...3600, step: 1, value: $settings.directRecheck,
                                  hint: L("需要确认连接方式时，才向远程设备发送请求。"))
                        NumberRow(title: L("中转时的检查间隔"), unit: L("秒"), range: 2...3600, step: 5, value: $settings.relayRecheck)
                        NumberRow(title: L("判断设备正在使用的流量下限"), unit: "KB", range: 0...100_000, step: 1, value: Binding(
                            get: { settings.activityThreshold / 1024 },
                            set: { settings.activityThreshold = $0 * 1024 }
                        ), hint: L("两次检查之间收发的数据超过此值，就认为设备正在使用。"))
                        Divider()
                        PaneHeading(title: L("RustDesk 端口"))
                        IntRow(title: L("直连端口"), range: 1...65535, value: $settings.rustDeskDirectPort)
                        IntRow(title: L("中继端口（hbbr）"), range: 1...65535, value: $settings.rustDeskRelayPort)
                        Text(L("仅在 RustDesk 使用自定义端口时修改。")).preferenceNote()
                    }
                }
                DisclosureGroup(L("GPU 空闲刷新与 SSH 连接")) {
                    detailRows {
                        NumberRow(title: L("空闲时的刷新间隔"), unit: L("秒"), range: 5...7200, step: 10, value: $settings.gpuIdleInterval,
                                  hint: L("所有可用机器持续空闲后使用此间隔。有任务运行时恢复正常刷新。"))
                        IntRow(title: L("空闲多久后切换（刷新周期数）"), range: 1...1000, value: $settings.idleStreakLimit)
                        Toggle(isOn: $settings.gpuKeepAlive) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(L("保持 SSH 连接"))
                                Text(L("关闭后，每次刷新都会重新连接。"))
                                    .preferenceNote()
                            }
                        }
                        NumberRow(title: L("等待 SSH 连接的最长时间"), unit: L("秒"), range: 2...120, step: 1, value: $settings.sshTimeout,
                                  hint: L("连接失败后重试一次，仍无法连接才标记为离线。"))
                    }
                }
            } header: { PaneHeading(title: L("高级设置")) }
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
            TextField(title, value: Binding(
                get: { value },
                set: { value = min(range.upperBound, max(range.lowerBound, $0)) }
            ), format: .number.grouping(.never))
                .labelsHidden()
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .frame(width: 80)
                .textFieldStyle(.roundedBorder)
            Stepper(title, value: $value, in: range).labelsHidden()
        }
    }
}

// MARK: 通知

private struct NotifyPane: View {
    @Binding var settings: AppSettings

    var body: some View {
        Form {
            Section {
                toggle(L("实验结束"), L("GPU 占用结束时提醒。使用启动脚本还可报告退出码和进度停滞。"), $settings.notifyExperimentDone)
                toggle(L("疑似停滞"), L("任务占用显存且所有相关 GPU 的利用率持续 15 分钟不超过 3% 时提醒。有进度记录时以进度为准。"), $settings.notifyLowUsage)
                toggle(L("机器离线或恢复连接"), L("连续两轮连接失败后提醒，恢复时再次通知。"), $settings.notifyHostOffline)
                toggle(L("直连转为中转"), L("仅在连接活跃时提醒。中转可能增加延迟。"), $settings.notifyRelay)
            } header: { PaneHeading(title: L("通知")) }

            Section {
                Toggle(L("实验结束自动归档"), isOn: $settings.archiveEnabled)
                if settings.archiveEnabled {
                    PathRow(title: L("归档目录"), path: $settings.archiveDirectory, chooseDirectory: true)
                }
            } header: { PaneHeading(title: L("实验记录")) } footer: {
                Text(L("确认任务结束后，将主机显示名和进程短名写入 Markdown 笔记。可选用 Obsidian 文件夹。关闭通知不影响归档。"))
                    .preferenceNote()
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
                    Text(L("当前不是以 .app 方式运行，通知只会打印到终端。")).preferenceNote()
                }
            } footer: {
                Text(L("若未收到通知，请在系统设置中允许 NodeBar 发送通知。")).preferenceNote()
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private func toggle(_ title: String, _ detail: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                Text(detail).preferenceNote()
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
                Picker(L("默认终端"), selection: $settings.sshTerminal) {
                    ForEach(SSHTerminal.allCases, id: \.self) { Text($0 == .terminal ? L("终端.app") : "kitty").tag($0) }
                }
                if settings.sshTerminal == .kitty {
                    PathRow(title: L("kitty 应用"), path: $settings.kittyApp, chooseDirectory: false, allowsPackages: true)
                }
            } header: { PaneHeading(title: L("SSH 登录")) } footer: {
                Text(L("从菜单登录远程机器时，会打开这个终端。"))
                    .preferenceNote()
            }

            Section {
                DisclosureGroup {
                    detailRows {
                        PathRow(title: L("Tailscale 应用"), path: $settings.tailscaleApp, chooseDirectory: false, allowsPackages: true)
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
                    }
                } label: {
                    appLocation("Tailscale", path: settings.resolvedTailscaleApp)
                }
                DisclosureGroup {
                    detailRows {
                        PathRow(title: L("RustDesk 应用"), path: $settings.rustDeskApp, chooseDirectory: false, allowsPackages: true)
                        PathRow(title: L("RustDesk 配置目录"), path: $settings.rustDeskConfigDir, chooseDirectory: true)
                    }
                } label: {
                    appLocation("RustDesk", path: settings.resolvedRustDeskApp)
                }
            } header: { PaneHeading(title: L("应用位置")) } footer: {
                Text(L("只需设置你用到的应用。找不到时，展开对应行选择安装位置。")).preferenceNote()
            }

            Section {
                DisclosureGroup {
                    detailRows {
                        PathRow(title: L("ssh 命令"), path: $settings.sshPath, chooseDirectory: false, mustBeExecutable: true)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L("命令搜索路径"))
                            TextField(L("命令搜索路径"), text: $settings.searchPath)
                                .labelsHidden()
                                .font(.system(.body, design: .monospaced))
                                .textFieldStyle(.roundedBorder)
                                .help(settings.searchPath)
                        }
                        Text(L("仅在需要指定 SSH 程序或找不到命令时修改。多个目录用英文冒号分隔。")).preferenceNote()
                    }
                } label: {
                    LabeledContent(L("SSH 命令与搜索路径"), value: sshSummary)
                }
            } header: { PaneHeading(title: L("高级设置")) }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private var sshSummary: String {
        guard FileManager.default.isExecutableFile(atPath: settings.resolvedSSHPath) else {
            return L("请检查 SSH 路径")
        }
        return settings.sshPath == AppSettings().sshPath ? L("系统 SSH") : L("自定义 SSH")
    }

    private func appLocation(_ name: String, path: String) -> some View {
        let found = Bundle(path: path)?.executableURL != nil
        return LabeledContent(name, value: found ? L("已找到应用") : L("未找到应用"))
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
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
            HStack {
                TextField(title, text: $path)
                    .labelsHidden()
                    .font(.system(.body, design: .monospaced))
                    .textFieldStyle(.roundedBorder)
                    .truncationMode(.middle)
                    .help(path)
                Button(L("选择…")) { choose() }
                    .accessibilityLabel(L("选择%@", title))
            }
            if let problem {
                Label {
                    Text(problem)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                .font(.callout)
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
