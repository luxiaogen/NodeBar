import Foundation

/// Tailscale 节点（来自 `tailscale status --json` 的 Peer 字段）。
struct TailPeer {
    var id: String = ""
    var hostName: String = ""
    var dnsName: String = ""
    var os: String = ""
    var ips: [String] = []
    var online: Bool = false
    var relay: String = ""
    var curAddr: String = ""
    var rx: Double = 0
    var tx: Double = 0
    var lastHandshake: String = ""

    /// 优先返回 IPv4（Tailscale 100.x 地址）。
    var ip4: String {
        ips.first(where: { $0.contains(".") }) ?? ips.first ?? ""
    }

    /// MagicDNS 首段，例如 `gpu.example.ts.net` -> `gpu`。
    var shortName: String {
        guard !dnsName.isEmpty else { return hostName }
        return String(dnsName.split(separator: ".").first ?? "")
    }
}

/// 一次 `tailscale ping` 的判定结果。
enum TailRoute {
    /// 已建立 P2P 直连路径（打洞成功），endpoint 形如 `192.0.2.1:41641`。
    case direct(endpoint: String, ms: Int?)
    /// 仍走 DERP 中继，region 为 DERP 区域码（如 hkg / tok / sfo）。
    case relay(region: String, ms: Int?)
    case failed(String)
}

enum Tailscale {
    /// GUI 进程 PATH 极简，必须用绝对路径；按优先级探测可用 CLI。
    static let candidates = [
        "/opt/homebrew/bin/tailscale",
        "/usr/local/bin/tailscale",
        "/Applications/Tailscale.app/Contents/MacOS/tailscale",
        "/Applications/Tailscale.app/Contents/MacOS/Tailscale",
    ]

    /// 设置里指定了路径就只用它（写错时如实报「未找到」，不悄悄换成别的）；「自动」则按优先级探测。
    static var binary: String? {
        if let custom = Settings.current.tailscaleCLI {
            let path = NSString(string: custom).expandingTildeInPath
            return FileManager.default.isExecutableFile(atPath: path) ? path : nil
        }
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    enum StatusError: Error {
        case missing
        case failed(String)
    }

    /// 有效的空列表必须与命令失败分开，只有前者能清空历史记录。
    static func peers() -> Result<[TailPeer], StatusError> {
        guard let bin = binary else { return .failure(.missing) }
        let result = Shell.run(bin, ["status", "--json"], timeout: 6)
        guard result.ok else {
            return .failure(.failed(result.timedOut ? "Tailscale 查询超时" : "Tailscale 状态获取失败"))
        }
        guard let root = try? JSONSerialization.jsonObject(with: Data(result.out.utf8)) as? [String: Any] else {
            return .failure(.failed("无法解析 Tailscale 状态"))
        }
        if let state = root["BackendState"] as? String, state != "Running" {
            return .failure(.failed("Tailscale 未连接"))
        }
        guard let peerMap = root["Peer"] as? [String: [String: Any]] else {
            return .failure(.failed("Tailscale 缺少节点数据"))
        }

        var list: [TailPeer] = []
        for item in peerMap.values {
            var peer = TailPeer()
            peer.id = item["ID"] as? String ?? ""
            peer.hostName = item["HostName"] as? String ?? ""
            peer.dnsName = item["DNSName"] as? String ?? ""
            peer.os = item["OS"] as? String ?? ""
            peer.ips = item["TailscaleIPs"] as? [String] ?? []
            peer.online = item["Online"] as? Bool ?? false
            peer.relay = item["Relay"] as? String ?? ""
            peer.curAddr = item["CurAddr"] as? String ?? ""
            peer.rx = (item["RxBytes"] as? NSNumber)?.doubleValue ?? 0
            peer.tx = (item["TxBytes"] as? NSNumber)?.doubleValue ?? 0
            peer.lastHandshake = item["LastHandshake"] as? String ?? ""
            guard !peer.ip4.isEmpty, item["Online"] is Bool else {
                return .failure(.failed("Tailscale 节点数据不完整"))
            }
            list.append(peer)
        }
        return .success(list.sorted { $0.shortName.localizedStandardCompare($1.shortName) == .orderedAscending })
    }

    /// 权威探测：`tailscale ping` 会打印每个响应实际走的路径。
    /// 首包几乎必定走 DERP，直连路径建立后才会出现 `via <公网IP:端口>`，
    /// 因此判断依据是"是否出现过直连响应"，而不是第一行。
    static func ping(_ target: String, count: Int, timeout: TimeInterval) -> TailRoute {
        guard let bin = binary else { return .failed("未找到 tailscale 命令") }
        let result = Shell.run(bin, ["ping", "--c", String(count), target], timeout: timeout)

        var directEndpoint: String?
        var directMs: Int?
        var relayRegion: String?
        var relayMs: Int?

        let pattern = #"pong from \S+ \(\S+\) via (\S+) in ([0-9.]+)(ms|s)"#
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let range = NSRange(result.text.startIndex..<result.text.endIndex, in: result.text)
            for match in regex.matches(in: result.text, range: range) {
                guard match.numberOfRanges == 4,
                      let viaRange = Range(match.range(at: 1), in: result.text),
                      let valueRange = Range(match.range(at: 2), in: result.text),
                      let unitRange = Range(match.range(at: 3), in: result.text)
                else { continue }

                let via = String(result.text[viaRange])
                let value = Double(result.text[valueRange]) ?? 0
                let unit = String(result.text[unitRange])
                let ms = unit == "s" ? Int((value * 1000).rounded()) : Int(value.rounded())

                if via.hasPrefix("DERP(") {
                    relayRegion = String(via.dropFirst(5).dropLast())
                    relayMs = ms
                } else {
                    directEndpoint = via
                    directMs = ms
                }
            }
        }

        if let endpoint = directEndpoint {
            return .direct(endpoint: endpoint, ms: directMs)
        }
        if let region = relayRegion {
            return .relay(region: region, ms: relayMs)
        }
        if result.timedOut {
            return .failed("探测超时")
        }
        let diagnostic = result.text
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && !$0.hasPrefix("Warning:") }
        return .failed(diagnostic ?? "无响应")
    }
}
