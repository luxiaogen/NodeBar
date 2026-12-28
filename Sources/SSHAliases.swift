import Foundation

/// 只提取静态候选，不展开连接参数，也不执行 Match exec。
enum SSHAliases {
    static func read() -> [String] {
        let root = NSHomeDirectory() + "/.ssh"
        var visited = Set<String>()
        var seen = Set<String>()
        var aliases: [String] = []

        func visit(_ path: String, depth: Int) {
            let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            let name = url.lastPathComponent.lowercased()
            guard depth <= 16, visited.insert(url.path).inserted,
                  !name.hasPrefix("id_"), !["known_hosts", "authorized_keys"].contains(name),
                  !["pem", "key", "pub", "p12"].contains(url.pathExtension.lowercased()),
                  let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  info.isRegularFile == true, let size = info.fileSize, size <= 1_048_576,
                  let text = try? String(contentsOf: url, encoding: .utf8) else { return }

            for line in text.split(whereSeparator: \.isNewline) {
                let parts = line.split(maxSplits: 1) { $0.isWhitespace || $0 == "=" }
                guard parts.count == 2 else { continue }
                let key = parts[0].lowercased()
                guard key == "host" || key == "include" else { continue }
                let args = parts[1].drop { $0.isWhitespace || $0 == "=" }
                for value in arguments(args) {
                    if key == "host" {
                        guard !value.hasPrefix("-"),
                              value.allSatisfy({ $0.isLetter || $0.isNumber || "._-:".contains($0) }),
                              seen.insert(value).inserted else { continue }
                        aliases.append(value)
                    } else {
                        // 用户配置中的相对 Include 一律以 ~/.ssh 为基准。
                        guard !value.contains("$"), !value.contains("%") else { continue }
                        let pattern = value.hasPrefix("~/") ? NSHomeDirectory() + value.dropFirst()
                            : value.hasPrefix("/") ? value : root + "/" + value
                        var paths = glob_t()
                        defer { globfree(&paths) }
                        if glob(pattern, 0, nil, &paths) == 0 {
                            for i in 0..<paths.gl_pathc {
                                visit(String(cString: paths.gl_pathv[i]!), depth: depth + 1)
                            }
                        }
                    }
                }
            }
        }

        visit(root + "/config", depth: 0)
        return aliases
    }

    private static func arguments(_ text: Substring) -> [String] {
        var words: [String] = []
        var word = ""
        var quote: Character?
        var escaped = false
        for c in text {
            if escaped { word.append(c); escaped = false }
            else if c == "\\" { escaped = true }
            else if c == quote { quote = nil }
            else if quote != nil { word.append(c) }
            else if c == "\"" || c == "'" { quote = c }
            else if c == "#" && word.isEmpty { break }
            else if c.isWhitespace {
                if !word.isEmpty { words.append(word); word = "" }
            } else { word.append(c) }
        }
        if !word.isEmpty && quote == nil && !escaped { words.append(word) }
        return words
    }

    static func taken(in hosts: [GPUHost], except id: UUID) -> Set<String> {
        Set(hosts.filter { $0.id != id }.map { $0.ssh.trimmingCharacters(in: .whitespaces) })
    }

    static func matches(_ aliases: [String], query: String, taken: Set<String>) -> [String] {
        let results = aliases.filter { query.isEmpty || $0.localizedCaseInsensitiveContains(query) }
        return results.filter { !taken.contains($0) } + results.filter(taken.contains)
    }

    static func select(_ alias: String, for host: inout GPUHost, taken: Set<String>) {
        guard !taken.contains(alias) else { return }
        if host.label.trimmingCharacters(in: .whitespaces).isEmpty || host.label == L("新机器") {
            host.label = alias
        }
        host.ssh = alias
    }
}
