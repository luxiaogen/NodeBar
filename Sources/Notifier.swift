import Foundation
import UserNotifications

/// 系统通知。只有以 .app 形式运行时才可用（命令行直接跑二进制没有 bundle，
/// 调 UNUserNotificationCenter 会直接崩溃），此时退化为打印到终端。
enum Notifier {
    static var available: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundlePath.hasSuffix(".app")
    }

    static func requestAuthorization() {
        guard available else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func post(title: String, body: String) {
        guard available else {
            print("[通知] \(title)：\(body)")
            return
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}

enum Format {
    /// 时长：`2 小时 13 分` / `5 分钟` / `不到 1 分钟`。
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 1 { return "不到 1 分钟" }
        if minutes < 60 { return "\(minutes) 分钟" }
        let hours = minutes / 60
        if hours < 24 { return minutes % 60 == 0 ? "\(hours) 小时" : "\(hours) 小时 \(minutes % 60) 分" }
        return "\(hours / 24) 天 \(hours % 24) 小时"
    }

    /// 相对时间：`刚刚` / `12 秒前` / `3 分钟前`。
    static func ago(_ date: Date, now: Date = Date()) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        if seconds < 3 { return "刚刚" }
        if seconds < 60 { return "\(seconds) 秒前" }
        if seconds < 3600 { return "\(seconds / 60) 分钟前" }
        return "\(seconds / 3600) 小时前"
    }

    static func gb(_ mib: Double) -> String { String(format: "%.1f", mib / 1024) }

    /// 菜单栏上的短显存值：`1.5G` / `24G`。
    static func shortGB(_ mib: Double) -> String {
        let value = mib / 1024
        return value < 10 ? String(format: "%.1fG", value) : "\(Int(value.rounded()))G"
    }

    /// 单引号包裹，供写入 shell 脚本。
    static func shellQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
