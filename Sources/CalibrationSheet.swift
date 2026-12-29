import SwiftUI

struct CalibrationSheet: View {
    @Binding var host: GPUHost
    @Environment(\.dismiss) private var dismiss
    @State private var stream: GPUStream?
    @State private var result = DesktopCalibration()
    @State private var selected = Set<String>()
    @State private var error = ""
    @State private var generation = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("校准桌面显存")).font(.headline)
            if result.count == DesktopCalibration.sampleCount {
                Text(L("每张卡取 3 次桌面峰值，加 %@ MiB 余量。选择要应用的卡，回到设置后点「保存」。", DesktopCalibration.margin))
                ScrollView {
                    ForEach(result.indices.keys.sorted { result.indices[$0]! < result.indices[$1]! }, id: \.self) { id in
                        let peak = result.peaks[id]!
                        Toggle(isOn: Binding(get: { selected.contains(id) }, set: { enabled in
                            if enabled { selected.insert(id) } else { selected.remove(id) }
                        })) {
                            Text(L("卡 %@ · 峰值 %@ MiB · 基线 %@ → %@ MiB", result.indices[id]!, peak,
                                   host.baselines[id].map(String.init) ?? "—", peak + DesktopCalibration.margin))
                                .monospacedDigit()
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.frame(height: min(200, CGFloat(result.peaks.count) * 32))
            } else if stream != nil {
                ProgressView(L("正在读取桌面显存… %@/3", result.count), value: Double(result.count), total: 3)
            } else {
                Text(L("请先确认这台机器没有训练任务，保留平时使用的桌面应用。检查期间不会启动 GPU 任务。"))
                if !error.isEmpty { Text(error).foregroundStyle(.secondary) }
            }
            HStack {
                Spacer()
                Button(L("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                if result.count == DesktopCalibration.sampleCount {
                    Button(L("应用到设置")) {
                        host.calibrate(result.peaks.filter { selected.contains($0.key) }.mapValues { $0 + DesktopCalibration.margin })
                        dismiss()
                    }.disabled(selected.isEmpty).keyboardShortcut(.defaultAction)
                } else if stream == nil {
                    Button(L("确认空闲，开始检查")) { start() }
                }
            }
        }
        .padding(20).frame(width: 440).fixedSize(horizontal: false, vertical: true)
        .onDisappear { stop() }
    }

    private func stop() {
        generation = UUID()
        stream?.stop()
        stream = nil
    }

    private func start() {
        let token = UUID()
        generation = token
        error = ""
        result = DesktopCalibration()
        let target = host
        let settings = Settings.current
        stream = GPUStream(host: target, interval: 2, settings: settings) { sample in
            DispatchQueue.main.async {
                guard token == generation else { return }
                guard case let .ok(cards, _, newWindow) = sample, !newWindow || result.count == 0,
                      result.add(cards, host: target) else {
                    error = L("有计算任务、负载偏高或进程数据不完整。未更改基线。")
                    stop()
                    return
                }
                if result.count == DesktopCalibration.sampleCount {
                    selected = Set(result.peaks.keys)
                    stop()
                }
            }
        }
        stream?.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + settings.sshTimeout + 12) {
            guard token == generation else { return }
            error = L("检查超时。请确认 SSH 连接后重试。")
            stop()
        }
    }
}
