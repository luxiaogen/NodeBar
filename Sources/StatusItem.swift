import Cocoa

extension AppDelegate {
    // MARK: - 菜单栏渲染

    static func badge(for state: LinkState) -> (color: NSColor, text: String) {
        switch state {
        case .direct: return (.labelColor, L("直连"))
        case .relay: return (.labelColor, L("中转"))
        case .probing: return (.secondaryLabelColor, L("探测中"))
        case .idle: return (.tertiaryLabelColor, L("待机"))
        case .notInstalled: return (.systemRed, L("未安装"))
        case .noPeers: return (.tertiaryLabelColor, L("暂无节点"))
        case .unavailable: return (.systemRed, L("未知"))
        }
    }

    static func latency(of state: LinkState) -> Int? {
        switch state {
        case .direct(_, let ms): return ms
        case .relay(_, let ms): return ms
        default: return nil
        }
    }

    // MARK: - 状态栏布局

    static let highLoadProgress = 0.9
    private static let numberFont = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
    private static let hostFont = NSFont.systemFont(ofSize: 9.5, weight: .medium)
    private static let unitFont = NSFont.systemFont(ofSize: 9, weight: .regular)
    private static let wordFont = NSFont.systemFont(ofSize: 11, weight: .medium)
    private static let baselineLift = (numberFont.capHeight / 2).rounded()
    private static let readingLift: CGFloat = 2
    private static let latencyWidth = ceil(valueText("999", unit: "ms").size().width)

    /// 延迟与 GPU 读数共用等宽数字和小号单位。
    private static func valueText(_ number: String, unit: String) -> NSAttributedString {
        let text = NSMutableAttributedString(attributedString: word(number, font: numberFont))
        text.append(word(unit, font: unitFont))
        return text
    }

    private static func word(_ text: String, color: NSColor = .labelColor, font: NSFont = wordFont) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
    }

    /// 以图片附件插入，并把图形中心对齐到数字的视觉中线。
    private static func attachment(_ image: NSImage) -> NSAttributedString {
        let attachment = NSTextAttachment()
        attachment.image = image
        attachment.bounds = NSRect(x: 0, y: baselineLift - image.size.height / 2,
                                   width: image.size.width, height: image.size.height)
        return NSAttributedString(attachment: attachment)
    }

    /// 精确宽度的空白（空格宽度随字体变化，排版不稳定）。
    private static func spacer(_ width: CGFloat) -> NSAttributedString {
        attachment(NSImage(size: NSSize(width: width, height: 1), flipped: false) { _ in true })
    }

    private static func linkSymbol(_ state: LinkState) -> NSAttributedString {
        let name: String
        switch state {
        case .direct: name = "link"
        case .relay: name = "arrow.triangle.branch"
        case .probing: name = "ellipsis"
        case .idle: name = "pause"
        case .noPeers: name = "network"
        case .notInstalled, .unavailable: name = "exclamationmark.triangle"
        }
        let badge = badge(for: state)
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: badge.text) else {
            return word(badge.text, color: badge.color)
        }
        // 离屏绘制没有按钮提供的模板着色，显式使用动态前景色。
        let color: NSColor = badge.color == .systemRed ? .systemRed : .labelColor
        let config = NSImage.SymbolConfiguration(pointSize: state.isRelay ? 8 : 10, weight: .medium)
            .applying(.init(paletteColors: [color]))
        return attachment(symbol.withSymbolConfiguration(config) ?? symbol)
    }

    private static func linkTitle(_ state: LinkState, showLatency: Bool) -> NSMutableAttributedString {
        let result = NSMutableAttributedString()
        switch state {
        case .relay, .unavailable, .notInstalled: result.append(linkSymbol(state))
        case .direct, .idle, .probing, .noPeers: break
        }
        guard showLatency && (state.isDirect || state.isRelay) else { return result }
        let text: NSAttributedString
        if let ms = latency(of: state) {
            text = ms < 1000 ? valueText("\(ms)", unit: "ms")
                             : valueText(String(format: "%.1f", Double(ms) / 1000), unit: "s")
        } else {
            text = word("—", color: .secondaryLabelColor)
        }
        // 直连预留在左侧，对齐右侧 GPU 列；中转图标贴近读数。
        let pad = latencyWidth - text.size().width
        if pad > 0 { result.insert(spacer(pad), at: 0) }
        if state.isRelay { result.append(spacer(2)) }
        result.append(text)
        return result
    }

    private static func hostBadge(_ label: String) -> NSAttributedString {
        let text = word(label, color: .secondaryLabelColor, font: .systemFont(ofSize: 8, weight: .semibold))
        let size = text.size()
        let badge = NSSize(width: max(11, ceil(size.width) + 4), height: 11)
        return attachment(NSImage(size: badge, flipped: false) { rect in
            NSColor.labelColor.withAlphaComponent(0.11).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).fill()
            text.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
            return true
        })
    }

    private static func drawLoadBar(width: CGFloat, progress: Double) {
        let track = NSRect(x: 0, y: 1.5, width: width, height: 2)
        let path = NSBezierPath(roundedRect: track, xRadius: 1, yRadius: 1)
        if progress >= highLoadProgress {
            NSColor.systemOrange.setFill()
            path.fill()
            return
        }

        let dark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        NSColor.labelColor.withAlphaComponent(contrast ? 0.4 : (dark ? 0.18 : 0.12)).setFill()
        path.fill()
        guard progress > 0 else { return }
        // 对齐 Retina 半点网格，极低负载也保留一个可辨认的圆头。
        let filled = max(track.height, (width * progress * 2).rounded() / 2)
        let bar = NSRect(x: 0, y: track.minY, width: filled, height: track.height)
        NSColor.labelColor.setFill()
        NSBezierPath(roundedRect: bar, xRadius: 1, yRadius: 1).fill()
    }

    /// 数值拆成「数字 + 单位」。无数据返回 nil。
    private static func valueParts(_ status: GPUHostStatus, metric: RingMetric) -> (number: String, unit: String)? {
        guard status.load != .offline, status.load != .failed else { return nil }
        switch metric {
        case .utilization:
            guard let peak = status.peakUtil else { return nil }
            return ("\(Int(peak.rounded()))", "%")
        case .memory:
            guard let used = status.memUsed else { return nil }
            let gb = used / 1024
            return ((gb * 10).rounded() < 100 ? String(format: "%.1f", gb) : "\(Int(gb.rounded()))", "G")
        }
    }

    /// 文本摘要，用于判断标题是否需要重绘。
    static func valueText(_ status: GPUHostStatus, metric: RingMetric) -> String {
        valueParts(status, metric: metric).map { $0.number + $0.unit } ?? "-"
    }

    /// 保留三位数的布局空间以免刷新时跳动，轨道只画到实际读数末尾。
    private static func gpuGroup(_ host: GPUHostStatus, compact: Bool, metric: RingMetric)
        -> (image: NSImage, padding: CGFloat) {
        let reading = NSMutableAttributedString()
        if !compact {
            reading.append(hostBadge(host.host.label))
            reading.append(spacer(2.5))
        }
        let capacity = metric == .memory ? (host.memTotal ?? 0) / 1024 : 0
        let widest = valueText(String(max(100, Int(capacity.rounded()))), unit: metric == .memory ? "G" : "%")
        let reservedWidth = reading.size().width + widest.size().width
        if let parts = valueParts(host, metric: metric) {
            reading.append(valueText(parts.number, unit: parts.unit))
        } else {
            reading.append(word(host.load == .unknown ? "…" : "—", font: numberFont))
        }
        let error = host.load == .offline || host.load == .failed
        if error || host.load == .unknown {
            let mark = host.load == .unknown ? "?" : (host.load == .offline ? "×" : "!")
            reading.append(word(" " + mark, color: error ? .systemRed : .secondaryLabelColor, font: hostFont))
        }

        let trackWidth = (reading.size().width * 2).rounded() / 2
        let width = ceil(trackWidth)
        let progress = host.ringProgress(metric)
        let image = NSImage(size: NSSize(width: width, height: 18), flipped: false) { rect in
            let midY = rect.midY + (progress == nil ? 0 : readingLift)
            reading.draw(at: NSPoint(x: 0, y: midY - reading.size().height / 2))
            if let progress { drawLoadBar(width: trackWidth, progress: progress) }
            return true
        }
        image.isTemplate = !error && (progress ?? 0) < highLoadProgress
        return (image, max(0, ceil(reservedWidth) - width))
    }

    /// 状态栏和离屏预览共用同一排版。
    static func makeTitle(
        snapshot: Snapshot,
        gpu: [GPUHostStatus],
        iconOnly: Bool,
        compact: Bool,
        showLatency: Bool,
        showGPU: Bool,
        metric: RingMetric = .utilization,
        monitoring: Bool = true
    ) -> NSAttributedString {
        if iconOnly { return linkSymbol(snapshot.state) }
        let title = linkTitle(snapshot.state, showLatency: showLatency)
        guard showGPU, !gpu.isEmpty || !monitoring else {
            // 未配置机器或隐藏 GPU 时，保留可点击的菜单入口。
            return title.length == 0 ? linkSymbol(snapshot.state) : title
        }
        let hideLabels = compact || gpu.count == 1
        if title.length > 0 { title.append(spacer(hideLabels && monitoring ? 6 : 8)) }
        if !monitoring {
            title.append(word(L("GPU 已暂停"), color: .secondaryLabelColor))
            return title
        }
        let visible = gpu.prefix(2)
        if showLatency, snapshot.state.isDirect || snapshot.state.isRelay,
           visible.contains(where: { $0.ringProgress(metric) != nil }) {
            title.addAttribute(.baselineOffset, value: readingLift, range: NSRange(location: 0, length: title.length))
        }
        // 预留的空间放到整行两端，避免短读数把相邻主机或 +N 推远。
        var trailing: CGFloat = 0
        for (index, host) in visible.enumerated() {
            let group = gpuGroup(host, compact: hideLabels, metric: metric)
            if index > 0 { title.append(spacer(10)) }
            title.append(attachment(group.image))
            if index == 0 && visible.count == 2 {
                if group.padding > 0 { title.insert(spacer(group.padding), at: 0) }
            } else {
                trailing = group.padding
            }
        }
        let folded = gpu.dropFirst(visible.count)
        if !folded.isEmpty {
            title.append(spacer(6))
            let count = word("+\(folded.count)", color: .secondaryLabelColor, font: hostFont)
            title.append(count)
            let warning = word("!", color: .systemRed, font: hostFont)
            // 异常提示出现和消失时不改变状态项宽度。
            trailing += ceil(count.size().width + 2 + warning.size().width) - count.size().width
            if folded.contains(where: { $0.load == .offline || $0.load == .failed }) {
                title.append(spacer(2))
                title.append(warning)
                trailing -= 2 + warning.size().width
            }
        }
        if trailing > 0 { title.append(spacer(trailing)) }
        return title
    }
}
