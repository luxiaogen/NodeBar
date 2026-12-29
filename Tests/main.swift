import Cocoa

let fm = FileManager.default
let home = NSHomeDirectory()
let requestedHome = ProcessInfo.processInfo.environment["HOME"]!
precondition(URL(fileURLWithPath: home).resolvingSymlinksInPath() ==
             URL(fileURLWithPath: requestedHome).resolvingSymlinksInPath())
precondition((home as NSString).lastPathComponent.hasPrefix("nodebar-tests."))
var passed = 0
func check(_ condition: Bool, _ name: String) {
    guard condition else {
        print("FAIL \(name)")
        exit(1)
    }
    passed += 1
    print("PASS \(name)")
}

func wait(_ seconds: Double = 3, until condition: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while !condition(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    return condition()
}

func write(_ contents: String, _ file: String) {
    try! contents.write(toFile: file, atomically: true, encoding: .utf8)
}

check(AppLanguage.selection == .system, "fresh install follows the system")
do {
    let ssh = home + "/.ssh"
    let config = ssh + "/config"
    check(SSHAliases.read().isEmpty, "missing SSH configuration leaves manual input available")
    try fm.createDirectory(atPath: ssh + "/config.d", withIntermediateDirectories: true)
    write("""
        # Host hidden
        Include config.d/*.conf "extra hosts" missing.conf
        hOsT = alpha lab-01 "lab-02" !ignored *.example gpu-? * -option # ignored
          HostName local.example
          IdentityFile ~/.ssh/id_example
        Match exec "touch \(home)/executed"
          User demo
        Host alpha
        """, config)
    write("Host next", ssh + "/config.d/02.conf")
    write("Include ~/.ssh/config\nHost=first alpha", ssh + "/config.d/01.conf")
    write("Host unused", ssh + "/config.d/03.txt")
    write("Host extra", ssh + "/extra hosts")
    write("Host secret", ssh + "/id_example")
    let aliases = SSHAliases.read()
    check(aliases == ["first", "alpha", "next", "extra", "lab-01", "lab-02"],
          "SSH config order, comments, multi-host, static includes, cycles, patterns and duplicates")
    check(!fm.fileExists(atPath: home + "/executed"), "alias discovery never runs Match exec")
    write("Host new-lab", ssh + "/extra hosts")
    check(SSHAliases.read().contains("new-lab"), "reopening picks up edits to included files")
    write("  Include = \"\(ssh)/extra hosts\" id_example *.pem\nHost *.lab !lab -x ?\n", config)
    write("Host secret", ssh + "/example.pem")
    check(SSHAliases.read() == ["new-lab"], "absolute include skips key files and ignores wildcard hosts")
    write("Host lab-01 lab-02 lab-01\nHost lab-03", config)
    check(SSHAliases.read() == ["lab-01", "lab-02", "lab-03"], "deduplicates without sorting aliases")
    var host = GPUHost(label: L("新机器"), ssh: "")
    var existing = GPUHost(label: "Lab", ssh: " lab-01 ")
    existing.enabled = false
    let taken = SSHAliases.taken(in: [host, existing], except: host.id)
    check(taken == ["lab-01"], "disabled machines also reserve their SSH targets")
    check(SSHAliases.matches(aliases, query: "LAB", taken: taken) == ["lab-02", "lab-01"],
          "filter ignores case and lists unavailable aliases last")
    SSHAliases.select("lab-01", for: &host, taken: taken)
    check(host.ssh.isEmpty, "cannot select an already configured target")
    SSHAliases.select("lab-02", for: &host, taken: taken)
    check(host.label == "lab-02" && host.ssh == "lab-02", "selection fills the default display name")
    check(!SSHAliases.taken(in: [host, existing], except: host.id).contains("lab-02"),
          "current host is excluded from duplicate checks")
    host.label = "Custom"
    SSHAliases.select("first", for: &host, taken: taken)
    check(host.label == "Custom" && host.ssh == "first", "selection preserves custom display name")
    host.ssh = "user@lab.example"
    var manual = AppSettings()
    manual.configuredHosts = [host]
    check(SSHAliases.matches(aliases, query: host.ssh, taken: taken).isEmpty &&
          Settings.parse(Settings.render(manual)).0.hosts.first?.ssh == host.ssh,
          "manual target outside suggestions round-trips")
}
check(AppLanguage.system.resolve(["zh-Hans-CN"]) == .chinese &&
      AppLanguage.system.resolve(["zh-Hant-TW"]) == .chinese &&
      AppLanguage.system.resolve(["fr-FR", "en-US"]) == .english &&
      AppLanguage.system.resolve(["ja-JP"]) == .english &&
      AppLanguage.system.resolve([]) == .english, "preferred language matching and fallback")
check(AppLanguage.english.resolve(["zh-CN"]) == .english &&
      AppLanguage.chinese.resolve(["en-GB"]) == .chinese, "manual language overrides system")
let localizedStatus = GPUHostStatus(host: GPUHost(label: "Lab", ssh: "demo"), load: .running,
                                    cards: [GPUCard(index: 0, name: "A", util: 87, memUsed: 1024, memTotal: 4096)])
let now = Date()
let rawSettings = Settings.render(AppSettings())
let pendingIssue = Settings.parse("[GPU]\n采样间隔 = bad").1.first!
guard case let .failure(pendingProbe) = GPUProbe.sample("") else { fatalError("expected a failed probe") }
let linkStates: [LinkState] = [.direct(endpoint: "demo", ms: 12), .relay(region: "lab", ms: 34),
                              .probing, .idle, .notInstalled, .noPeers, .unavailable("test")]
let prefs = PreferencesModel()
prefs.draft.archiveEnabled = true
prefs.language = .english
check(L("本机 SSH 别名") == "Local SSH aliases" && L("已添加") == "Already added",
      "alias picker follows English preferences")
check(AppLanguage.selection == .english && PreferencesModel().language == .english, "manual choice persists")
check(prefs.isDirty && prefs.draft.archiveEnabled && prefs.validationErrors.first == "Choose an archive folder.",
      "switching language preserves unsaved preferences")
check(pendingIssue.text.contains("Line 2") && pendingIssue.text.contains("number"), "cached configuration warning updates")
check(pendingProbe.description == "nvidia-smi returned no usable data", "cached probe error in English")
check(AppLanguage.allCases.map(\.label) == ["System Default", "简体中文", "English"], "language choices")
check(linkStates.map { AppDelegate.badge(for: $0).text } ==
      ["Direct", "Relay", "Checking", "Standby", "Not installed", "No peers", "Unknown"], "English link states")
check(linkStates.map { AppDelegate.latency(of: $0) } == [12, 34, nil, nil, nil, nil, nil], "latency by link state")

func sampleTitle(_ util: Double, ms: Int? = 12, load: GPULoad = .running,
                 metric: RingMetric = .utilization, compact: Bool = false,
                 iconOnly: Bool = false, showLatency: Bool = true, showGPU: Bool = true,
                 monitoring: Bool = true, count: Int = 2, lastLoad: GPULoad? = nil) -> NSAttributedString {
    var snapshot = Snapshot()
    snapshot.state = .direct(endpoint: "demo", ms: ms)
    let a = GPUHostStatus(host: GPUHost(label: "A", ssh: "demo"), load: load,
                          cards: [GPUCard(index: 0, name: "GPU", util: util, memUsed: 1024, memTotal: 4096)])
    let b = GPUHostStatus(host: GPUHost(label: "B", ssh: "demo"), load: .idle,
                          cards: [GPUCard(index: 0, name: "GPU", util: 4, memUsed: 512, memTotal: 4096)])
    var hosts = (0..<count).map { $0.isMultiple(of: 2) ? a : b }
    if let lastLoad { hosts[count - 1].load = lastLoad }
    return AppDelegate.makeTitle(snapshot: snapshot, gpu: hosts, iconOnly: iconOnly, compact: compact,
                                 showLatency: showLatency, showGPU: showGPU, metric: metric, monitoring: monitoring)
}
func titleText(_ title: NSAttributedString) -> String {
    title.string.replacingOccurrences(of: "\u{fffc}", with: "")
}
func titleImages(_ title: NSAttributedString) -> [NSImage] {
    var images = [NSImage]()
    title.enumerateAttribute(.attachment, in: NSRange(location: 0, length: title.length)) { value, _, _ in
        if let image = (value as? NSTextAttachment)?.image, image.size.height > 1 {
            images.append(image)
        }
    }
    return images
}
let display = AppDelegate()
check(!display.showLatency && !display.compact, "fresh display defaults to labeled GPUs without latency")
display.showLatency = true
check(UserDefaults.standard.bool(forKey: "showLatency") && AppDelegate().showLatency, "latency opt-in persists")
UserDefaults.standard.set(false, forKey: "showLatency")
check(!display.showLatency, "preferences and menu use the same latency key")

func quietTitle(_ state: LinkState, showGPU: Bool = true, showLatency: Bool = false) -> NSAttributedString {
    var snapshot = Snapshot()
    snapshot.state = state
    return AppDelegate.makeTitle(snapshot: snapshot, gpu: [localizedStatus, localizedStatus],
                                 iconOnly: false, compact: false, showLatency: showLatency, showGPU: showGPU)
}
let quietDirect = quietTitle(linkStates[0])
check(titleImages(quietDirect).count == 2 &&
      titleText(quietDirect).isEmpty, "direct hides the entire latency group including its spacing")
check([LinkState.idle, .probing, .noPeers].allSatisfy { quietTitle($0).size() == quietDirect.size() },
      "standby, probing and no peers keep the GPU group quiet")
check([LinkState.relay(region: "lab", ms: 34), .notInstalled, .unavailable("offline")].allSatisfy {
    titleImages(quietTitle($0)).count == 3 && titleText(quietTitle($0)).isEmpty
}, "relay and failure indicators remain visible without latency")
check(titleText(quietTitle(linkStates[0], showLatency: true)) == "12ms" &&
      titleText(quietTitle(linkStates[1], showLatency: true)) == "34ms", "opt-in restores direct and relay latency")
check(linkStates.allSatisfy { quietTitle($0, showGPU: false).size().width > 0 } &&
      sampleTitle(0, showLatency: false, count: 0).size().width > 0,
      "the menu remains accessible without visible GPUs")
check(titleText(sampleTitle(72, showLatency: false, monitoring: false)) == L("GPU 已暂停"),
      "paused GPUs do not force a link symbol")
let inline = sampleTitle(72, showLatency: false)
let inlineGroups = titleImages(inline)
check(inline.size().height <= 22 && inlineGroups.map { $0.size.height } == [18, 18],
      "one horizontal GPU group per host fits the menu bar")
let allImages = (0..<inline.length).compactMap {
    (inline.attribute(.attachment, at: $0, effectiveRange: nil) as? NSTextAttachment)?.image
}
check(allImages.contains { $0.size == NSSize(width: 10, height: 1) } &&
      inlineGroups[0].size.width > inlineGroups[1].size.width,
      "groups have 10pt separation and the shorter reading has a shorter track")
check(titleImages(sampleTitle(72, compact: true)).map { $0.size.height } == [18, 18] &&
      titleImages(sampleTitle(72, count: 1)).map { $0.size.height } == [18] &&
      sampleTitle(72, compact: true).size().width < sampleTitle(72).size().width,
      "compact layout drops labels and keeps the same reading height")
check(sampleTitle(72, count: 1).size() == sampleTitle(72, compact: true, count: 1).size(),
      "one host omits its label even in the full layout")
for count in [3, 5, 8, 12] {
    let title = sampleTitle(72, showLatency: false, count: count)
    check(titleImages(title).count == 2 && titleText(title) == "+\(count - 2)" &&
          title.size().height <= 22, "only the first two of \(count) hosts are expanded")
}
check(sampleTitle(72, count: 5).size() == sampleTitle(72, count: 5, lastLoad: .failed).size(),
      "folded alert does not resize the title")
check([GPULoad.offline, .failed].allSatisfy { load in
    let title = sampleTitle(72, showLatency: false, count: 5, lastLoad: load)
    return titleText(title) == "+3!" && titleImages(title).allSatisfy { $0.isTemplate }
}, "a folded failure marks the count without replacing either visible host")
check(titleText(sampleTitle(72, showLatency: false, count: 4, lastLoad: .unknown)) == "+2" &&
      titleText(sampleTitle(72, showLatency: false, count: 4, lastLoad: .running)) == "+2",
      "pending and running hosts do not trigger the folded warning")
check(titleText(sampleTitle(72, compact: true, showLatency: false, count: 5)) == "+3" &&
      titleText(sampleTitle(72, showLatency: false, showGPU: false, count: 5)).isEmpty &&
      titleText(sampleTitle(72, showLatency: false, monitoring: false, count: 5)) == L("GPU 已暂停"),
      "folded count follows compact, hidden, and paused modes")
let replayTitles = [0, 9, 10, 99, 100, 999, 1000].map { sampleTitle(Double(min(100, $0)), ms: $0) }
    + [sampleTitle(45, ms: nil), sampleTitle(45, load: .offline), sampleTitle(45, load: .failed)]
check(Set(replayTitles.map { $0.size().width }).count == 1, "latency and GPU digit changes keep item width fixed")
check(titleText(sampleTitle(72, ms: nil)) == "—" && titleText(sampleTitle(72, ms: 1200)) == "1.2s",
      "missing latency stays distinct from zero, long latency fits the same column")
check(titleImages(sampleTitle(89.9)).first?.isTemplate == true && titleImages(sampleTitle(90)).first?.isTemplate == false &&
      titleImages(sampleTitle(99, metric: .memory)).first?.isTemplate == true, "only the selected metric highlights at 90 percent")
check([GPULoad.offline, .failed].allSatisfy { load in
    var status = localizedStatus
    status.load = load
    return AppDelegate.valueText(status, metric: .utilization) == "-" &&
           titleImages(sampleTitle(45, load: load)).first?.isTemplate == false
}, "unavailable GPUs never show a stale value or zero")
check(titleImages(sampleTitle(72, iconOnly: true)).count == 1 && titleText(sampleTitle(72, showGPU: false)) == "12ms" &&
      titleImages(sampleTitle(72, showLatency: false)).count == 2 &&
      titleText(sampleTitle(72, monitoring: false)) == "12ms" + L("GPU 已暂停"), "status display preferences are respected")

check(linkStates.allSatisfy { state in
    var snapshot = Snapshot()
    snapshot.state = state
    let title = AppDelegate.makeTitle(snapshot: snapshot, gpu: [], iconOnly: false, compact: false,
                                      showLatency: true, showGPU: false)
    return title.size().height <= 22 && titleImages(title).count == (state.isDirect ? 0 : 1)
}, "relay, standby, and warning symbols stay visible without GPU readings")
check(Set([0, 9, 10, 100].map { sampleTitle(Double($0), compact: true).size().width }).count == 1,
      "compact columns keep a fixed width across 0 to 100 percent")
let invalidSettings = Settings.parse("""
[GPU]
启用监控 = invalid
SSH 超时 = 121
采样间隔 = 0
[机器：Lab 100% %@]
""").1.map(\.text)
check(invalidSettings.count == 4 && invalidSettings[0].contains("on") &&
      invalidSettings[1].contains("2–120") && invalidSettings[2].contains("Minimum value: 5") &&
      invalidSettings[3].contains("Lab 100% %@"), "validation templates preserve arbitrary user text")
check(GPUProcess(name: "train.py", memoryMiB: 512, elapsed: nil).menuLine == "train.py · 512 MiB · Unknown runtime",
      "English process without a runtime")
check([GPULoad.unknown, .running, .idle, .offline, .failed].map(\.label) ==
      ["Pending", "Running", "Idle", "Offline", "Error"], "English GPU states")
check(AppDelegate.gpuMenuLine(localizedStatus).contains("Running") && SSHTerminal.terminal.displayName == "Terminal",
      "English GPU menu and terminal")
check(Format.duration(10) == "<1 min" && Format.duration(3600) == "1 hr" &&
      Format.duration(3660) == "1 hr 1 min" && Format.duration(90000) == "1 d 1 hr", "English duration")
check([0, 10, 61, 3600].map { Format.ago(now.addingTimeInterval(-$0), now: now) } ==
      ["just now", "10 sec ago", "1 min ago", "1 hr ago"], "English relative time")
check(Settings.render(AppSettings()) == rawSettings && SSHTerminal.terminal.rawValue == "终端",
      "display language does not alter file format")
prefs.language = .chinese
check(pendingProbe.description == "nvidia-smi 未返回可用数据" &&
      AppDelegate.badge(for: linkStates[0]).text == "直连", "cached error and link badge switch to Chinese")
check(pendingIssue.text.contains("第 2 行") && pendingIssue.text.contains("数字") &&
      AppDelegate.gpuMenuLine(localizedStatus).contains("运行中"), "Chinese warnings and GPU menu")
check(Format.duration(60) == "1 分钟" && Format.ago(now, now: now) == "刚刚", "Chinese time formats")
check(SSHTerminal.terminal.displayName == "终端" && prefs.validationErrors.first == "请选择实验归档目录",
      "Chinese preferences and terminal")
func dropdownHosts(_ count: Int) -> [GPUHostStatus] {
    (1...count).map { i in
        var status = localizedStatus
        status.host = GPUHost(label: "Lab \(i)", ssh: "demo-\(i)")
        return status
    }
}
func dropdown(_ count: Int, monitoring: Bool = true, issues: [SettingsIssue] = []) -> NSMenu {
    let rows = count > 0 ? dropdownHosts(count) : []
    var settings = AppSettings()
    settings.gpuMonitoring = monitoring
    settings.configuredHosts = rows.map(\.host)
    display.building = NSMenu()
    display.populateMenu(snapshot: sampleLink, gpu: rows, settings: settings, issues: issues)
    return display.building
}
var sampleLink = Snapshot()
sampleLink.peerIP = "192.0.2.1"
sampleLink.peerLabel = "Lab"
sampleLink.state = .direct(endpoint: "192.0.2.2:41641", ms: 12)
sampleLink.relayServer = "192.0.2.3"
check(prefs.tab == .general, "preferences open on General")
display.pendingNotes = 2
check(dropdown(2).items.contains { $0.title.contains("2 条记录待写入") && $0.action != nil }, "archive warning links to settings")
display.pendingNotes = 0
let twoHosts = dropdown(2)
let rows = twoHosts.items.filter { !$0.isSeparatorItem }
check(rows.count == 9 && twoHosts.items.count == 12 && rows.map(\.keyEquivalent).filter { !$0.isEmpty } == ["r", ",", "q"],
      "two hosts, nine rows, three separators and standard shortcuts")
check(rows[0].title == "Lab · 直连 · 12 ms" && !rows.contains { $0.title.contains("192.0.2.") } &&
      rows[0].submenu!.items.contains { $0.title.contains("192.0.2.1") }, "link addresses stay in details")
check(rows[6].title == "偏好设置…" && rows[7].submenu?.items.filter { !$0.isSeparatorItem }.count == 3,
      "preferences are one click away and help has three actions")
for count in [1, 3, 5, 6, 8, 12] {
    let menu = dropdown(count)
    let visible = menu.items.filter { $0.identifier?.rawValue.hasPrefix("gpu|") == true }
    let more = menu.items.first { $0.identifier?.rawValue == "moreHosts" }
    check(visible.count == min(count, 5) && (more?.submenu?.items.count ?? 0) == max(0, count-5) &&
          (visible + (more?.submenu?.items ?? [])).allSatisfy { $0.submenu?.items.contains { $0.title.contains("SSH") } == true },
          "dropdown keeps all \(count) hosts and their actions, first five inline")
}
check(dropdown(0).items[1].title == "添加 GPU 机器…" && dropdown(2, monitoring: false).items[1].title == "GPU 监控已暂停…",
      "empty and paused states link to setup")
let warningMenu = dropdown(2, issues: [pendingIssue])
check(warningMenu.items.count == 12 && warningMenu.items.contains { $0.submenu?.items.contains { $0.title == pendingIssue.text } == true },
      "configuration warnings stay under help")
var ordered = AppSettings()
let sampleHosts = dropdownHosts(3)
ordered.configuredHosts = sampleHosts.map(\.host)
display.building = NSMenu()
display.populateMenu(snapshot: sampleLink, gpu: [sampleHosts[2], sampleHosts[0]], settings: ordered, issues: [])
let partial = display.building.items
check(partial[1].title.hasPrefix("Lab 1") && partial[2].title.hasPrefix("Lab 2") &&
      partial[2].title.contains("检测中") && partial[3].title.hasPrefix("Lab 3"),
      "late and out-of-order samples keep the configured host order")
check(partial[3].submenu?.items.contains { $0.representedObject as? String == "ssh demo-3" } == true,
      "each row copies its own SSH target")
let reused = dropdown(7)
let nested = reused.items[6].submenu?.items.first
AppDelegate.syncMenu(reused, from: dropdown(8))
check(nested != nil && reused.items[6].submenu?.items.first === nested, "refresh keeps the nested host item")
sampleLink.rdSession = RDSession(remoteHost: sampleLink.peerIP, remotePort: 21118, kind: .direct)
check(dropdown(2).items[0].title == "RustDesk · 直连 · 12 ms", "RustDesk session appears in summary")
sampleLink = Snapshot()
sampleLink.state = .unavailable("demo")
sampleLink.history = (2, Date())
check(dropdown(1).items[0].submenu!.items.contains { $0.title.contains("上次") }, "previous peers are labeled as historical")
var sampleLoad = GPUHostStatus(host: GPUHost(label: "Lab", ssh: "demo"))
check(sampleLoad.displayLabel == "检测中…", "no reading yet")
sampleLoad.cards = [GPUCard(index: 0, name: "GPU", util: 0, memUsed: 2765, memTotal: 32768)]
check(sampleLoad.displayLabel == "低负载" && sampleLoad.load == .unknown, "in-between memory changes wording only")
check(sampleLoad.loadHint?.contains("2.7 GB") == true, "memory above the idle limit is explained")
sampleLoad.load = .idle
check(sampleLoad.displayLabel == "低负载" && sampleLoad.load == .idle, "idle hysteresis keeps its underlying state")
sampleLoad.load = .unknown
sampleLoad.cards[0].memUsed = 512
check(sampleLoad.displayLabel == "检测中…", "recovery waits for verified readings")
sampleLoad.cards.append(GPUCard(index: 1, name: "GPU", util: 22, memUsed: 512, memTotal: 32768))
check(sampleLoad.displayLabel == "低负载" && sampleLoad.loadHint?.contains("22%") == true,
      "a second card above idle utilization explains low load")
sampleLoad.cards[0].memUsed = 2765
sampleLoad.experiment = GPUExperiment(startedAt: Date())
check(sampleLoad.displayLabel == "确认中…", "pending experiment completion")
sampleLoad.load = .offline
check(!AppDelegate.gpuMenuLine(sampleLoad).contains("2.7") && sampleLoad.displayLabel == "离线", "no stale offline reading")
sampleLoad.load = .failed
check(sampleLoad.displayLabel == "读取失败", "sampling error has a clear label")
prefs.language = .english
check(sampleLoad.displayLabel == "Read failed" && dropdown(7).items[6].title == "2 More Hosts" &&
      dropdown(6).items[6].title == "1 More Host", "English host statuses and plural counts")
prefs.language = .chinese

prefs.revert()
prefs.addHost()
check(prefs.selectedHost == prefs.draft.configuredHosts[0].id && !prefs.validationErrors.isEmpty,
      "adding a host selects it and requires an SSH target")
prefs.draft.configuredHosts[0].ssh = "demo-a"
prefs.draft.configuredHosts[0].idle = 35
prefs.draft.configuredHosts[0].vramIdleGb = 3.5
check(prefs.validationErrors.count == 2, "idle thresholds are checked against both busy defaults")
prefs.language = .english
check(prefs.validationErrors.first?.contains("idle utilization") == true &&
      prefs.validationErrors.last?.contains("idle memory") == true, "threshold feedback follows the interface language")
prefs.draft.configuredHosts[0].busy = 40
prefs.draft.configuredHosts[0].vramBusyGb = 4
prefs.addHost()
prefs.draft.configuredHosts[1].ssh = "demo-b"
prefs.moveSelectedHost(by: -1)
check(prefs.selectedHost == prefs.draft.configuredHosts[0].id && prefs.draft.configuredHosts[0].ssh == "demo-b",
      "reordering keeps the selected host")
prefs.removeSelectedHost()
check(prefs.validationErrors.isEmpty && prefs.selectedHost == prefs.draft.configuredHosts[0].id &&
      prefs.draft.configuredHosts[0].vramIdleGb == 3.5, "removal selects the remaining host with its edits intact")
prefs.revert()
check(!prefs.isDirty && prefs.selectedHost == nil && AppLanguage.selection == .english,
      "reverting a host draft preserves the immediate language choice")
prefs.language = .system
check(AppLanguage.selection == .system, "switch back to follow system")

check(Settings.needsFirstRunGuide, "new installation starts with the guide")
Settings.load()
check(!Settings.needsFirstRunGuide, "returning link-only users do not get a welcome window")
check(Settings.current.hosts.isEmpty && Settings.current.sshTerminal == .terminal, "empty start and Terminal")
check(Settings.path.hasSuffix("/NodeBar/设置.txt"), "NodeBar settings directory")
let guide = PreferencesModel()
guide.tab = .guide
check(!guide.isDirty && guide.draft.configuredHosts.isEmpty, "opening the guide creates no example hosts")
guide.openGPUSetup()
check(guide.tab == .machines && guide.draft.configuredHosts.count == 1 &&
      guide.draft.configuredHosts[0].ssh.isEmpty && Settings.current.hosts.isEmpty,
      "guide adds the first host only to the draft")
let firstHost = guide.selectedHost
let hostEditor = guide.binding(for: guide.draft.configuredHosts[0])
guide.draft.configuredHosts[0].ssh = "lab"
guide.tab = .guide
guide.language = .english
check(guide.tab == .guide && L("上手指南") == "Guide", "guide stays open when switching languages")
guide.openGPUSetup()
check(guide.selectedHost == firstHost && guide.draft.configuredHosts.map(\.ssh) == ["lab"],
      "revisiting the guide preserves the edited host without duplicates")
guide.language = .system
guide.addHost()
guide.moveSelectedHost(by: -1)
hostEditor.wrappedValue.label = "Lab"
check(guide.draft.configuredHosts[1].label == "Lab" && guide.draft.configuredHosts[1].ssh == "lab",
      "editor follows its host across reordering")
guide.revert()
hostEditor.wrappedValue.ssh = "stale"
check(hostEditor.wrappedValue.id == firstHost && guide.draft.configuredHosts.isEmpty,
      "a disappearing editor can finish rendering after revert without restoring a deleted host")
guide.draft.gpuMonitoring = false
guide.openGPUSetup()
check(guide.tab == .link && !guide.draft.gpuMonitoring && guide.draft.configuredHosts.isEmpty,
      "paused sampling routes to the switch without enabling it")
guide.revert()
let legacy = home + "/Library/Application Support/LinkStatus"
try fm.createDirectory(atPath: legacy, withIntermediateDirectories: true)
let original = """
# keep comments
[程序位置]
SSH 登录终端 = kitty
[机器：Demo]
SSH 目标 = old-alias
忙碌显存 = 7
[机器：Paused]
SSH 目标 = off-host
启用 = 关
"""
write(original, legacy + "/设置.txt")
try fm.removeItem(atPath: Settings.path)
check(!Settings.needsFirstRunGuide, "existing LinkStatus settings skip first-run guidance")
Settings.load()
let migrated = Settings.current
check(migrated.hosts.map(\.ssh) == ["old-alias"] && migrated.configuredHosts.count == 2 &&
      migrated.sshTerminal == .kitty && migrated.hosts[0].vramBusyGb == 7, "legacy hosts, thresholds and terminal")
check(try String(contentsOfFile: Settings.path) == original && String(contentsOfFile: legacy + "/设置.txt") == original, "lossless copy")
write("[GPU 监控]\n启用监控 = 关", Settings.path)
Settings.load()
check(!Settings.current.gpuMonitoring && Settings.current.hosts.isEmpty, "existing settings win")
try fm.removeItem(atPath: Settings.path)
try fm.removeItem(atPath: legacy + "/设置.txt")
write(#"{"hosts":[{"label":"Test","ssh":"sample"}],"intervalSeconds":40}"#, legacy + "/gpu-hosts.json")
check(!Settings.needsFirstRunGuide, "legacy GPU migration skips first-run guidance")
Settings.load()
check(Settings.current.hosts.first?.ssh == "sample" && Settings.current.gpuInterval == 40 &&
      fm.fileExists(atPath: legacy + "/gpu-hosts.json"), "legacy JSON without rewriting original")

// macOS 的偏好服务可能跨临时 HOME 缓存同名域，每轮迁移使用独立域。
let oldDomain = "nodebar.tests.old.\(UUID())"
let newDomain = "nodebar.tests.new.\(UUID())"
let old = UserDefaults(suiteName: oldDomain)!
let new = UserDefaults(suiteName: newDomain)!
new.set("memory", forKey: "ringMetric")
old.set("utilization", forKey: "ringMetric")
old.set(true, forKey: "compact")
old.set(true, forKey: "showLatency")
old.set(false, forKey: "autoProbe")
old.set("demo", forKey: "pinnedPeer")
old.set(false, forKey: "showGPU")
old.set("private", forKey: "gpuDiagnostics")
old.set("private", forKey: "menuTrace")
Settings.migratePreferences(from: old, to: new)
check(new.bool(forKey: "compact") && new.bool(forKey: "showLatency") &&
      new.object(forKey: "autoProbe") as? Bool == false && new.string(forKey: "pinnedPeer") == "demo" &&
      new.string(forKey: "ringMetric") == "memory", "General and Monitoring keep legacy preferences")
check(new.object(forKey: "showGPU") as? Bool == false && new.string(forKey: "gpuDiagnostics") == nil &&
      new.string(forKey: "menuTrace") == nil, "only migrate display and monitoring preferences")

check(new.string(forKey: "ringMetric") == "memory", "existing NodeBar display settings win")
old.set(true, forKey: "showGPU")
Settings.migratePreferences(from: old, to: new)
check(!new.bool(forKey: "showGPU"), "preference migration runs once")
old.removePersistentDomain(forName: oldDomain)
new.removePersistentDomain(forName: newDomain)
let host = GPUHost(label: "private-label", ssh: "private-target")
func cards(_ count: Int, _ memory: Double, lastUtil: Double = 0) -> [GPUCard] {
    (0..<count).map { GPUCard(index: $0, name: "demo", util: $0 == count - 1 ? lastUtil : 0,
                              memUsed: memory, memTotal: 16384) }
}
for count in [1, 2, 8] {
    var judge = GPULoadJudge()
    let low = cards(count, count == 8 ? 500 : 1800)
    var state = GPULoad.unknown
    func frame(_ sample: [GPUCard]) -> GPULoad {
        state = judge.next(cards: sample, previous: state, host: host)
        return state
    }
    check(frame(low) == .idle, "\(count) idle cards")
    check(frame(cards(count, 500, lastUtil: 95)) == .running, "\(count) cards, only last GPU computing")
    var loaded = low
    loaded[count - 1].memUsed = 7168
    check(frame(loaded) == .running, "\(count) cards, VRAM only")
    check(frame(low) == .unknown && frame(low) == .unknown && frame(low) == .idle, "\(count) cards, three idle samples")
}
check(GPUProbe.parse("0, A, 1, 10, 100\n1, B, N/A, 10, 100").isEmpty, "reject mixed valid and invalid rows")
check(GPUProbe.parse("0, A, nan, 1, 100").isEmpty, "reject non-finite values")

// 5090 D 桌面实测基线。使用虚构的卡 ID、进程号和启动标识。
do {
    let english = AppLanguage.current == .english
    let available = english ? "Available" : "可开训"
    let boot = "00000000-0000-4000-8000-000000000001"
    let desktop = """
    GPU-A 1 1273 500 Xorg 1 G - Xorg
    GPU-A 2 504 500 gnome-remote-desktop-daemon 2 C+G - gnome-remote-desktop-daemon
    GPU-A 3 78 500 gnome-shell 3 G - gnome-shell
    GPU-A 4 299 500 ghostty 4 G - ghostty
    GPU-A 5 258 500 code 5 G - code
    GPU-A 6 40 500 baidunetdisk 6 G - baidunetdisk
    GPU-A 7 21 500 sunloginclient 7 G - sunloginclient
    GPU-A 8 6 500 sunloginclient 8 G - sunloginclient
    GPU-A 9 22 500 sunloginclient 9 G - sunloginclient
    GPU-A 10 12 500 firefox 10 G - firefox
    GPU-A 11 50 500 nautilus 11 G - nautilus
    """
    let tiny = "GPU-A 42 512 3 train.py 111 C - python"
    let other = "GPU-B 43 850 5 eval.py 112 C+G - python"
    func replay(_ extra: String = "", util: Int = 0, used: Int = 2750, verified: Bool = true) -> [GPUCard] {
        let frame = """
        0, GPU-A, Enabled, \(32101-used), NVIDIA GeForce RTX 5090 D, \(util), \(used), 32607
        1, GPU-B, Enabled, 23373, NVIDIA GeForce RTX 3090 Ti, 0, 716, 24564
        @processes
        \(desktop)
        GPU-B 14 542 45 Xorg 14 G - Xorg
        \(extra)
        @card GPU-A
        @card GPU-B
        \(verified ? "@verified " + boot : "")
        """
        guard case .ok(let cards, _, _) = GPUProbe.sample(frame) else { fatalError("bad fixture") }
        return cards
    }
    let base = replay()
    let load = base[0].workload(host)
    check(load.desktopMiB == 2563 && load.computeMiB == 0 && load.effectiveMiB == 187, "desktop G and known C+G only")
    var judge = GPULoadJudge()
    for i in 0...12 {
        let sample = replay(util: i % 4, used: 2749 + i % 2)
        let verdict = judge.next(cards: sample, previous: i == 0 ? .unknown : .idle, host: host)
        check(verdict == .idle && GPUHostStatus(host: host, load: verdict, cards: sample).displayLabel == (english ? "Idle" : "空闲"),
              "5090 D desktop, default thresholds, frame \(i)")
    }
    check(base[1].idle(on: host) && base[1].availability(host) == available, "3090 Ti desktop remains idle")
    let small = replay(tiny, used: 3262)
    check(judge.next(cards: small, previous: .idle, host: host) == .running &&
          small[0].availability(host) == (english ? "In use" : "使用中") && small[1].availability(host) == available,
          "512 MiB, zero utilization, immediate per-card busy")
    for i in 1...3 {
        check(judge.next(cards: base, previous: i == 1 ? .running : .unknown, host: host) == (i == 3 ? .idle : .unknown),
              "three complete desktop frames after compute \(i)")
    }
    let both = replay(tiny + "\n" + other)
    check(both[1].workload(host).computeMiB == 850 && both[1].busy(on: host), "unlisted C+G remains compute")
    var custom = host
    custom.desktopNames = "python"
    check(small[0].busy(on: custom) && small[0].workload(custom).computeMiB == 1016 && both[1].idle(on: custom),
          "user can add/remove desktop entries, never ignore C")
    let denied = replay(verified: false)
    check(denied[0].availability(host) == (english ? "Processes unavailable" : "无法确认进程") && !denied[0].idle(on: host) &&
          !denied[0].busy(on: host), "incomplete process probe falls back to original thresholds")
    check(replay("GPU-B 1 N/A")[0].snapshot == nil && replay(tiny + "\n" + tiny)[0].snapshot == nil,
          "malformed and duplicate process rows invalidate inventory")
    var calibration = DesktopCalibration()
    check(!calibration.add(small, host: host) && !calibration.add(denied, host: host), "calibration refuses active and incomplete samples")
    var higher = base
    higher[0].snapshot?.processes[0].memoryMiB += 50
    higher[0].memUsed += 50
    check(calibration.add(base, host: host) && calibration.add(higher, host: host) && calibration.add(base, host: host)
          && calibration.peaks == ["GPU-A": 2613, "GPU-B": 542], "independent three-frame desktop peaks")
    custom = host
    custom.baselines = ["GPU-B": 700]
    custom.calibrate(["GPU-A": calibration.peaks["GPU-A"]! + DesktopCalibration.margin])
    check(custom.baselines == ["GPU-A": 2741, "GPU-B": 700] && small[0].workload(custom).effectiveMiB >= 512,
          "apply selected card only, never mask a small process")
    var config = AppSettings()
    config.configuredHosts = [custom]
    let (restored, issues) = Settings.parse(Settings.render(config))
    var saved = restored.hosts[0]
    check(issues.isEmpty && saved.baselines == custom.baselines && saved.desktopSet == host.desktopSet, "calibration persists")
    saved.undoCalibration()
    check(saved.baselines == ["GPU-B": 700] && saved.previousBaselines == nil, "undo calibration after restart")
    let now = Date(timeIntervalSince1970: 1000)
    var journal = TrainingJournal(directory: home, target: host.ssh)
    func tick(_ cards: [GPUCard]) -> [TrainingNotice] {
        journal.tracker.observe(cards, host: host, now: now)
    }
    check(tick(both).isEmpty && journal.tracker.activeCount == 2, "track concurrent jobs separately")
    let remaining = replay(other)
    check(tick(remaining).isEmpty && tick(remaining).isEmpty && tick(denied).isEmpty, "failed query breaks absence streak")
    check(tick(remaining).isEmpty && tick(remaining).isEmpty && journal.tracker.pendingCards == ["GPU-A"],
          "only the released card awaits confirmation")
    journal.save()
    journal = TrainingJournal(directory: home, target: host.ssh)
    check(journal.tracker.activeCount == 2 && journal.tracker.earliest?.startedAt == now && tick(remaining).isEmpty,
          "restart recovers active tasks but discards unconfirmed frames")
    journal.tracker.interrupt()
    check(tick(remaining).isEmpty && tick(remaining).isEmpty, "disconnect resets streak")
    let done = tick(remaining)
    check(done.count == 1 && done[0].outcome == .released && done[0].name.contains("train.py") &&
          journal.tracker.activeCount == 1 && tick(remaining).isEmpty, "first job releases while another keeps running")
    let shared = replay(tiny + "\nGPU-B 42 700 3 train.py 111 C - python")
    var sharedTracker = TrainingTracker()
    _ = sharedTracker.observe(shared, host: host, now: now)
    check(sharedTracker.activeCount == 1, "one job across two cards")
    for _ in 1...4 { check(sharedTracker.observe([base[0]], host: host, now: now).isEmpty, "missing card never finishes job") }
    let reused = replay(tiny.replacingOccurrences(of: "111", with: "112"))
    for _ in 1...2 { _ = sharedTracker.observe(reused, host: host, now: now) }
    let old = sharedTracker.observe(reused, host: host, now: now)
    check(old.count == 1 && sharedTracker.activeCount == 1 && old[0].name.contains("0,1"), "PID reuse and cross-card deduplication")
    var wrapped = TrainingTracker()
    func runFrame(_ record: String, active: Bool = true) -> [TrainingNotice] {
        let worker = active ? "\n" + tiny.replacingOccurrences(of: " C - ", with: " C 100.200 ") : ""
        return wrapped.observe(replay("@run 100 200 100 \(record)" + worker), host: host, now: now)
    }
    check(runFrame("0 0 0 2000").isEmpty && wrapped.activeCount == 1, "zero GPU utilization without heartbeat is not a stall")
    check(runFrame("0 0 100 1000").first?.outcome == .stalled && runFrame("0 0 100 1001").isEmpty, "stall warns once")
    check(runFrame("0 0 1002 1002").isEmpty && runFrame("0 0 1002 1902").first?.outcome == .stalled, "progress rearms stall alert")
    check(runFrame("1903 137 1002 1904", active: false).first?.outcome == .exited(137) && wrapped.activeCount == 0,
          "exit code reports failure once")
    wrapped = try JSONDecoder().decode(TrainingTracker.self, from: JSONEncoder().encode(wrapped))
    check(runFrame("1903 137 1002 1905", active: false).isEmpty, "no duplicate exit after restart")
    var backToBack = TrainingTracker()
    let next = replay(tiny.replacingOccurrences(of: "42 512", with: "45 512"))
    _ = backToBack.observe(small, host: host, now: now)
    for _ in 1...2 { _ = backToBack.observe(next, host: host, now: now) }
    let one = backToBack.observe(next, host: host, now: now)
    for _ in 1...2 { _ = backToBack.observe(base, host: host, now: now) }
    let two = backToBack.observe(base, host: host, now: now)
    check(one.count == 1 && one[0].name.contains("PID 42") && two.count == 1 && two[0].name.contains("PID 45"),
          "back-to-back runs on same card notify separately even without idle interval")
    func outcome(_ id: Int, _ code: Int, _ reason: Int) -> TrainingNotice.Outcome? {
        wrapped.observe(replay("@run \(id) 301 100 101 \(code) 0 \(reason) 102"), host: host, now: now).first?.outcome
    }
    check(outcome(110, 1, 1) == .oom(1) && outcome(111, 2, 2) == .traceback(2), "explicit log evidence disambiguates failures")
    check(outcome(112, 137, 0) == .exited(137) && outcome(113, 0, 1) == .exited(0),
          "no OOM inference from SIGKILL or a recovered error")
    check(replay("@run 100 300 100 105 1 0 9 110")[0].snapshot == nil, "reject invalid launcher reason")
    var idleWatch = TrainingTracker()
    func low(_ seconds: Int, _ data: [GPUCard], enabled: Bool = true) -> [TrainingNotice] {
        idleWatch.observe(data, host: host, now: now.addingTimeInterval(Double(seconds)), watchLowUsage: enabled)
    }
    check(low(0, small, enabled: false).isEmpty && low(901, small, enabled: false).isEmpty,
          "prolonged low usage reminders are opt-in")
    _ = low(902, small)
    _ = low(1801, denied)
    check(low(1802, small).isEmpty && low(2701, small).isEmpty, "missing query resets low usage timer")
    check(low(2702, small).first?.outcome == .lowUsage && low(3000, small).isEmpty, "suspected stall alerts once and never ends job")
    _ = low(3001, replay(tiny, util: 80))
    _ = low(3002, small)
    check(low(3902, small).first?.outcome == .lowUsage, "activity rearms suspected stall")
    check(low(3903, replay("@run 99 100 100 0 0 3900 3903\n" + tiny.replacingOccurrences(of: " C - ", with: " C 99.100 "))).isEmpty,
          "fresh progress is stronger than utilization")
    var noGap = TrainingTracker()
    _ = noGap.observe(small, host: host, now: now, watchLowUsage: true, maxGap: 90)
    check(noGap.observe(small, host: host, now: now.addingTimeInterval(1000), watchLowUsage: true, maxGap: 90).isEmpty,
          "sleep and long gaps cannot count as sustained low use")
    let brief = wrapped.observe(replay("@run 101 300 200 205 0 0 210"), host: host, now: now)
    check(brief.first?.outcome == .exited(0), "explicit completion survives jobs between polls")
}

let processRows = """
42 3072 3723 train.py
72 1024 - python3
42 4096 3723 train.py
bad row
7 0 1 zero
99 N/A 7 gone
11 900 4 /private/path.py --token=secret
"""
let active = GPUProcess.parse(processRows)
check(active.count == 2 && active[0].name == "train.py" && active[0].memoryMiB == 7168,
      "merge same PID across GPUs, ignore invalid and zero memory")
check(active[0].menuLine == "train.py · 7.0 GB · 01:02:03" && active[1].elapsed == nil,
      "compact process row and optional runtime")
check(!AppSettings().archiveEnabled && AppSettings().archiveDirectory.isEmpty, "no archive by default")
let vault = home + "/Research #1"
try fm.createDirectory(atPath: vault, withIntermediateDirectories: false)
func notes() -> [String] {
    (try! fm.contentsOfDirectory(atPath: vault)).filter { $0.hasSuffix(".md") }
}
var archiveSettings = AppSettings()
check(!archiveSettings.notifyLowUsage, "low usage alerts disabled by default")
archiveSettings.notifyLowUsage = true
archiveSettings.archiveEnabled = true
archiveSettings.archiveDirectory = "~/Research #1"
let (parsedArchive, archiveIssues) = Settings.parse(Settings.render(archiveSettings))
check(archiveIssues.isEmpty && parsedArchive.notifyLowUsage && parsedArchive.archiveEnabled && parsedArchive.archiveDirectory == "~/Research #1",
      "archive settings round trip including spaces and #")
let started = Date(timeIntervalSince1970: 1_780_000_000)
let ended = started.addingTimeInterval(90_061)
var run = GPUExperiment(startedAt: started)
run.observe(memoryMiB: 4096, largest: nil)
try run.write(label: "Demo", endedAt: ended, directory: home)
let records = try fm.contentsOfDirectory(atPath: home).filter { $0.hasSuffix(".md") }
check(records.count == 1, "one Markdown file per run")
let recordPath = home + "/" + records[0]
let record = try String(contentsOfFile: recordPath)
let iso = ISO8601DateFormatter()
iso.timeZone = .current
check([iso.string(from: started), iso.string(from: ended), "25:01:01", "4096 MiB", "未知"].allSatisfy(record.contains),
      "local timestamps, duration over 24h and unknown process fallback")
do {
    try run.write(label: "Demo", endedAt: ended, directory: recordPath)
    check(false, "regular file is not a directory")
} catch {
    check(try String(contentsOfFile: recordPath) == record, "write failure leaves existing file untouched")
}

do {
    let spool = home + "/spool"
    let destination = home + "/delayed-vault"
    var queue = ArchiveQueue(directory: spool)
    queue.enqueue(run, label: "demo", end: ended, outcome: "result")
    queue.flush(to: destination)
    check(queue.count == 1 && !fm.fileExists(atPath: destination), "archive failure remains queued without creating a vault")
    queue = ArchiveQueue(directory: spool)
    check(queue.count == 1, "archive outbox survives restart")
    try fm.createDirectory(atPath: destination, withIntermediateDirectories: false)
    let pendingFile = try fm.contentsOfDirectory(atPath: spool).first!
    let collision = destination + "/" + pendingFile
    write("existing note", collision)
    queue.flush(to: destination)
    check(queue.count == 1 && (try? String(contentsOfFile: collision)) == "existing note", "never replace a same-name note")
    try fm.removeItem(atPath: collision)
    try fm.copyItem(atPath: spool + "/" + pendingFile, toPath: collision)
    queue.flush(to: destination)
    queue.flush(to: destination)
    let files = try fm.contentsOfDirectory(atPath: destination)
    check(queue.count == 0 && files.count == 1 && ArchiveQueue(directory: spool).count == 0, "successful retry drains the outbox exactly once")
}
var incomplete = GPULoadJudge()
_ = incomplete.next(cards: cards(2, 500, lastUtil: 85), previous: .unknown, host: host)
let duplicate = Array(repeating: cards(1, 500)[0], count: 2)
check(incomplete.next(cards: duplicate, previous: .running, host: host) == .failed, "duplicate GPU index")
check(incomplete.next(cards: [], previous: .failed, host: host) == .failed, "no cards is not idle")
var settings = AppSettings()
settings.sshPath = home + "/mock-ssh"
settings.tailscaleCLI = home + "/mock-tailscale"
settings.rustDeskApp = home + "/missing.app"
settings.rustDeskConfigDir = home + "/missing"
settings.configuredHosts = [host]
settings.archiveDirectory = "~/Research #1"
settings.gpuKeepAlive = false
settings.gpuInterval = 60
settings.pollInterval = 60
Settings.save(settings)
let program = """
#!/bin/sh
echo $$ >> "$HOME/runs"
case "$(cat "$HOME/mode")" in
  busy) echo '0, A, 1, 500, 16000'; echo '1, B, 80, 9000, 16000'
        echo '@processes'; echo '42 7000 3723 train.py' ;;
  limited) echo '0, A, 1, 500, 16000'; echo '1, B, 85, 4000, 16000'
           echo '@processes'; echo 'permission denied' ;;
  idle) echo '0, A, 1, 500, 16000'; echo '1, B, 0, 500, 16000' ;;
  partial) echo '0, A, 0, 500, 16000' ;;
  error) echo "private-error" >&2; exit 127 ;;
  offline) echo "private-offline" >&2; exit 255 ;;
  retry) echo idle > "$HOME/mode"; exit 255 ;;
  disconnect)
    echo '0, A, 75, 7000, 16000'; echo '@end'
    echo '0, A, 0, 500, 16000'; echo '@end'
    echo '0, A, 0, 500, 16000'; echo '@end'
    echo reconnect > "$HOME/mode"
    sleep 1
    exit 255 ;;
  reconnect) echo '0, A, 0, 500, 16000'; echo '@end'; exec /bin/sleep 30 ;;
  sleep) exec /bin/sleep 30 ;;
  stream) echo '0, A, 75, 7000, 16000'; echo '@processes'
          sleep 0.5; echo '42 6500 3 stream.py'; echo '@end'; exec /bin/sleep 30 ;;
esac
"""
func executable(_ file: String, _ contents: String) {
    write(contents, file)
    try! fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file)
}
// 在本机执行实际生成的远端 sh 脚本，只有驱动、Linux ps 和超时工具是替身。
let demoGPU = GPUHost(label: "Demo", ssh: "demo", nvidiaSmi: "~/mock smi")
executable(home + "/mock smi", """
#!/bin/sh
case "$1" in
  --query-gpu=*) echo '0, A, 75, 7000, 16000' ;;
  --query-compute-apps=*)
    test ! -f "$HOME/deny" || exit 1
    echo '42, 3000, /opt/bin/python3'
    echo '42, 2000, /opt/bin/python3'
    echo '53, 700, /opt/bin/python'
    echo '61, 450, /opt/bin/runner'
    echo '75, 400, /opt/bin/python'
    ;;
  *) exit 2 ;;
esac
""")
executable(home + "/ps", """
#!/bin/sh
case "$3" in
  42) echo '  3723 /opt/bin/python3 -u /work/train.py --token=secret' ;;
  53) echo '    12 python -m team.eval --key secret' ;;
  75) echo '    10 python -c print(secret) /work/secret.py' ;;
  *) exit 1 ;;
esac
""")
executable(home + "/timeout", "#!/bin/sh\nshift 3\nexec \"$@\"")
let remote = "export PATH=\"$HOME:$PATH\"\n" + GPUProbe.sampleCommand(host: demoGPU)
let response = Shell.run("/bin/sh", ["-c", remote])
check(response.ok && !response.out.contains("secret") && !response.out.contains("/work/"),
      "remote script strips paths, options and inline code")
if case .ok(let data, let processes, _) = GPUProbe.sample(response.out) {
    check(data.count == 1 && processes.map(\.name) == ["train.py", "team.eval", "runner", "python"]
          && processes[0].memoryMiB == 5000 && processes[0].elapsed == 3723 && processes[2].elapsed == nil,
          "remote script handles multi-GPU Python, modules and restricted ps")
} else { check(false, "remote script returns GPU cards") }
write("", home + "/deny")
let denied = Shell.run("/bin/sh", ["-c", remote])
check(denied.ok && denied.out.contains("7000") && !denied.out.contains("train.py"), "denied compute query preserves GPU data")
try fm.removeItem(atPath: home + "/deny")
let missingGPU = GPUHost(label: "Demo", ssh: "demo", nvidiaSmi: "~/does-not-exist")
check(Shell.run("/bin/sh", ["-c", GPUProbe.sampleCommand(host: missingGPU)]).status == 127,
      "optional process query cannot mask the primary query failure")
do {
    let boot = "00000000-0000-4000-8000-000000000001"
    let proc = home + "/proc/"
    let runs = home + "/.local/state/nodebar/runs/"
    try fm.createDirectory(atPath: proc + "sys/kernel/random", withIntermediateDirectories: true)
    try fm.createDirectory(atPath: runs, withIntermediateDirectories: true)
    write(boot + "\n", proc + "sys/kernel/random/boot_id")
    write("99 456 100 0 0 0\n", runs + boot + ".99.456.run")
    for pid in [1, 42, 99] {
        try fm.createDirectory(atPath: proc + "\(pid)", withIntermediateDirectories: true)
        write("\(pid) (demo task) S \(pid == 42 ? 99 : 1) " + String(repeating: "0 ", count: 17) +
              "\(pid == 99 ? 456 : 123)\n", proc + "\(pid)/stat")
    }
    let xmlGPU = GPUHost(label: "Demo", ssh: "demo", nvidiaSmi: "~/xml-smi")
    executable(home + "/xml-smi", """
    #!/bin/sh
    case "$1" in
      --query-gpu=*) echo '0, GPU-A, Enabled, 12500, Demo, 0, 2000, 16000' ;;
      -q) cat <<'XML'
    <gpu id="0">
    <uuid>GPU-A</uuid>
    <processes>
    <process_info>
    <pid>1</pid>
    <type>G</type>
    <process_name>/opt/code --secret=private</process_name>
    <used_memory>1200 MiB</used_memory>
    </process_info>
    <process_info>
    <pid>42</pid>
    <type>C</type>
    <process_name>/opt/python</process_name>
    <used_memory>512 MiB</used_memory>
    </process_info>
    </processes>
    </gpu>
    XML
    ;;
    esac
    """)
    let script = "export PATH=\"$HOME:$PATH\"\n" + GPUProbe.sampleCommand(host: xmlGPU)
        .replacingOccurrences(of: "/proc/", with: proc)
    let output = Shell.run("/bin/sh", ["-c", script])
    guard case .ok(let cards, _, _) = GPUProbe.sample(output.out) else { fatalError("XML probe failed") }
    let sample = cards[0].workload(host)
    check(output.ok && !output.out.contains("secret") && sample.desktopMiB == 1200 &&
          sample.jobs.first?.name == "train.py" && sample.jobs.first?.owner == "99.456",
          "actual XML shell protocol, sanitized names, PID ancestry, launcher identity")
    write("1\n", runs + boot + ".101.345.reason")
    let recent = Int(Date().timeIntervalSince1970) - 10
    write("101 345 \(recent) \(recent + 2) 1 0\n", runs + boot + ".101.345.run")
    let evidence = Shell.run("/bin/sh", ["-c", script])
    check(evidence.out.contains("@run 101 345 \(recent) \(recent + 2) 1 0 1 "), "launcher OOM flag crosses the actual SSH sampling protocol")
    try fm.removeItem(atPath: proc + "42/stat")
    let raced = Shell.run("/bin/sh", ["-c", script])
    check(raced.ok && !raced.out.contains("@verified"), "vanishing PID cannot complete a query")
}
let streamSSH = home + "/stream-ssh"
executable(streamSSH, """
#!/bin/sh
export PATH="$HOME:$PATH"
for command do :; done
exec /bin/sh -c "$command"
""")
var streamSettings = settings
streamSettings.sshPath = streamSSH
var frames = 0
let stream = GPUStream(host: demoGPU, interval: 1, settings: streamSettings) { result in
    if case .ok(_, let processes, _) = result, processes.first?.name == "train.py" {
        DispatchQueue.main.async { frames += 1 }
    }
}
stream.start()
check(wait(5) { frames >= 2 } && stream.connects == 1, "two actual remote loop frames share a single connection")
stream.stop()
executable(settings.sshPath, program)
func selectMode(_ mode: String) { write(mode, home + "/mode") }
func launches() -> [Int32] {
    let contents = (try? String(contentsOfFile: home + "/runs")) ?? ""
    return contents.split(separator: "\n").compactMap { Int32($0) }
}

var watcher = GPUWatcher()
var updates = 0
var finished = 0
var latest: [GPUHostStatus] = []
watcher.onUpdate = { values in updates += 1; latest = values }
watcher.onEvent = { event in if case .experimentFinished = event { finished += 1 } }
selectMode("busy")
watcher.start()
check(wait { latest.first?.load == .running }, "busy sample through mock SSH")
check(latest.first?.processes.first?.name == "train.py" && launches().count == 1,
      "processes carried by the original SSH probe")
check(!Diagnostics.gpu(settings: settings, statuses: latest).contains("train.py"), "no process names in diagnostics")

func sample(_ mode: String, _ expected: GPULoad, _ events: Int) {
    let before = updates
    selectMode(mode)
    watcher.probeNow()
    check(wait(6) { updates > before && finished >= events } &&
          latest.first?.load == expected && finished == events, "\(mode) → \(expected.label), finished=\(events)")
}

sample("limited", .running, 0)
check(latest.first?.processes.isEmpty == true, "no stale processes on permission failure")
sample("offline", .offline, 0)
sample("idle", .unknown, 0)
sample("idle", .unknown, 0)
sample("retry", .unknown, 0)
sample("partial", .failed, 0)
sample("error", .failed, 0)
let diagnostic = Diagnostics.report(snapshot: Snapshot(peerLabel: "private-name", peerIP: "192.0.2.1",
                                    state: .unavailable("private-error")), statuses: latest)
let saved = UserDefaults.standard.string(forKey: "gpuDiagnostics") ?? ""
check(!saved.isEmpty && !["private", "192.0.2.1", home, "SSH_AUTH_SOCK", "mock-ssh"].contains {
    diagnostic.contains($0) || saved.contains($0)
}, "clipboard and persisted diagnostics redact identifiers and raw errors")
sample("idle", .unknown, 0)
sample("idle", .unknown, 0)
sample("idle", .idle, 1)
sample("idle", .idle, 1)
check(notes().isEmpty, "archive disabled")

func verifyPause() {
    let pid = launches().last!
    let count = launches().count
    let before = updates
    Settings.setValue("关", forKey: "启用监控", inSection: "GPU 监控")
    check(wait { updates > before && latest.isEmpty && kill(pid, 0) != 0 }, "pause stops the live SSH process")
    watcher.probeNow()
    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
    check(launches().count == count && finished == 1 && !Settings.current.gpuMonitoring,
          "refresh or wake cannot override pause")
}
selectMode("sleep")
let count = launches().count
watcher.probeNow()
check(wait { launches().count > count }, "one-shot process started")
verifyPause()
selectMode("stream")
settings.gpuKeepAlive = true
UserDefaults.standard.set(false, forKey: "showGPU")
Settings.save(settings)
check(wait { latest.first?.load == .running }, "resume streaming while GPU display hidden")
check(latest.first?.processes.first?.name == "stream.py", "delayed process data belongs to the same stream frame")
verifyPause()
selectMode("disconnect")
let reconnectStart = launches().count
Settings.setValue("开", forKey: "启用监控", inSection: "GPU 监控")
check(wait(8) { launches().count >= reconnectStart + 2 && latest.first?.load == .unknown }, "stream reconnected")
RunLoop.main.run(until: Date().addingTimeInterval(0.8))
check(finished == 1 && latest.first?.load == .unknown, "no completion across a silent reconnect")
verifyPause()
watcher.stop()
let paused = GPUWatcher()
let stoppedCount = launches().count
paused.start()
paused.probeNow()
RunLoop.main.run(until: Date().addingTimeInterval(0.4))
paused.stop()
check(launches().count == stoppedCount, "pause survives relaunch")

Settings.setValue("开", forKey: "启用监控", inSection: "GPU 监控")
check(Settings.current.gpuMonitoring && Settings.current.hosts.count == 1, "resume keeps hosts")
settings.gpuKeepAlive = false
settings.archiveEnabled = true
settings.notifyExperimentDone = false
Settings.save(settings)
selectMode("idle")
latest = []
watcher = GPUWatcher()
watcher.onUpdate = { values in updates += 1; latest = values }
watcher.onEvent = { event in if case .experimentFinished = event { finished += 1 } }
watcher.start()
check(wait { latest.first?.load == .idle } && notes().isEmpty, "no archive on cold idle")
sample("busy", .running, 1)
sample("limited", .running, 1)
sample("idle", .unknown, 1)
sample("partial", .failed, 1)
sample("idle", .unknown, 1)
sample("idle", .unknown, 1)
sample("offline", .offline, 1)
sample("idle", .unknown, 1)
sample("idle", .unknown, 1)
check(notes().isEmpty, "partial and disconnected samples cannot archive")
sample("idle", .idle, 2)
sample("idle", .idle, 2)
check(wait { notes().count == 1 }, "one note on confirmed completion with notifications off")
let note = try String(contentsOfFile: vault + "/" + notes()[0])
check(["private-label", "train.py", "9500 MiB", "开始", "结束", "总耗时"].allSatisfy(note.contains)
      && !note.contains("private-target") && !note.contains(home), "record includes peak and alias only")
sample("busy", .running, 2)
for _ in 1...2 { sample("idle", .unknown, 2) }
sample("idle", .idle, 3)
check(wait { notes().count == 2 }, "next run has its own note")
var pendingArchiveCount = 0
watcher.onArchivePending = { pendingArchiveCount = $0 }
settings.archiveDirectory = vault + "/missing"
Settings.save(settings)
sample("limited", .running, 3)
for _ in 1...2 { sample("idle", .unknown, 3) }
sample("idle", .idle, 4)
sample("idle", .idle, 4)
check(wait { pendingArchiveCount == 1 }, "missing vault publishes a pending count to the menu")
check(!fm.fileExists(atPath: settings.archiveDirectory) && notes().count == 2, "missing directory does not create files or repeat events")
settings.archiveDirectory = vault
Settings.save(settings)
check(wait { pendingArchiveCount == 0 && notes().count == 3 } && finished == 4, "changing to an available vault retries without duplicate notification")
watcher.stop()
do {
    let cardData = """
    0, GPU-A, Enabled, 27500, Demo, 0, 2750, 32607
    @processes
    GPU-A 1 2500 12 Xorg 111 G - Xorg
    """
    let seal = "\n@card GPU-A\n@verified 00000000-0000-4000-8000-000000000002\n"
    let running = cardData + "\nGPU-A 42 512 3 train.py 222 C - python" + seal
    executable(settings.sshPath, "#!/bin/sh\ncat \"$HOME/frame\"")
    write(running, home + "/frame")
    settings.archiveEnabled = false
    Settings.save(settings)
    watcher = GPUWatcher()
    latest = []
    var notices: [TrainingNotice] = []
    watcher.onEvent = { if case let .training(_, notice) = $0 { notices.append(notice) } }
    watcher.onUpdate = { latest = $0; updates += 1 }
    watcher.start()
    check(wait { latest.first?.busySince != nil }, "watcher starts per-process experiment")
    let firstStart = latest.first?.busySince
    settings.configuredHosts[0].vramIdleGb = 2.6
    Settings.save(settings)
    check(wait { latest.first?.host.vramIdleGb == 2.6 && latest.first?.load == .running }
          && latest.first?.busySince == firstStart, "threshold hot reload preserves experiment start")
    func feed(_ data: String) {
        let before = updates
        write(data, home + "/frame")
        watcher.probeNow()
        precondition(wait { updates > before })
    }
    for _ in 1...3 { feed(cardData) }
    check(notices.isEmpty && latest.first?.busySince == firstStart, "query failure retains watcher experiment")
    feed(cardData + seal)
    let confirming = AppLanguage.current == .english ? "Confirming…" : "确认中…"
    check(latest.first?.cards.first?.availability(host) == confirming, "no premature per-card availability")
    for _ in 1...2 { feed(cardData + seal) }
    check(wait { notices.count == 1 } && notices.first?.experiment.startedAt == firstStart &&
          latest.first?.load == .idle, "watcher confirms release once after recovery")
    watcher.stop()
}
let cli = settings.tailscaleCLI!
let monitor = LinkMonitor()
var snapshot = Snapshot()
var refreshes = 0
monitor.onUpdate = { value in
    if value.state.kind != "probing" { snapshot = value; refreshes += 1 }
}
monitor.start()
check(wait { refreshes > 0 } && snapshot.state.kind == "notInstalled", "missing CLI")
func refresh(_ body: String, _ kind: String) {
    let before = refreshes
    executable(cli, "#!/bin/sh\n" + body)
    monitor.probeNow()
    check(wait { refreshes > before } && snapshot.state.kind == kind, "link → \(kind)")
}
let valid = """
if [ "$1" = ping ]; then
    echo 'pong from demo (192.0.2.1) via DERP(test) in 50ms'
    echo 'pong from demo (192.0.2.1) via 192.0.2.2:8080 in 5ms'
else
    echo '{"Peer":{"demo":{"Online":true,"TailscaleIPs":["192.0.2.1"],"HostName":"demo"}}}'
fi
"""
monitor.pinnedPeerIP = "192.0.2.1"
refresh(valid, "direct")
monitor.pinnedPeerIP = "192.0.2.2"
refresh(valid, "unavailable")
check(snapshot.peer == nil && !snapshot.state.isDirect, "missing pinned target never reuses previous route")
monitor.pinnedPeerIP = "192.0.2.1"
refresh("exit 1", "unavailable")
check(snapshot.history?.online == 1 && snapshot.peers.isEmpty && snapshot.peerIP.isEmpty, "history never becomes live data")
refresh("echo 'not JSON'", "unavailable")
refresh("echo '{\"BackendState\":\"Stopped\",\"Peer\":{}}'", "unavailable")
refresh("echo '{\"Peer\":{}}'", "noPeers")
check(snapshot.history == nil && snapshot.peers.isEmpty, "empty success clears history")
monitor.pinnedPeerIP = ""
refresh(valid, "idle")
monitor.stop()
print("All \(passed) checks passed")
