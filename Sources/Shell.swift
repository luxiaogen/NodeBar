import Darwin
import Foundation

/// 子进程执行结果。stdout 与 stderr 分开保存：tailscale 会把版本警告写到 stderr，
/// 混在一起会破坏 JSON 解析。
struct ExecResult {
    let out: String
    let err: String
    let status: Int32
    let timedOut: Bool

    var text: String { out + err }
    var ok: Bool { status == 0 && !timedOut }
}

enum Shell {
    /// 一次并发采样共用的取消范围。暂停时终止已启动的进程，并阻止尚未启动的重试。
    final class Batch {
        private let lock = NSLock()
        private var processes: [Process] = []
        private var cancelled = false

        func launch(_ process: Process) throws -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard !cancelled else { return false }
            try process.run()
            processes.append(process)
            return true
        }

        func cancel() {
            lock.lock()
            cancelled = true
            let running = processes
            lock.unlock()
            for process in running where process.isRunning { Shell.forceTerminate(process) }
        }
    }

    private static let counterLock = NSLock()
    private static var startedCount = 0
    private static var finishedCount = 0

    /// 当前正在执行的调用数。正常情况是个位数；
    /// 若持续增长，说明有调用卡住不返回（进而会连累描述符无法释放）。
    static var outstanding: Int {
        counterLock.lock()
        defer { counterLock.unlock() }
        return startedCount - finishedCount
    }

    private static func markStarted() {
        counterLock.lock()
        startedCount += 1
        counterLock.unlock()
    }

    private static func markFinished() {
        counterLock.lock()
        finishedCount += 1
        counterLock.unlock()
    }

    /// 以 GUI 身份启动时 PATH 极简，显式补全以免找不到依赖工具。
    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = Settings.current.searchPath
        return env
    }

    /// 阻塞式执行外部命令，带超时保护。调用方需自行放到非主线程。
    ///
    /// 设计要点：**不使用后台读取线程**。早期版本把「读管道」丢到全局队列，
    /// 一旦收尾不及时，就会同时拖住一个工作线程和两个描述符——实测每次调用滞留 2 个 FD，
    /// 且与成功或超时无关。本程序每 2 秒要调用若干次外部命令，累积几百个描述符后
    /// 整个进程集体劣化（表现为所有命令都超时，极易误判成网络故障）。
    ///
    /// 现在改为在**调用线程**上用 `poll` 轮询读取，描述符由 `defer` 兜底释放，
    /// 不再存在「收尾时机」问题，因此结构上不会再漏。
    static func run(_ path: String, _ args: [String], timeout: TimeInterval = 8, batch: Batch? = nil) -> ExecResult {
        guard FileManager.default.isExecutableFile(atPath: path) else {
            return ExecResult(out: "", err: "not-executable", status: -1, timedOut: false)
        }

        markStarted()
        defer { markFinished() }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        // 显式给 /dev/null：否则子进程会继承本进程的 stdin，少数情况下会挂在那里等输入。
        process.standardInput = FileHandle.nullDevice

        process.environment = environment

        do {
            if let batch {
                guard try batch.launch(process) else {
                    return ExecResult(out: "", err: "cancelled", status: -1, timedOut: false)
                }
            } else {
                try process.run()
            }
        } catch {
            return ExecResult(out: "", err: "\(error)", status: -1, timedOut: false)
        }

        // 父进程侧不再需要写端，关掉之后才能读到 EOF。
        try? outPipe.fileHandleForWriting.close()
        try? errPipe.fileHandleForWriting.close()
        // 读端由 defer 兜底释放，任何返回路径都不会滞留描述符。
        defer {
            try? outPipe.fileHandleForReading.close()
            try? errPipe.fileHandleForReading.close()
        }

        let outFD = outPipe.fileHandleForReading.fileDescriptor
        let errFD = errPipe.fileHandleForReading.fileDescriptor
        let captured = drain([outFD, errFD], until: Date().addingTimeInterval(timeout))
        let outText = String(data: captured[outFD] ?? Data(), encoding: .utf8) ?? ""
        let errText = String(data: captured[errFD] ?? Data(), encoding: .utf8) ?? ""

        // 读到 EOF 通常意味着子进程已经退出；留一点余量确认，否则强制结束。
        if !waitForExit(process, timeout: 1) {
            forceTerminate(process)
            _ = waitForExit(process, timeout: 2)
            return ExecResult(out: outText, err: errText, status: -9, timedOut: true)
        }
        process.waitUntilExit()
        return ExecResult(out: outText, err: errText, status: process.terminationStatus, timedOut: false)
    }

    /// 在调用线程上把若干文件描述符读到 EOF 或超时。
    /// 单次 `poll` 同时监听全部描述符，因此不会出现「一个管道写满、另一个还没读」的死锁。
    private static func drain(_ descriptors: [Int32], until deadline: Date) -> [Int32: Data] {
        var buffers: [Int32: Data] = [:]
        for descriptor in descriptors { buffers[descriptor] = Data() }
        var pending = descriptors

        while !pending.isEmpty {
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { break }

            var pollSet = pending.map { pollfd(fd: $0, events: Int16(POLLIN), revents: 0) }
            let ready = poll(&pollSet, nfds_t(pollSet.count), Int32(remaining * 1000))
            if ready <= 0 { break }

            for entry in pollSet where entry.revents != 0 {
                var chunk = [UInt8](repeating: 0, count: 16384)
                let count = read(entry.fd, &chunk, chunk.count)
                if count > 0 {
                    buffers[entry.fd]?.append(contentsOf: chunk[0..<count])
                } else {
                    // 0 表示 EOF，-1 表示出错；两种都不应继续监听。
                    pending.removeAll { $0 == entry.fd }
                }
            }
        }
        return buffers
    }

    /// 轮询等待子进程结束，最多等 `timeout` 秒。
    static func waitForExit(_ process: Process, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if !process.isRunning { return true }
            usleep(20_000)
        }
        return !process.isRunning
    }

    /// 结束子进程。只发 SIGTERM 不够：陷入网络等待的 ssh 可能不予理会，
    /// 宽限 0.5 秒后升级为 SIGKILL，确保子进程必然退出。
    static func forceTerminate(_ process: Process) {
        guard process.isRunning else { return }
        process.terminate()
        if waitForExit(process, timeout: 0.5) { return }
        kill(process.processIdentifier, SIGKILL)
    }
}

enum TOMLText {
    /// 从形如 `key = 'value'` / `key = "value"` 的行中取值。
    static func tomlValue(in content: String, key: String) -> String? {
        for rawLine in content.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix(key) else { continue }
            let rest = line.dropFirst(key.count).trimmingCharacters(in: .whitespaces)
            guard rest.hasPrefix("=") else { continue }
            var value = rest.dropFirst().trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("'"), value.hasSuffix("'"), value.count >= 2 {
                value = String(value.dropFirst().dropLast())
            } else if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 {
                value = String(value.dropFirst().dropLast())
            }
            return value.isEmpty ? nil : value
        }
        return nil
    }
}
