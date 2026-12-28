import SwiftUI

struct GuidePane: View {
    @ObservedObject var model: PreferencesModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable().frame(width: 58, height: 58).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(L("欢迎使用 NodeBar")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                        Text(L("关闭窗口后，点屏幕顶部菜单栏的 NodeBar 查看状态。链路和 GPU 可以单独使用。"))
                    }
                }

                HStack(spacing: 14) {
                    linkGuide
                    gpuGuide
                }
                .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 12) {
                    Image(systemName: "bell.badge").foregroundStyle(.secondary).font(.title3)
                    Text(L("实验结束时可接收通知，或将记录自动保存为本地 Markdown 文件。"))
                    Spacer()
                    Button(L("通知与归档")) { model.tab = .notify }
                }
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    DisclosureGroup(L("为什么看不到链路延迟？")) {
                        Text(L("延迟默认只在下拉菜单的「远程链路」中显示。要常驻菜单栏，请在「链路与采样」中打开「在菜单栏显示链路延迟」。待机时，访问在线设备后点「立即检测」。"))
                            .guideAnswer()
                    }
                    DisclosureGroup(L("GPU 为什么一直显示「待定」？")) {
                        Text(L("利用率很低时，桌面程序也可能占用显存。先在没有训练时观察几轮，再把空闲显存上限调到略高于日常占用，运行阈值设得更高。实验运行后，所有卡连续 3 次满足空闲条件才确认结束。"))
                            .guideAnswer()
                    }
                    DisclosureGroup(L("看不到 GPU 读数，或想停止采样？")) {
                        Text(L("在菜单栏的「菜单栏显示」里打开「显示 GPU」，并关闭「仅显示链路图标」。隐藏 GPU 读数仍会采样。要停止 SSH 采样，请关闭「启用 GPU 后台监控」。"))
                            .guideAnswer()
                    }
                }
            }
            .padding(22)
        }
    }

    private var linkGuide: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading(L("查看链路"), icon: "network", color: .blue)
            HStack(spacing: 5) {
                Text(verbatim: "12 ms")
                Text(L("直连延迟示例")).font(.callout).foregroundStyle(.secondary)
            }
            .monospacedDigit()
            Text(L("在 Mac 和另一台设备上登录同一个 Tailscale 网络，再访问那台设备。"))
            Text(L("在「监控节点」里选择自动跟随或指定设备。点开菜单查看延迟。分支箭头表示中转，红色警示表示链路异常。"))
            Spacer(minLength: 0)
            HStack {
                let path = model.saved.resolvedTailscaleApp
                if FileManager.default.fileExists(atPath: path) {
                    Button(L("打开 Tailscale")) { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
                } else if Tailscale.binary == nil {
                    Link(L("下载 Tailscale ↗"), destination: URL(string: "https://tailscale.com/download/mac")!)
                }
                Button(L("链路与采样")) { model.tab = .link }
            }
        }
        .guideCard(.blue)
    }

    private var gpuGuide: some View {
        VStack(alignment: .leading, spacing: 12) {
            heading(L("监控 GPU"), icon: "cpu", color: .teal)
            HStack(spacing: 5) {
                VStack(spacing: 2) {
                    Text(verbatim: "86%")
                    Capsule().fill(.primary.opacity(0.14))
                        .overlay(alignment: .leading) { Capsule().frame(width: 26) }
                        .frame(width: 30, height: 2).accessibilityHidden(true)
                }
                Text(L("GPU 利用率示例")).font(.callout).foregroundStyle(.secondary)
            }
            .monospacedDigit()
            Text(L("在终端里把 lab 换成 SSH 别名或「用户名@主机」。确认无需输入密码就能看到显卡。"))
            Text(verbatim: "ssh lab nvidia-smi")
                .font(.system(.body, design: .monospaced))
                .textSelection(.enabled)
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
            Text(L("添加机器，填写显示名和刚才的 SSH 目标。保存后，首次采样成功时会显示 GPU 读数。"))
            Spacer(minLength: 0)
            if model.draft.gpuMonitoring {
                Button(model.draft.configuredHosts.isEmpty ? L("添加机器") : L("管理机器")) {
                    model.openGPUSetup()
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button(L("已暂停 · 查看采样设置")) { model.openGPUSetup() }
            }
        }
        .guideCard(.teal)
    }

    private func heading(_ title: String, icon: String, color: Color) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: icon).foregroundStyle(color)
        }
        .font(.title3.weight(.semibold))
        .accessibilityAddTraits(.isHeader)
    }
}

private extension View {
    func guideCard(_ tint: Color) -> some View {
        self.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .lineSpacing(2)
            .padding(16)
            .background(tint.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
    }

    func guideAnswer() -> some View {
        self.frame(maxWidth: .infinity, alignment: .leading)
            .lineSpacing(3)
            .foregroundStyle(.primary.opacity(0.8))
            .padding(.top, 6)
    }
}
