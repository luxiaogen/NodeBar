import AppKit
import Foundation

// MARK: - 设置模型

/// 程序的全部可调项。默认值即历史上的硬编码值，用户文件里缺项/写错时回落到这里。
struct AppSettings {
    // [程序位置]
    /// nil 表示「自动」：依次在常见位置查找。
    var tailscaleCLI: String?
    var tailscaleApp = "/Applications/Tailscale.app"
    var rustDeskApp = "/Applications/RustDesk.app"
    var rustDeskConfigDir = "~/Library/Preferences/com.carriez.RustDesk"
    var sshPath = "/usr/bin/ssh"
    /// 菜单「SSH 登录」用哪个终端打开。
    var sshTerminal = SSHTerminal.terminal
    var kittyApp = "/Applications/kitty.app"
    var searchPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

    // [链路检测]
    var pollInterval: TimeInterval = 2
    var directRecheck: TimeInterval = 8
    var relayRecheck: TimeInterval = 30
    /// 单次轮询的流量增量阈值（字节）。文件里以 KB 书写。
    var activityThreshold: Double = 4096
    var rustDeskDirectPort = 21118
    var rustDeskRelayPort = 21117

    // [GPU 监控]
    var gpuMonitoring = true
    var gpuInterval: TimeInterval = 30
    var gpuIdleInterval: TimeInterval = 120
    var idleStreakLimit = 6
    var sshTimeout: TimeInterval = 10
    /// 每台机器保持一条常驻连接持续采样（服务器开销最低）；关掉则每次采样新建连接。
    var gpuKeepAlive = true
    var archiveEnabled = false
    var archiveDirectory = ""

    // [通知]
    var notifyExperimentDone = true
    var notifyLowUsage = false
    var notifyHostOffline = true
    var notifyRelay = false

    // [机器：xxx]
    /// 文件里写着的全部机器（含已停用的），偏好设置窗口编辑、保存的就是它。
    var configuredHosts: [GPUHost] = []
    /// 实际参与监控的机器。
    var hosts: [GPUHost] { configuredHosts.filter { $0.enabled } }

    var resolvedRustDeskConfigDir: String { NSString(string: rustDeskConfigDir).expandingTildeInPath }
    var resolvedRustDeskApp: String { NSString(string: rustDeskApp).expandingTildeInPath }
    var resolvedTailscaleApp: String { NSString(string: tailscaleApp).expandingTildeInPath }
    var resolvedSSHPath: String { NSString(string: sshPath).expandingTildeInPath }
    var resolvedKittyApp: String { NSString(string: kittyApp).expandingTildeInPath }
}

/// 「SSH 登录」可选的终端程序。rawValue 即设置文件里的写法。
enum SSHTerminal: String, CaseIterable {
    case kitty = "kitty"
    case terminal = "终端"

    var displayName: String { self == .kitty ? "kitty" : L("终端") }

    static func parse(_ text: String) -> SSHTerminal? {
        switch Settings.normalize(text) {
        case "kitty", "kitty.app": return .kitty
        case "终端", "终端.app", "terminal", "terminal.app": return .terminal
        default: return nil
        }
    }
}

/// 设置文件的一处问题，带行号，便于用户直接定位。
struct SettingsIssue {
    var line: Int?
    let message: LocalizedMessage

    var text: String { line.map { L("第 %@ 行：%@", $0, message) } ?? message.description }
}

// MARK: - 设置存储

/// 设置文件：`~/Library/Application Support/NodeBar/设置.txt`。
///
/// 刻意不用 JSON / YAML：这是给人看、给人改的文件。格式只有三条规则——
/// `[分组]`、`名称 = 值`、`#` 开头为注释。解析尽量宽容（全角括号/冒号、
/// 数值后带单位、开关写「开/关/是/否」都认），出错的行回落默认值并在菜单里提示行号。
///
/// 线程模型：`current` 由锁保护，任何队列都可直接读；重载在主线程进行，
/// 完成后发 `Settings.didChange` 通知。
enum Settings {
    static let didChange = Notification.Name("NodeBarSettingsDidChange")

    private static let lock = NSLock()
    private static var storage = AppSettings()
    private static var storedIssues: [SettingsIssue] = []
    private static var lastMTime: Date?
    private static var watchTimer: Timer?

    static var current: AppSettings {
        lock.lock(); defer { lock.unlock() }
        return storage
    }

    static var issues: [SettingsIssue] {
        lock.lock(); defer { lock.unlock() }
        return storedIssues
    }

    static var directory: String {
        NSString(string: "~/Library/Application Support/NodeBar").expandingTildeInPath
    }

    static var path: String { (directory as NSString).appendingPathComponent("设置.txt") }

    private static var legacyDirectory: String {
        NSString(string: "~/Library/Application Support/LinkStatus").expandingTildeInPath
    }

    /// 在 load() 创建设置文件前判断。只用链路、没有 GPU 机器的老用户也已有设置文件。
    static var needsFirstRunGuide: Bool {
        let files = [path, legacyDirectory + "/设置.txt", legacyDirectory + "/gpu-hosts.json"]
        return !files.contains { FileManager.default.fileExists(atPath: $0) }
    }

    static func migratePreferences(from old: UserDefaults, to new: UserDefaults) {
        guard !new.bool(forKey: "preferencesMigrated") else { return }
        for key in ["iconOnly", "showLatency", "showGPU", "compact", "ringMetric", "autoProbe", "pinnedPeer"]
            where new.object(forKey: key) == nil {
            if let value = old.object(forKey: key) { new.set(value, forKey: key) }
        }
        new.set(true, forKey: "preferencesMigrated")
    }

    // MARK: 加载

    /// 读取（必要时先生成）设置文件。返回是否与上次不同。
    @discardableResult
    static func load() -> Bool {
        ensureFile()
        let mtime = modificationDate()
        let parsed: (AppSettings, [SettingsIssue])
        if let content = try? String(contentsOfFile: path, encoding: .utf8) {
            parsed = parse(content)
        } else {
            parsed = (AppSettings(), [SettingsIssue(line: nil, message: LocalizedMessage("无法读取设置文件，已使用默认值"))])
        }
        lock.lock()
        storage = parsed.0
        storedIssues = parsed.1
        lastMTime = mtime
        lock.unlock()
        return true
    }

    /// 每 2 秒比对一次修改时间。文本编辑器多用「写临时文件再改名」的方式保存，
    /// 监听文件描述符会在第一次保存后失效，轮询 mtime 才可靠（一次 stat，开销可忽略）。
    static func startWatching() {
        guard watchTimer == nil else { return }
        let timer = Timer(timeInterval: 2, repeats: true) { _ in reloadIfChanged() }
        RunLoop.main.add(timer, forMode: .common)
        watchTimer = timer
    }

    static func reloadIfChanged() {
        let mtime = modificationDate()
        lock.lock()
        let changed = mtime != lastMTime
        lock.unlock()
        guard changed else { return }
        forceReload()
    }

    static func forceReload() {
        load()
        NotificationCenter.default.post(name: didChange, object: nil)
    }

    static func modificationDate() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]) as? Date
    }

    /// 偏好设置窗口保存：按模板整体重写（说明注释会重新生成，手写的额外注释不保留）。
    static func save(_ settings: AppSettings) {
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        try? render(settings).write(toFile: path, atomically: true, encoding: .utf8)
        forceReload()
    }

    /// 用「文本编辑」打开设置文件（.txt 的默认程序可能被改成了别的 IDE，这里求稳）。
    static func openInTextEditor() {
        ensureFile()
        let url = URL(fileURLWithPath: path)
        let textEdit = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        if FileManager.default.fileExists(atPath: textEdit.path) {
            NSWorkspace.shared.open([url], withApplicationAt: textEdit, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(url)
        }
    }

    static func revealInFinder() {
        ensureFile()
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    // MARK: 写回单个值（菜单里的开关）

    /// 原地改写某个分组下的某一项，保留文件其余内容与注释。不存在则追加到该分组末尾。
    static func setValue(_ value: String, forKey key: String, inSection section: String) {
        ensureFile()
        guard var lines = (try? String(contentsOfFile: path, encoding: .utf8))?
            .components(separatedBy: "\n") else { return }

        let wantedSection = normalize(section)
        let wantedKey = normalize(key)
        var inSection = false
        var sectionEnd: Int?
        var replaced = false

        for index in lines.indices {
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            if let header = sectionName(of: trimmed) {
                if inSection && sectionEnd == nil { sectionEnd = index }
                inSection = normalize(header) == wantedSection ||
                    (wantedSection == "gpu监控" && normalize(header) == "gpu")
                continue
            }
            guard inSection, !trimmed.hasPrefix("#"), let eq = trimmed.firstIndex(where: { $0 == "=" || $0 == "＝" }) else { continue }
            if normalize(String(trimmed[..<eq])) == wantedKey {
                lines[index] = "\(key) = \(value)"
                replaced = true
            }
        }

        if !replaced {
            if inSection && sectionEnd == nil { sectionEnd = lines.count }
            if let end = sectionEnd {
                // 插在分组最后一个非空行之后，不破坏分组间的空行。
                var insertAt = end
                while insertAt > 0, lines[insertAt - 1].trimmingCharacters(in: .whitespaces).isEmpty { insertAt -= 1 }
                lines.insert("\(key) = \(value)", at: insertAt)
            } else {
                lines.append("")
                lines.append("[\(section)]")
                lines.append("\(key) = \(value)")
            }
        }

        try? lines.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        forceReload()
    }

    // MARK: 生成 / 迁移

    /// 首次启动只复制旧配置，不改动旧应用的文件或登录项。
    static func ensureFile() {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: path) else { return }
        try? fm.createDirectory(atPath: directory, withIntermediateDirectories: true)

        let previous = legacyDirectory + "/设置.txt"
        if fm.fileExists(atPath: previous) {
            try? fm.copyItem(atPath: previous, toPath: path)
            return
        }
        var settings = AppSettings()
        if let legacy = loadLegacyJSON() {
            settings.configuredHosts = legacy.hosts
            if let interval = legacy.intervalSeconds { settings.gpuInterval = interval }
            if let idle = legacy.idleIntervalSeconds { settings.gpuIdleInterval = idle }
        }

        try? render(settings).write(toFile: path, atomically: true, encoding: .utf8)
    }

    private struct LegacyConfig: Decodable {
        var intervalSeconds: Double?
        var idleIntervalSeconds: Double?
        var hosts: [GPUHost]
    }

    private static func loadLegacyJSON() -> LegacyConfig? {
        guard let data = FileManager.default.contents(atPath: legacyDirectory + "/gpu-hosts.json") else { return nil }
        return try? JSONDecoder().decode(LegacyConfig.self, from: data)
    }

    /// 生成带完整说明的设置文件。
    static func render(_ s: AppSettings) -> String {
        func num(_ value: Double) -> String {
            value == value.rounded() ? String(Int(value)) : String(format: "%g", value)
        }
        func onOff(_ value: Bool) -> String { value ? "开" : "关" }

        var text = """
        # ══════════════════════════════════════════════════════════════
        #   NodeBar 设置
        # ══════════════════════════════════════════════════════════════
        #
        #   怎么写：每行「名称 = 值」；以 # 开头的行是说明，程序不会读。
        #   何时生效：保存后几秒内自动生效，不用重启程序。
        #   写错了：那一项会用默认值，菜单里会提示「第几行有什么问题」。
        #   未添加主机时不会连接 SSH。可在偏好设置中添加第一台机器。
        #
        #   开关写「开」或「关」；路径可以用 ~ 代表你的用户目录；
        #   数字后面带不带单位都行（例如 30、30秒、3GB 都能认）。
        #

        [程序位置]
        # Tailscale 命令行工具。写「自动」会依次在 Homebrew、/usr/local/bin、Tailscale.app 里找。
        Tailscale 命令 = \(s.tailscaleCLI ?? "自动")
        # 菜单里「打开 Tailscale / 打开 RustDesk」用到的应用位置。
        # RustDesk 应用的位置也用来识别 RustDesk 进程，装在别处时必须改这里。
        Tailscale 应用 = \(s.tailscaleApp)
        RustDesk 应用 = \(s.rustDeskApp)
        # RustDesk 存放连接记录、备注名、服务器地址的目录。
        RustDesk 配置目录 = \(s.rustDeskConfigDir)
        ssh 命令 = \(s.sshPath)
        # 菜单里「SSH 登录」用哪个终端打开：写「kitty」或「终端」（系统自带的 终端.app）。
        SSH 登录终端 = \(s.sshTerminal.rawValue)
        kitty 应用 = \(s.kittyApp)
        # 从菜单栏启动的程序拿不到终端里的 PATH，这里列出查找外部命令的目录，用英文冒号分隔。
        命令搜索路径 = \(s.searchPath)

        [链路检测]
        # 多久读一次本机的 Tailscale / RustDesk 状态（秒）。只读本机，不发任何网络包。
        检查间隔 = \(num(s.pollInterval))
        # 连接活跃时，多久用 tailscale ping 复核一次链路（秒）。中转时复核得慢一些。
        直连复核间隔 = \(num(s.directRecheck))
        中转复核间隔 = \(num(s.relayRecheck))
        # 一个检查间隔内流量超过多少 KB，才算「正在使用这台机器」。
        活跃流量阈值 = \(num(s.activityThreshold / 1024))
        # RustDesk 的端口：直连默认 21118，中继服务器（hbbr）默认 21117。改过服务器端口才需要动。
        RustDesk 直连端口 = \(s.rustDeskDirectPort)
        RustDesk 中继端口 = \(s.rustDeskRelayPort)

        [GPU 监控]
        # 关掉会停止所有 GPU 采样和连接，不影响链路监控。
        启用监控 = \(onOff(s.gpuMonitoring))
        # 多久查一次各机器的 GPU（秒）。
        采样间隔 = \(num(s.gpuInterval))
        # 所有机器连续空闲「降频前连续空闲次数」次后，改用这个更长的间隔（秒）；有机器开跑立即恢复。
        空闲采样间隔 = \(num(s.gpuIdleInterval))
        降频前连续空闲次数 = \(s.idleStreakLimit)
        # 单次 ssh 最多等多久（秒）。连不上会自动重试一次，再不行才判为离线。
        SSH 超时 = \(num(s.sshTimeout))
        # 开：每台机器保持一条 ssh 连接，复用连接获取 GPU 和进程信息（推荐）。
        # 关：每次采样都新建一次 ssh 连接（每次都要握手、启动登录 shell，开销大得多）。
        保持连接 = \(onOff(s.gpuKeepAlive))
        # 确认空闲后在已有目录生成一份 Markdown 笔记，独立于实验结束通知。
        实验结束自动归档 = \(onOff(s.archiveEnabled))
        归档目录 = "\(s.archiveDirectory)"

        [通知]
        # 机器从「运行中」变为「空闲」时提醒你实验跑完了。
        实验结束 = \(onOff(s.notifyExperimentDone))
        持续低负载 = \(onOff(s.notifyLowUsage))
        # 机器连不上 / 重新连上时提醒。
        机器离线 = \(onOff(s.notifyHostOffline))
        # 正在使用的连接从直连掉到中转时提醒（中转通常更卡）。
        链路转为中转 = \(onOff(s.notifyRelay))

        # ──────────────────────────────────────────────────────────────
        #   要监控 GPU 的机器：每台一段，以 [机器：显示名] 开头。
        #   显示名会出现在菜单栏上，越短越好。
        #   加一台：在偏好设置中添加，或取消下面两行的注释并填写自己的 SSH 目标。
        #   [机器：A]
        #   SSH 目标 = gpu-example
        #   暂停一台：把「启用」改成「关」，或删掉整段。
        #
        #   SSH 目标     ssh 后面跟的内容。推荐写 ~/.ssh/config 里的别名
        #                （端口、用户名写在别名里），也可以写 用户@地址。需要能免密登录。
        #   忙碌利用率   GPU 利用率 ≥ 这个值（%）→ 判为「在跑实验」
        #   空闲利用率   GPU 利用率 ≤ 这个值（%）→ 才可能判为「空闲」
        #   桌面进程     按程序名匹配图形和混合进程（逗号分隔），纯计算进程始终算忙
        #   桌面基线     校准后按 GPU UUID 保存，单位 MiB。进程查询失败时使用原始显存
        #   忙碌显存     任意单卡扣除桌面后显存 ≥ 这个值（GB）→ 判为「在跑实验」
        #                （训练加载数据时利用率会掉到 0，显存比利用率更可靠）
        #   空闲显存     所有卡各自显存 ≤ 这个值（GB）→ 才可能判为「空闲」
        #   nvidia-smi   远程机器上 nvidia-smi 的位置，一般不用改
        # ──────────────────────────────────────────────────────────────

        """

        func baselineText(_ values: [String: Int]) -> String {
            values.keys.sorted().map { "\($0):\(values[$0]!)" }.joined(separator: ",")
        }
        for host in s.configuredHosts {
            text += """

            [机器：\(host.label)]
            SSH 目标 = \(host.ssh)
            启用 = \(onOff(host.enabled))
            忙碌利用率 = \(num(host.busyThreshold))
            空闲利用率 = \(num(host.idleThreshold))
            忙碌显存 = \(num(host.vramBusyThreshold / 1024))
            空闲显存 = \(num(host.vramIdleThreshold / 1024))
            桌面进程 = \(host.desktopNames)
            桌面基线 = \(baselineText(host.baselines))
            上次桌面基线 = \(host.previousBaselines.map(baselineText) ?? "-")
            nvidia-smi = \(host.nvidiaSmiCommand)

            """
        }
        return text
    }

    // MARK: 解析

    /// 去掉空白与全角空格并统一小写，让「SSH目标」「ssh 目标」都能匹配。
    static func normalize(_ text: String) -> String {
        text.lowercased().filter { !$0.isWhitespace && $0 != "\u{3000}" }
    }

    /// `[xxx]` 或 `【xxx】` → `xxx`。
    static func sectionName(of line: String) -> String? {
        if line.hasPrefix("["), line.hasSuffix("]"), line.count >= 2 {
            return String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        }
        if line.hasPrefix("【"), line.hasSuffix("】"), line.count >= 2 {
            return String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    /// 读取数值，容许单位后缀（秒 / s / % / GB / KB）。
    static func parseNumber(_ text: String) -> Double? {
        let scanner = Scanner(string: text.trimmingCharacters(in: .whitespaces))
        guard let value = scanner.scanDouble(), value.isFinite else { return nil }
        let rest = normalize(String(text[scanner.currentIndex...]))
        let allowed = ["", "秒", "s", "sec", "%", "gb", "g", "kb", "k", "次", "个"]
        return allowed.contains(rest) ? value : nil
    }

    static func parseBool(_ text: String) -> Bool? {
        switch normalize(text) {
        case "开", "开启", "打开", "是", "启用", "on", "yes", "true", "1", "y": return true
        case "关", "关闭", "否", "停用", "禁用", "off", "no", "false", "0", "n": return false
        default: return nil
        }
    }

    private enum Section {
        case none
        case paths
        case link
        case gpu
        case notify
        case host(Int)
        case unknown
    }

    static func parse(_ content: String) -> (AppSettings, [SettingsIssue]) {
        var s = AppSettings()
        var issues: [SettingsIssue] = []
        var section = Section.none
        var hosts: [GPUHost] = []
        var hostLines: [Int] = []

        for (offset, raw) in content.components(separatedBy: .newlines).enumerated() {
            let lineNo = offset + 1
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("\u{FEFF}") { line.removeFirst() }
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("//") || line.hasPrefix(";") { continue }

            if let name = sectionName(of: line) {
                let key = normalize(name)
                switch key {
                case "程序位置", "路径", "程序路径": section = .paths
                case "链路检测", "链路": section = .link
                case "gpu监控", "gpu": section = .gpu
                case "通知", "提醒": section = .notify
                default:
                    if let label = hostLabel(fromSection: name) {
                        if label.isEmpty {
                            issues.append(SettingsIssue(line: lineNo, message: LocalizedMessage("机器分组没有写显示名，例如 [机器：A]")))
                            section = .unknown
                        } else {
                            hosts.append(GPUHost(label: label, ssh: ""))
                            hostLines.append(lineNo)
                            section = .host(hosts.count - 1)
                        }
                    } else {
                        issues.append(SettingsIssue(line: lineNo, message: LocalizedMessage("不认识的分组「%@」，这一组的内容会被忽略", name)))
                        section = .unknown
                    }
                }
                continue
            }

            guard let eq = line.firstIndex(where: { $0 == "=" || $0 == "＝" }) else {
                issues.append(SettingsIssue(line: lineNo, message: LocalizedMessage("缺少「=」：%@", line)))
                continue
            }
            let rawKey = String(line[..<eq]).trimmingCharacters(in: .whitespaces)
            var value = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            // 行尾注释：只认「空格 + #」，避免误伤值里本身含 # 的情况。
            if !(value.hasPrefix("\"") && value.hasSuffix("\"")), let hash = value.range(of: " #") {
                value = String(value[..<hash.lowerBound]).trimmingCharacters(in: .whitespaces)
            }
            if value.count >= 2, let first = value.first, let last = value.last,
               (first == "\"" && last == "\"") || (first == "'" && last == "'") || (first == "“" && last == "”") {
                value = String(value.dropFirst().dropLast())
            }
            let key = normalize(rawKey)

            func bad(_ hint: LocalizedMessage) {
                issues.append(SettingsIssue(line: lineNo, message: LocalizedMessage("「%@」的值「%@」无效，%@，已用默认值", rawKey, value, hint)))
            }
            func number(min: Double, max: Double = .greatestFiniteMagnitude, _ apply: (Double) -> Void) {
                guard let n = parseNumber(value) else { return bad(LocalizedMessage("应为数字")) }
                guard n >= min, n <= max else {
                    return bad(max == .greatestFiniteMagnitude ? LocalizedMessage("应不小于 %@", Int(min)) : LocalizedMessage("应在 %@–%@ 之间", Int(min), Int(max)))
                }
                apply(n)
            }
            func flag(_ apply: (Bool) -> Void) {
                guard let b = parseBool(value) else { return bad(LocalizedMessage("应为「开」或「关」")) }
                apply(b)
            }
            func path(_ apply: (String) -> Void) {
                guard !value.isEmpty else { return bad(LocalizedMessage("不能为空")) }
                apply(value)
            }
            func unknownKey() {
                issues.append(SettingsIssue(line: lineNo, message: LocalizedMessage("不认识的设置项「%@」", rawKey)))
            }

            switch section {
            case .none:
                issues.append(SettingsIssue(line: lineNo, message: LocalizedMessage("「%@」不在任何分组下，已忽略", rawKey)))
            case .unknown:
                continue
            case .paths:
                switch key {
                case "tailscale命令", "tailscalecli":
                    let auto = ["自动", "auto", ""].contains(normalize(value))
                    s.tailscaleCLI = auto ? nil : value
                case "tailscale应用": path { s.tailscaleApp = $0 }
                case "rustdesk应用": path { s.rustDeskApp = $0 }
                case "rustdesk配置目录": path { s.rustDeskConfigDir = $0 }
                case "ssh命令", "ssh": path { s.sshPath = $0 }
                case "ssh登录终端", "ssh终端", "终端":
                    if let t = SSHTerminal.parse(value) { s.sshTerminal = t } else { bad(LocalizedMessage("应为「kitty」或「终端」")) }
                case "kitty应用", "kitty": path { s.kittyApp = $0 }
                case "命令搜索路径", "path": path { s.searchPath = $0 }
                default: unknownKey()
                }
            case .link:
                switch key {
                case "检查间隔": number(min: 1, max: 600) { s.pollInterval = $0 }
                case "直连复核间隔": number(min: 2) { s.directRecheck = $0 }
                case "中转复核间隔": number(min: 2) { s.relayRecheck = $0 }
                case "活跃流量阈值": number(min: 0) { s.activityThreshold = $0 * 1024 }
                case "rustdesk直连端口": number(min: 1, max: 65535) { s.rustDeskDirectPort = Int($0) }
                case "rustdesk中继端口": number(min: 1, max: 65535) { s.rustDeskRelayPort = Int($0) }
                default: unknownKey()
                }
            case .gpu:
                switch key {
                case "启用监控": flag { s.gpuMonitoring = $0 }
                case "采样间隔": number(min: 5) { s.gpuInterval = $0 }
                case "空闲采样间隔": number(min: 5) { s.gpuIdleInterval = $0 }
                case "降频前连续空闲次数": number(min: 1, max: 1000) { s.idleStreakLimit = Int($0) }
                case "ssh超时": number(min: 2, max: 120) { s.sshTimeout = $0 }
                case "保持连接", "常驻连接": flag { s.gpuKeepAlive = $0 }
                case "实验结束自动归档": flag { s.archiveEnabled = $0 }
                case "归档目录": s.archiveDirectory = value
                default: unknownKey()
                }
            case .notify:
                switch key {
                case "持续低负载": flag { s.notifyLowUsage = $0 }
                case "实验结束": flag { s.notifyExperimentDone = $0 }
                case "机器离线": flag { s.notifyHostOffline = $0 }
                case "链路转为中转", "转为中转": flag { s.notifyRelay = $0 }
                default: unknownKey()
                }
            case .host(let index):
                switch key {
                case "ssh目标", "ssh": path { hosts[index].ssh = $0 }
                case "启用": flag { hosts[index].enabled = $0 }
                case "忙碌利用率": number(min: 0, max: 100) { hosts[index].busy = $0 }
                case "空闲利用率": number(min: 0, max: 100) { hosts[index].idle = $0 }
                case "忙碌显存": number(min: 0) { hosts[index].vramBusyGb = $0 }
                case "空闲显存": number(min: 0) { hosts[index].vramIdleGb = $0 }
                case "桌面进程": hosts[index].desktopNames = value
                case "桌面基线", "上次桌面基线":
                    if key == "上次桌面基线", value == "-" { break }
                    var values: [String: Int] = [:]
                    for pair in value.split(separator: ",") {
                        let parts = pair.split(separator: ":")
                        guard parts.count == 2, parts[0].hasPrefix("GPU-"),
                              let n = Int32(parts[1]), n >= 0 else {
                            bad(LocalizedMessage("桌面基线格式无效"))
                            continue
                        }
                        values[String(parts[0])] = Int(n)
                    }
                    if key == "桌面基线" { hosts[index].baselines = values }
                    else { hosts[index].previousBaselines = values }
                case "nvidia-smi", "nvidiasmi": path { hosts[index].nvidiaSmi = $0 }
                default: unknownKey()
                }
            }
        }

        // 机器级校验：没写 SSH 目标的跳过；显示名重复的只留第一个。
        var seen = Set<String>()
        for (index, host) in hosts.enumerated() {
            if host.ssh.isEmpty {
                issues.append(SettingsIssue(line: hostLines[index], message: LocalizedMessage("机器「%@」没有写「SSH 目标」，已跳过", host.label)))
                continue
            }
            if seen.contains(host.ssh) {
                issues.append(SettingsIssue(line: hostLines[index], message: LocalizedMessage("SSH 目标「%@」重复，已跳过", host.ssh)))
                continue
            }
            if host.idleThreshold > host.busyThreshold {
                issues.append(SettingsIssue(line: hostLines[index], message: LocalizedMessage("机器「%@」的空闲利用率大于忙碌利用率，判定会不稳定", host.label)))
            }
            seen.insert(host.ssh)
            s.configuredHosts.append(host)
        }
        if s.gpuIdleInterval < s.gpuInterval { s.gpuIdleInterval = s.gpuInterval }
        return (s, issues)
    }

    /// `机器：A` / `机器:A` / `机器 A` → `A`。
    private static func hostLabel(fromSection name: String) -> String? {
        for prefix in ["机器", "主机", "服务器"] where name.hasPrefix(prefix) {
            var rest = name.dropFirst(prefix.count)
            rest = rest.drop { $0 == "：" || $0 == ":" || $0.isWhitespace || $0 == "\u{3000}" }
            return String(rest).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }
}
