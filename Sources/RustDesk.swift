import Foundation

/// RustDesk 会话的传输方式。
enum RDSessionKind {
    /// 直连（对端 21118 端口 / Tailscale 内网地址），属于"不经中继"。
    case direct
    /// 经 hbbr 中继（默认 21117 端口，可在设置里改）。
    case relay
    /// 仅是 ID/心跳服务器连接（21116），不构成一次远程会话。
    case idServer

    var label: String {
        switch self {
        case .direct: return L("直连")
        case .relay: return L("中继")
        case .idServer: return L("ID 服务器")
        }
    }
}

struct RDSession {
    var remoteHost: String
    var remotePort: Int
    var kind: RDSessionKind
}

enum RustDesk {
    /// 来自设置「RustDesk 配置目录」。
    static var configDir: String { Settings.current.resolvedRustDeskConfigDir }

    /// 判断是否为 Tailscale CGNAT 地址段 100.64.0.0/10。
    static func isTailscaleIP(_ address: String) -> Bool {
        let parts = address.split(separator: ".")
        guard parts.count == 4,
              let first = Int(parts[0]), let second = Int(parts[1]),
              Int(parts[2]) != nil, Int(parts[3]) != nil
        else { return false }
        return first == 100 && second >= 64 && second <= 127
    }

    /// 读取 RustDesk 当前已建立的 TCP 连接，识别会话类型。
    /// 直连会话指向对端 `<IP>:21118`（或任意 Tailscale 地址）；中继会话指向 hbbr `:21117`。
    ///
    /// 注意两个易错点：
    /// 1. lsof 的 `-c` 与 `-i` 之间默认是"或"关系，必须显式加 `-a` 才是"与"，否则会把全系统连接都列出来。
    /// 2. `pgrep -f rustdesk` 会误匹配路径里含 rustdesk 的其它进程，因此匹配 RustDesk.app 可执行文件路径。
    static func sessions() -> [RDSession] {
        let pids = rustDeskPIDs()
        guard !pids.isEmpty else { return [] }

        let result = Shell.run(
            "/usr/sbin/lsof",
            ["-n", "-P", "-a", "-p", pids.joined(separator: ","), "-iTCP", "-sTCP:ESTABLISHED", "-Fn"],
            timeout: 6
        )
        guard result.ok else { return [] }

        var found: [RDSession] = []
        for rawLine in result.out.split(separator: "\n") {
            guard rawLine.hasPrefix("n") else { continue }
            let name = String(rawLine.dropFirst())
            guard let arrow = name.range(of: "->") else { continue }
            let remote = String(name[arrow.upperBound...])
            guard let endpoint = parseEndpoint(remote) else { continue }
            guard !endpoint.host.hasPrefix("127."), endpoint.host != "::1" else { continue }
            found.append(RDSession(
                remoteHost: endpoint.host,
                remotePort: endpoint.port,
                kind: classify(host: endpoint.host, port: endpoint.port)
            ))
        }

        // 同一目标只保留一条，并按"直连优先"排序，便于上层直接取首个。
        var unique: [String: RDSession] = [:]
        for session in found {
            let key = "\(session.remoteHost):\(session.remotePort)"
            if let existing = unique[key] {
                if existing.kind == .idServer && session.kind != .idServer { unique[key] = session }
            } else {
                unique[key] = session
            }
        }
        return unique.values.sorted { lhs, rhs in
            let rank: (RDSessionKind) -> Int = { kind in
                switch kind {
                case .direct: return 0
                case .relay: return 1
                case .idServer: return 2
                }
            }
            return rank(lhs.kind) < rank(rhs.kind)
        }
    }

    private static func rustDeskPIDs() -> [String] {
        // 用应用内可执行文件目录作匹配串：pgrep -f 若只写 rustdesk 会误中路径里带它的其它进程。
        let app = Settings.current.resolvedRustDeskApp
        let marker = (app.hasSuffix("/") ? app : app + "/") + "Contents/MacOS/"
        let result = Shell.run("/usr/bin/pgrep", ["-f", marker], timeout: 4)
        guard result.ok || !result.out.isEmpty else { return [] }
        return result.out
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private static func classify(host: String, port: Int) -> RDSessionKind {
        // 指向 Tailscale 地址必然是直连，与端口无关。
        if isTailscaleIP(host) { return .direct }
        let settings = Settings.current
        if port == settings.rustDeskDirectPort { return .direct }
        if port == settings.rustDeskRelayPort { return .relay }
        return .idServer
    }

    private static func parseEndpoint(_ text: String) -> (host: String, port: Int)? {
        // IPv6 形式：[fd7a:115c:a1e0::1]:56789
        if text.hasPrefix("[") {
            guard let close = text.lastIndex(of: "]") else { return nil }
            let host = String(text[text.index(after: text.startIndex)..<close])
            let portText = text[text.index(after: close)...].drop(while: { $0 == ":" })
            guard let port = Int(portText) else { return nil }
            return (host, port)
        }
        guard let colon = text.lastIndex(of: ":") else { return nil }
        let host = String(text[..<colon])
        guard let port = Int(text[text.index(after: colon)...]) else { return nil }
        return (host, port)
    }

    /// RustDesk 上次连接的远端地址，记录在 RustDesk_local.toml。
    /// 注意它可能是纯数字 ID 而非 IP。
    static func lastRemoteID() -> String? {
        let path = configDir + "/RustDesk_local.toml"
        guard let content = try? String(contentsOfFile: path, encoding: .utf8) else { return nil }
        return TOMLText.tomlValue(in: content, key: "remote_id")
    }

    /// 最近连接过的 Tailscale 地址：取 peers/ 目录中 mtime 最新的 100.x 记录。
    /// 空闲时用它作为默认展示目标，比 remote_id 更贴合"我平时连的是这台机器"。
    static func recentTailscalePeerIP() -> String? {
        let directory = configDir + "/peers"
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory) else { return nil }
        var best: (ip: String, date: Date)?
        for name in names where name.hasSuffix(".toml") {
            let ip = String(name.dropLast(".toml".count))
            guard isTailscaleIP(ip) else { continue }
            let path = directory + "/" + name
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
                  let modified = attributes[.modificationDate] as? Date
            else { continue }
            if best == nil || modified > best!.date { best = (ip, modified) }
        }
        return best?.ip
    }

    /// 读取某个 peer 的别名与信息（peers/<id>.toml）。
    static func peerInfo(for id: String) -> (alias: String?, hostname: String?, platform: String?) {
        let path = configDir + "/peers/\(id).toml"
        guard let content = try? String(contentsOfFile: path, encoding: .utf8) else {
            return (nil, nil, nil)
        }
        return (
            TOMLText.tomlValue(in: content, key: "alias"),
            TOMLText.tomlValue(in: content, key: "hostname"),
            TOMLText.tomlValue(in: content, key: "platform")
        )
    }

    /// 自建/官方服务器地址，用于在菜单中说明中继目标。
    static func serverInfo() -> (rendezvous: String?, relay: String?) {
        let path = configDir + "/RustDesk2.toml"
        guard let content = try? String(contentsOfFile: path, encoding: .utf8) else { return (nil, nil) }
        return (
            TOMLText.tomlValue(in: content, key: "rendezvous_server"),
            TOMLText.tomlValue(in: content, key: "relay-server")
        )
    }
}
