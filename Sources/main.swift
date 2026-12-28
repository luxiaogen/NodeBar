import Cocoa

// 纯示例渲染无需读取或迁移真实主机。
let titlePreview = CommandLine.arguments.contains("--title-preview")
let showGuide = !titlePreview && Settings.needsFirstRunGuide
if !titlePreview { Settings.load() }

if CommandLine.arguments.contains("--prefs-preview") {
    runPreferencesPreview()
    exit(0)
}

if CommandLine.arguments.contains("--config") {
    runSaveRoundTrip()
    runConfigTest()
    exit(0)
}

if CommandLine.arguments.contains("--selftest") {
    runSelfTest()
    exit(0)
}

if CommandLine.arguments.contains("--gpu") {
    runGPUTest()
    exit(0)
}

if titlePreview {
    runTitlePreview()
    exit(0)
}

if CommandLine.arguments.contains("--watch") {
    let index = CommandLine.arguments.firstIndex(of: "--watch")!
    let seconds = CommandLine.arguments.count > index + 1
        ? (TimeInterval(CommandLine.arguments[index + 1]) ?? 20)
        : 20
    runWatch(seconds: seconds)
    exit(0)
}

if CommandLine.arguments.contains("--trace") {
    runTrace()
}

if CommandLine.arguments.contains("--diag") {
    runDiagnose()
}

if let old = UserDefaults(suiteName: "com.luxiaogen.linkstatus") {
    Settings.migratePreferences(from: old, to: .standard)
}
let application = NSApplication.shared
let appDelegate = AppDelegate()
appDelegate.showGuideOnLaunch = showGuide
application.delegate = appDelegate
application.setActivationPolicy(.accessory)
application.run()
