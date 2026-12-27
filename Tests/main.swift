import Foundation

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

Settings.load()
check(Settings.current.hosts.isEmpty && Settings.current.sshTerminal == .terminal, "empty start and Terminal")
check(Settings.path.hasSuffix("/NodeBar/设置.txt"), "NodeBar settings directory")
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
Settings.load()
check(Settings.current.hosts.first?.ssh == "sample" && Settings.current.gpuInterval == 40 &&
      fm.fileExists(atPath: legacy + "/gpu-hosts.json"), "legacy JSON without rewriting original")

let old = UserDefaults(suiteName: "test.old")!
let new = UserDefaults(suiteName: "test.new")!
new.set("memory", forKey: "ringMetric")
old.set("utilization", forKey: "ringMetric")
old.set(false, forKey: "showGPU")
old.set("private", forKey: "gpuDiagnostics")
old.set("private", forKey: "menuTrace")
Settings.migratePreferences(from: old, to: new)
check(new.object(forKey: "showGPU") as? Bool == false && new.string(forKey: "gpuDiagnostics") == nil &&
      new.string(forKey: "menuTrace") == nil, "only migrate display and monitoring preferences")

check(new.string(forKey: "ringMetric") == "memory", "existing NodeBar display settings win")
old.set(true, forKey: "showGPU")
Settings.migratePreferences(from: old, to: new)
check(!new.bool(forKey: "showGPU"), "preference migration runs once")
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
settings.gpuKeepAlive = false
settings.gpuInterval = 60
settings.pollInterval = 60
Settings.save(settings)
let program = """
#!/bin/sh
echo $$ >> "$HOME/runs"
case "$(cat "$HOME/mode")" in
  busy) echo '0, A, 1, 500, 16000'; echo '1, B, 80, 9000, 16000' ;;
  idle) echo '0, A, 1, 500, 16000'; echo '1, B, 0, 500, 16000' ;;
  partial) echo '0, A, 0, 500, 16000' ;;
  error) echo "private-error" >&2; exit 127 ;;
  offline) echo "private-offline" >&2; exit 255 ;;
  retry) echo idle > "$HOME/mode"; exit 255 ;;
  disconnect)
    echo '0, A, 75, 7000, 16000'
    echo '0, A, 0, 500, 16000'
    echo '0, A, 0, 500, 16000'
    echo reconnect > "$HOME/mode"
    sleep 1
    exit 255 ;;
  reconnect) echo '0, A, 0, 500, 16000'; exec /bin/sleep 30 ;;
  sleep) exec /bin/sleep 30 ;;
  stream) echo '0, A, 75, 7000, 16000'; exec /bin/sleep 30 ;;
esac
"""
func executable(_ file: String, _ contents: String) {
    write(contents, file)
    try! fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file)
}
executable(settings.sshPath, program)
func selectMode(_ mode: String) { write(mode, home + "/mode") }
func launches() -> [Int32] {
    let contents = (try? String(contentsOfFile: home + "/runs")) ?? ""
    return contents.split(separator: "\n").compactMap { Int32($0) }
}

let watcher = GPUWatcher()
var updates = 0
var finished = 0
var latest: [GPUHostStatus] = []
watcher.onUpdate = { values in updates += 1; latest = values }
watcher.onEvent = { event in if case .experimentFinished = event { finished += 1 } }
selectMode("busy")
watcher.start()
check(wait { latest.first?.load == .running }, "busy sample through mock SSH")

func sample(_ mode: String, _ expected: GPULoad, _ events: Int) {
    let before = updates
    selectMode(mode)
    watcher.probeNow()
    check(wait(6) { updates > before && finished >= events } &&
          latest.first?.load == expected && finished == events, "\(mode) → \(expected.label), finished=\(events)")
}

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
