import SwiftUI

struct GuidePane: View {
    @ObservedObject var model: PreferencesModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable().frame(width: 44, height: 44).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("欢迎使用 NodeBar")).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                        Text(L("点按菜单栏中的 NodeBar 查看状态。链路和 GPU 可单独使用。"))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    example
                }
                Divider()
                linkGuide
                Divider()
                gpuGuide
                Divider()
                HStack(spacing: 12) {
                    Text(L("实验结束时，可接收通知或自动保存 Markdown 笔记。"))
                    Spacer()
                    Button(L("通知与归档")) { model.tab = .notify }
                }
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    DisclosureGroup(L("为什么看不到链路延迟？")) {
                        Text(L("点开菜单查看延迟。要常驻显示，请在「常规」中打开「在菜单栏显示链路延迟」。待机时，访问在线设备后点「立即刷新」。"))
                            .guideAnswer()
                    }
                    DisclosureGroup(L("如何读懂 GPU 状态？")) {
                        Text(L("「检测中」表示正在获取或重新核对读数。「低负载」表示利用率或显存超过空闲上限，但还没达到运行阈值。「确认中」表示负载已下降，所有卡连续 3 次空闲才确认实验结束。展开机器可查看每张卡的读数和阈值。"))
                            .guideAnswer()
                    }
                    DisclosureGroup(L("看不到 GPU 读数，或想停止采样？")) {
                        Text(L("在「常规」打开「显示 GPU」，并关闭「仅显示链路图标」。要停止 SSH 采样，请在「监控设置」关闭「启用 GPU 后台监控」并保存。"))
                            .guideAnswer()
                    }
                }
            }
            .frame(maxWidth: 720)
            .padding(20)
        }
    }

    private var example: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Text(L("菜单栏示例")).preferenceNote()
            HStack(spacing: 12) {
                Text(L("直连 12 ms"))
                Text(verbatim: "GPU 86%")
                    .overlay(alignment: .bottomLeading) {
                        Capsule().fill(.primary.opacity(0.14))
                            .overlay(alignment: .leading) { Capsule().frame(width: 43) }
                            .frame(width: 50, height: 2).offset(y: 4)
                            .accessibilityHidden(true)
                    }
            }
            .monospacedDigit()
        }
        .fixedSize()
    }

    private var linkGuide: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                PaneHeading(title: L("查看链路"))
                Spacer()
                let path = model.saved.resolvedTailscaleApp
                if FileManager.default.fileExists(atPath: path) {
                    Button(L("打开 Tailscale")) { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
                } else if Tailscale.binary == nil {
                    Link(L("下载 Tailscale ↗"), destination: URL(string: "https://tailscale.com/download/mac")!)
                }
                Button(L("监控设置")) { model.tab = .link }
            }
            Text(L("让两台设备加入同一 Tailscale 网络，从 Mac 访问另一台设备。"))
            Text(L("默认跟随活跃连接，也可指定节点。点开菜单查看延迟。分支箭头表示中转，红色警示表示异常。"))
                .preferenceNote()
        }
    }

    private var gpuGuide: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                PaneHeading(title: L("监控 GPU"))
                Spacer()
                if model.draft.gpuMonitoring {
                    Button(model.draft.configuredHosts.isEmpty ? L("添加机器") : L("管理机器")) {
                        model.openGPUSetup()
                    }
                    .buttonStyle(.borderedProminent)
                } else {
                    Button(L("已暂停 · 打开监控设置")) { model.openGPUSetup() }
                }
            }
            Text(L("在终端运行以下命令，将 lab 换成 SSH 别名或 user@host。确认无需输入密码就能看到显卡。"))
            Text(verbatim: "ssh lab nvidia-smi")
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
            Text(L("在「SSH 目标」中选取别名或手动输入地址。保存后，首次采样成功时会显示 GPU 读数。"))
                .preferenceNote()
        }
    }
}

private extension View {
    func guideAnswer() -> some View {
        self.frame(maxWidth: .infinity, alignment: .leading)
            .lineSpacing(3)
            .foregroundStyle(.primary.opacity(0.8))
            .padding(.top, 6)
    }
}
