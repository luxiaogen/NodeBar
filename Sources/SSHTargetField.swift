import AppKit
import SwiftUI

struct SSHTargetField: View {
    @Binding var host: GPUHost
    let taken: Set<String>
    @State private var aliases: [String]?
    @State private var query: String?
    @State private var highlighted: String?

    private var matches: [String] {
        SSHAliases.matches(aliases ?? [], query: query ?? "", taken: taken)
    }

    var body: some View {
        let items = matches
        let expanded = query == "" || !items.isEmpty
        TargetInput(text: host.ssh, expanded: expanded, toggle: {
            show(expanded ? nil : "")
        }, edit: { text in
            host.ssh = text
            show(text)
        }, command: command, close: { show(nil) })
        .frame(maxWidth: .infinity)
        .overlay(alignment: .top) {
            if expanded, aliases != nil {
                suggestions(items)
                    .offset(y: 28)
            }
        }
        .task(id: query?.isEmpty) {
            guard query != nil else { return }
            if query != "", aliases != nil { return }
            let values = await Task.detached(priority: .userInitiated) { SSHAliases.read() }.value
            if !Task.isCancelled { aliases = values }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            if query != nil { show(nil) }
        }
        .onDisappear { show(nil) }
    }

    private func show(_ text: String?) {
        query = text
        highlighted = nil
        if text == nil { aliases = nil }
    }

    private func choose(_ alias: String) {
        SSHAliases.select(alias, for: &host, taken: taken)
        show(nil)
    }

    private func command(_ selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.moveUp(_:)):
            if query != "" && matches.isEmpty { show(""); return true }
            let available = matches.prefix { !taken.contains($0) }
            guard !available.isEmpty else { return false }
            let down = selector == #selector(NSResponder.moveDown(_:))
            if let index = highlighted.flatMap(available.firstIndex) {
                highlighted = available[min(max(index + (down ? 1 : -1), 0), available.count - 1)]
            } else {
                highlighted = down ? available.first : available.last
            }
        case #selector(NSResponder.insertNewline(_:)):
            guard let highlighted else { return false }
            choose(highlighted)
        case #selector(NSResponder.cancelOperation(_:)) where query != nil:
            show(nil)
        default: return false
        }
        return true
    }

    private func suggestions(_ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(items.isEmpty ? L("没有找到本机别名，可直接输入 SSH 目标") : L("本机 SSH 别名"))
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8).padding(.vertical, 4)
            if !items.isEmpty {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(items, id: \.self) { alias in
                                let used = taken.contains(alias)
                                let active = highlighted == alias && !used
                                Button {
                                    choose(alias)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: used ? "checkmark" : "desktopcomputer")
                                            .frame(width: 16)
                                        Text(verbatim: alias).font(.system(.body, design: .monospaced))
                                            .lineLimit(1).truncationMode(.middle)
                                        Spacer(minLength: 4)
                                        if used { Text(L("已添加")).font(.callout) }
                                    }
                                    .padding(.horizontal, 8)
                                    .frame(height: 28)
                                    .contentShape(Rectangle())
                                    .foregroundColor(active ? .white : .primary)
                                    .background(active ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 5))
                                }
                                .buttonStyle(.plain)
                                .disabled(used)
                                .onHover { inside in
                                    if inside && !used { highlighted = alias }
                                    else if highlighted == alias { highlighted = nil }
                                }
                            }
                        }
                    }
                    .frame(height: CGFloat(min(6, items.count)) * 28)
                    .onChange(of: highlighted) { if let id = $0 { reader.scrollTo(id) } }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(5)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary))
        .shadow(color: .black.opacity(0.18), radius: 9, y: 4)
    }
}

// macOS 13 的字段编辑器先收到方向键。只处理候选列表的命令，其余交还给系统。
private struct TargetInput: NSViewRepresentable {
    let text: String
    let expanded: Bool
    let toggle: () -> Void
    let edit: (String) -> Void
    let command: (Selector) -> Bool
    let close: () -> Void

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.delegate = field
        field.cell = InsetCell(textCell: "")
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.isEditable = true
        field.isSelectable = true
        field.usesSingleLineMode = true
        field.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        field.placeholderString = L("选择 SSH 别名或输入 user@host")
        field.setAccessibilityLabel(L("SSH 目标"))
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let button = field.button
        button.isBordered = false
        button.target = field
        button.action = #selector(Field.toggleList)
        button.toolTip = L("本机 SSH 别名")
        button.setAccessibilityLabel(L("本机 SSH 别名"))
        field.addSubview(button)
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        field.input = self
        field.toolTip = text.isEmpty ? nil : text
        if field.stringValue != text { field.stringValue = text }
        field.button.image = NSImage(systemSymbolName: expanded ? "chevron.up" : "chevron.down", accessibilityDescription: nil)
    }

    final class InsetCell: NSTextFieldCell {
        override func drawingRect(forBounds rect: NSRect) -> NSRect {
            super.drawingRect(forBounds: rect).divided(atDistance: 24, from: .maxXEdge).remainder
        }
    }

    final class Field: NSTextField, NSTextFieldDelegate {
        var input: TargetInput!
        let button = NSButton()

        override func layout() {
            super.layout()
            button.frame = bounds.divided(atDistance: 26, from: .maxXEdge).slice
        }

        @objc func toggleList() {
            if currentEditor() == nil { window?.makeFirstResponder(self) }
            input.toggle()
        }

        func controlTextDidChange(_ obj: Notification) { input.edit(stringValue) }
        func controlTextDidEndEditing(_ obj: Notification) { input.close() }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            !textView.hasMarkedText() && input.command(selector)
        }
    }
}
