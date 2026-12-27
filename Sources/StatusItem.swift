import Cocoa

extension AppDelegate {
    // MARK: - 菜单栏渲染

    static func badge(for state: LinkState) -> (color: NSColor, text: String) {
        switch state {
        case .direct: return (NSColor.systemGreen, L("直连"))
        case .relay: return (NSColor.systemOrange, L("中转"))
        case .probing: return (NSColor.systemBlue, L("探测中"))
        case .idle: return (NSColor.tertiaryLabelColor, L("待机"))
        case .notInstalled: return (NSColor.tertiaryLabelColor, L("未安装"))
        case .noPeers: return (NSColor.tertiaryLabelColor, L("暂无节点"))
        case .unavailable: return (NSColor.systemRed, L("未知"))
        }
    }

    static func latency(of state: LinkState) -> Int? {
        switch state {
        case .direct(_, let ms): return ms
        case .relay(_, let ms): return ms
        default: return nil
        }
    }

    // MARK: 状态栏视觉规范
    //
    // 原则（与菜单行一致）：**颜色只落在图形上，文字一律用系统标签色**。
    // 彩色数字在浅色菜单栏上对比度不足（绿字尤甚），而颜色本就由圆环/圆点表达，
    // 数字只需要清楚。单位只缩小、不减淡（菜单栏半透明，灰字会融进背景）。

    /// 环形进度图标的直径（pt）。菜单栏高度仅 22pt，再大就压不住了。
    static let ringDiameter: CGFloat = 14
    /// 环与数字之间的间距（pt）。
    static let ringGap: CGFloat = 2.5
    /// 链路圆点直径（pt）。
    static let dotDiameter: CGFloat = 8
    /// 数字视觉中心相对基线的抬升量（pt）：11pt 数字大写高度的一半。
    private static let baselineLift: CGFloat = 3.9

    enum RingStyle {
        /// 正常：底环 + 进度弧。
        case solid
        /// 虚线空环：连不上（离线），与「0%」的实线空环一眼可分。
        case dashed
        /// 红环内嵌「!」：能连上但取不到数据。
        case alert
    }

    private static let numberFont = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
    private static let unitFont = NSFont.systemFont(ofSize: 9, weight: .bold)
    private static let wordFont = NSFont.systemFont(ofSize: 11, weight: .medium)
    private static let labelFont = NSFont.systemFont(ofSize: 10, weight: .semibold)

    /// 数字 + 小号单位，例如 `99` `%`、`12` `ms`。
    private static func valueText(_ number: String, unit: String) -> NSAttributedString {
        let text = NSMutableAttributedString(string: number, attributes: [
            .font: numberFont, .foregroundColor: NSColor.labelColor,
        ])
        if !unit.isEmpty {
            // 单位与数字同色：菜单栏是半透明材质，次级灰色会直接融进背景。只靠字号区分主次。
            text.append(NSAttributedString(string: unit, attributes: [
                .font: unitFont, .foregroundColor: NSColor.labelColor,
            ]))
        }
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

    /// 链路与 GPU 之间的细分隔线。
    private static func divider() -> NSAttributedString {
        attachment(NSImage(size: NSSize(width: 1, height: 12), flipped: false) { rect in
            NSColor.tertiaryLabelColor.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 0.5, yRadius: 0.5).fill()
            return true
        })
    }

    /// 链路圆点：有结论时实心；待机 / 探测中为空心（表示「此刻没有在用 / 尚无结论」）。
    static func linkDot(for state: LinkState) -> NSImage {
        let (color, _) = badge(for: state)
        let hollow: Bool
        switch state {
        case .idle, .probing, .notInstalled, .noPeers: hollow = true
        default: hollow = false
        }
        let d = dotDiameter
        return NSImage(size: NSSize(width: d, height: d), flipped: false) { _ in
            if hollow {
                let path = NSBezierPath(ovalIn: NSRect(x: 0.8, y: 0.8, width: d - 1.6, height: d - 1.6))
                path.lineWidth = 1.6
                color.setStroke()
                path.stroke()
            } else {
                color.setFill()
                NSBezierPath(ovalIn: NSRect(x: 0, y: 0, width: d, height: d)).fill()
            }
            return true
        }
    }

    /// 画一个环形进度：同色低透明底环 + 从正上方顺时针填充的圆弧。
    ///
    /// 用 `NSImage(size:flipped:drawingHandler:)` 而非 `lockFocus` —— 绘制块在每次绘制时
    /// 重新执行，Retina 下保持锐利，动态颜色也会随菜单栏深浅自动解析。
    static func ringImage(
        progress: Double,
        color: NSColor,
        diameter: CGFloat,
        canvasWidth: CGFloat? = nil,
        style: RingStyle = .solid
    ) -> NSImage {
        let width = canvasWidth ?? diameter
        let filled = max(0, min(1, progress))
        let lineWidth: CGFloat = 2.4
        return NSImage(size: NSSize(width: width, height: diameter), flipped: false) { _ in
            let center = NSPoint(x: diameter / 2, y: diameter / 2)
            let radius = (diameter - lineWidth) / 2

            let track = NSBezierPath()
            track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
            track.lineWidth = lineWidth

            switch style {
            case .dashed:
                track.lineWidth = 1.6
                // 周长约 35pt，切成 8 段，刚好首尾衔接。
                let segment = (2 * .pi * radius) / 8
                track.setLineDash([segment * 0.55, segment * 0.45], count: 2, phase: 0)
                color.setStroke()
                track.stroke()
            case .alert:
                color.withAlphaComponent(0.35).setStroke()
                track.stroke()
                let mark = NSAttributedString(string: "!", attributes: [
                    .font: NSFont.systemFont(ofSize: 9, weight: .heavy),
                    .foregroundColor: color,
                ])
                let size = mark.size()
                mark.draw(at: NSPoint(x: center.x - size.width / 2, y: center.y - size.height / 2 + 0.3))
            case .solid:
                // 底环也用状态色：低占用时弧很短，中性灰底环会让整枚图标看起来是灰的。
                // 深色菜单栏上 30% 的底环几乎看不见，适当加深。
                let dark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                color.withAlphaComponent(dark ? 0.45 : 0.3).setStroke()
                track.stroke()
                if filled > 0.001 {
                    let arc = NSBezierPath()
                    arc.appendArc(withCenter: center, radius: radius,
                                  startAngle: 90, endAngle: 90 - 360 * filled, clockwise: true)
                    arc.lineWidth = lineWidth
                    arc.lineCapStyle = .round
                    color.setStroke()
                    arc.stroke()
                }
            }
            return true
        }
    }

    private static func gpuColor(_ load: GPULoad) -> NSColor {
        switch load {
        case .running: return .systemOrange
        case .idle: return .systemGreen
        case .failed: return .systemRed
        case .unknown, .offline: return .secondaryLabelColor
        }
    }

    /// 数值拆成「数字 + 单位」。无数据返回 nil。
    private static func valueParts(_ status: GPUHostStatus, metric: RingMetric) -> (number: String, unit: String)? {
        switch metric {
        case .utilization:
            guard let peak = status.peakUtil else { return nil }
            return ("\(Int(peak.rounded()))", "%")
        case .memory:
            guard let used = status.memUsed else { return nil }
            let gb = used / 1024
            return (gb < 10 ? String(format: "%.1f", gb) : "\(Int(gb.rounded()))", "G")
        }
    }

    /// 文本摘要，用于判断标题是否需要重绘。
    static func valueText(_ status: GPUHostStatus, compact: Bool, metric: RingMetric) -> String {
        valueParts(status, metric: metric).map { $0.number + $0.unit } ?? "-"
    }

    /// 单台机器：[机器名] 圆环 数值。
    private static func gpuPiece(_ status: GPUHostStatus, compact: Bool, metric: RingMetric) -> NSAttributedString {
        let piece = NSMutableAttributedString()
        if !compact {
            piece.append(word(status.host.label, font: labelFont))
            piece.append(spacer(3))
        }
        let color = gpuColor(status.load)
        let canvas = ringDiameter + ringGap
        switch status.load {
        case .offline:
            piece.append(attachment(ringImage(progress: 0, color: .tertiaryLabelColor, diameter: ringDiameter,
                                              canvasWidth: compact ? ringDiameter : canvas, style: .dashed)))
            if !compact { piece.append(word(L("离线"))) }
        case .failed:
            piece.append(attachment(ringImage(progress: 0, color: color, diameter: ringDiameter,
                                              canvasWidth: compact ? ringDiameter : canvas, style: .alert)))
            if !compact { piece.append(word(L("异常"), color: .systemRed)) }
        case .unknown, .running, .idle:
            let progress = status.ringProgress(metric) ?? 0
            piece.append(attachment(ringImage(progress: progress, color: color, diameter: ringDiameter,
                                              canvasWidth: canvas)))
            if let parts = valueParts(status, metric: metric) {
                piece.append(valueText(parts.number, unit: parts.unit))
            } else {
                piece.append(word("…"))
            }
        }
        return piece
    }

    /// 组装状态栏标题。独立成静态方法，让 `--title-preview` 能用同一套代码渲染预览图。
    ///
    /// 布局：`● 12ms │ ◔99%  ◔4%`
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
        let title = NSMutableAttributedString()
        title.append(attachment(linkDot(for: snapshot.state)))
        guard !iconOnly else { return title }

        // 紧凑模式省掉链路状态文字——圆点颜色已经表达了它。
        if !compact {
            title.append(spacer(4))
            title.append(word(badge(for: snapshot.state).text))
        }
        if showLatency, let ms = latency(of: snapshot.state), ms > 0 {
            title.append(spacer(4))
            title.append(valueText("\(ms)", unit: "ms"))
        }

        guard showGPU, !gpu.isEmpty || !monitoring else { return title }
        title.append(spacer(5))
        title.append(divider())
        title.append(spacer(5))
        if !monitoring {
            title.append(word(L("GPU 已暂停"), color: .secondaryLabelColor))
            return title
        }
        for (index, status) in gpu.enumerated() {
            if index > 0 { title.append(spacer(compact ? 7 : 8)) }
            title.append(gpuPiece(status, compact: compact, metric: metric))
        }
        return title
    }
}
