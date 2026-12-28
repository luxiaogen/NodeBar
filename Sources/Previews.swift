import Cocoa
import SwiftUI

/// 把偏好窗口的各页离屏渲染成 PNG（无屏幕录制权限时检查布局用）。
func runPreferencesPreview() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let controller = PreferencesWindowController.shared
    guard let window = controller.window else { return }
    window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
    let tabs: [(PreferencesTab, String)] = [(.general, "general"), (.guide, "guide"), (.machines, "machines"), (.link, "link"), (.notify, "notify"), (.paths, "paths")]
    for (tab, name) in tabs {
        let model = PreferencesModel()
        model.tab = tab
        window.contentViewController = NSHostingController(rootView: PreferencesView(model: model))
        window.setContentSize(NSSize(width: 760, height: 570))
        window.orderFront(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
        view.cacheDisplay(in: view.bounds, to: rep)
        let path = "/tmp/nodebar-prefs-\(name).png"
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        print("偏好窗口预览 -> \(path)")
    }
}

// MARK: - 状态栏标题预览（把真实渲染结果画成图片，供无法截图时检查视觉效果）

func runTitlePreview() {
    _ = NSApplication.shared

    func host(_ label: String, _ load: GPULoad, _ util: Double?) -> GPUHostStatus {
        var status = GPUHostStatus(host: GPUHost(label: label, ssh: label, busy: nil, idle: nil))
        status.load = load
        if let util {
            let total: Double = label == "A" ? 32607 : 24564
            status.cards = [GPUCard(index: 0, name: "GPU", util: util,
                                    memUsed: load == .running ? 7168 : 1024, memTotal: total)]
        }
        switch load {
        case .offline: status.detail = LocalizedMessage("SSH 不可达")
        case .failed: status.detail = LocalizedMessage("nvidia-smi 未返回可用数据")
        default: break
        }
        return status
    }
    func snapshot(_ state: LinkState) -> Snapshot {
        var value = Snapshot()
        value.state = state
        value.peerLabel = "A"
        return value
    }

    let rows: [(title: String, snapshot: Snapshot, gpu: [GPUHostStatus], compact: Bool)] = [
        ("直连 · 运行中", snapshot(.direct(endpoint: "", ms: 12)),
         [host("A", .running, 72), host("B", .idle, 4)], false),
        ("直连 · 高负载", snapshot(.direct(endpoint: "192.0.2.1:41641", ms: 12)),
         [host("A", .running, 99), host("B", .idle, 4)], false),
        ("链路异常", snapshot(.unavailable("demo")),
         [host("A", .running, 72), host("B", .idle, 4)], false),
        ("待机 · 两台空闲", snapshot(.idle),
         [host("A", .idle, 0), host("B", .idle, 2)], true),
        ("中转 · 一台离线", snapshot(.relay(region: "hkg", ms: 48)),
         [host("A", .offline, nil), host("B", .running, 42)], true),
        ("探测中 · 低负载 / 读取失败", snapshot(.probing),
         [host("A", .unknown, 21), host("B", .failed, nil)], true),
        ("单台主机", snapshot(.direct(endpoint: "", ms: 12)),
         [host("A", .running, 72)], false),
        ("五台主机 · 折叠异常", snapshot(.direct(endpoint: "", ms: 12)),
         [host("A", .running, 72), host("B", .idle, 4), host("C", .idle, 0),
          host("D", .running, 56), host("E", .offline, nil)], false),
        ("紧凑模式", snapshot(.direct(endpoint: "192.0.2.1:41641", ms: 12)),
         [host("A", .running, 99), host("B", .idle, 4)], true),
        ("进度条=显存", snapshot(.direct(endpoint: "192.0.2.1:41641", ms: 12)),
         [host("A", .running, 99), host("B", .idle, 4)], true),
    ]

    // 用与状态栏完全相同的组装函数，预览才有意义。
    let titles = rows.map {
        AppDelegate.makeTitle(snapshot: $0.snapshot, gpu: $0.gpu, iconOnly: false,
                              compact: $0.compact, showLatency: false, showGPU: true,
                              metric: $0.title == "进度条=显存" ? .memory : .utilization)
    }
    for (index, row) in rows.enumerated() {
        let width = titles[index].size().width
        print(String(format: "  %-22@ 标题宽 %.0fpt → 状态项约 %.0fpt",
                     row.title as NSString, width, width + 12))
    }

    let rowHeight: CGFloat = 29
    let canvasWidth = ceil(titles.map { $0.size().width }.max() ?? 0) + 28
    let scale: CGFloat = 2
    let canvasHeight = rowHeight * CGFloat(rows.count)

    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(canvasWidth * 2 * scale),
        pixelsHigh: Int(canvasHeight * scale),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ) else {
        print("预览位图创建失败")
        return
    }
    rep.size = NSSize(width: canvasWidth * 2, height: canvasHeight)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    // 左侧浅色外观、右侧深色外观，确认配色在两种菜单栏下都成立。
    let blocks: [(NSAppearance?, NSColor)] = [
        (NSAppearance(named: .aqua), NSColor(white: 0.93, alpha: 1)),
        (NSAppearance(named: .darkAqua), NSColor(white: 0.16, alpha: 1)),
    ]

    for (blockIndex, block) in blocks.enumerated() {
        block.0?.performAsCurrentDrawingAppearance {
            for (index, _) in rows.enumerated() {
                let x = CGFloat(blockIndex) * canvasWidth
                let y = canvasHeight - CGFloat(index + 1) * rowHeight
                block.1.setFill()
                NSRect(x: x, y: y, width: canvasWidth, height: rowHeight).fill()
                titles[index].draw(at: NSPoint(x: x + 14, y: y + (rowHeight - titles[index].size().height) / 2))
            }
        }
    }

    NSGraphicsContext.restoreGraphicsState()

    let output = ProcessInfo.processInfo.environment["NODEBAR_PREVIEW_DIR"] ?? "/tmp"
    let path = "\(output)/nodebar-title-preview.png"
    guard let png = rep.representation(using: .png, properties: [:]) else {
        print("PNG 编码失败")
        return
    }
    try? png.write(to: URL(fileURLWithPath: path))
    print("预览已写入 \(path)")

    // 菜单行预览：确认状态色只落在行首圆点上、正文对比度足够。
    let menuItems = [
        host("A", .running, 99),
        host("B", .idle, 4),
        host("C", .offline, nil),
        host("D", .failed, nil),
    ].map { AppDelegate.gpuMenuItem(for: $0) }

    let menuRowHeight: CGFloat = 24
    let menuWidth: CGFloat = 300
    let menuHeight = menuRowHeight * CGFloat(menuItems.count) * 2

    if let menuRep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(menuWidth * 2), pixelsHigh: Int(menuHeight * 2),
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ) {
        menuRep.size = NSSize(width: menuWidth, height: menuHeight)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: menuRep)

        let menuBlocks: [(NSAppearance?, NSColor)] = [
            (NSAppearance(named: .aqua), NSColor(white: 0.95, alpha: 1)),
            (NSAppearance(named: .darkAqua), NSColor(white: 0.20, alpha: 1)),
        ]
        for (blockIndex, block) in menuBlocks.enumerated() {
            block.0?.performAsCurrentDrawingAppearance {
                for (index, item) in menuItems.enumerated() {
                    let slot = blockIndex * menuItems.count + index
                    let y = menuHeight - CGFloat(slot + 1) * menuRowHeight
                    block.1.setFill()
                    NSRect(x: 0, y: y, width: menuWidth, height: menuRowHeight).fill()
                    item.image?.draw(in: NSRect(x: 16, y: y + 4, width: 16, height: 16))
                    item.attributedTitle?.draw(at: NSPoint(x: 38, y: y + 4))
                }
            }
        }
        NSGraphicsContext.restoreGraphicsState()

        if let menuPNG = menuRep.representation(using: .png, properties: [:]) {
            let menuPath = "\(output)/nodebar-menu-preview.png"
            try? menuPNG.write(to: URL(fileURLWithPath: menuPath))
            print("菜单行预览 -> \(menuPath)")
        }
    }
}
