import SwiftUI

/// Declarative SwiftUI output driver for Yuai — runs natively on both macOS and iOS.
public struct YuaiRootView: View {
    @ObservedObject var host: YuaiHost

    public init(host: YuaiHost) {
        self.host = host
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(host.nodes) { node in
                YuaiNodeView(host: host, node: node)
            }
        }
    }
}

private struct YuaiNodeView: View {
    @ObservedObject var host: YuaiHost
    let node: YuaiNode

    var body: some View {
        if node.kind == "text" {
            Text(node.text ?? "")
        } else {
            renderElement()
                .modifier(YuaiAccessibilityModifier(attrs: node.attrs ?? [:]))
        }
    }

    @ViewBuilder
    private func renderElement() -> some View {
        let tag = node.tag ?? "Box"
        let style = host.resolvedStyles(for: node)
        let children = node.children ?? []
        let attrs = node.attrs ?? [:]
        let events = node.events ?? []

        switch tag {
        case "Heading", "h1", "h2", "h3":
            Text(inlineText(children))
                .font(.title2.weight(.bold))
                .foregroundStyle(.primary)

        case "Input", "input":
            YuaiInputView(
                placeholder: attrs["placeholder"] ?? "",
                value: attrs["value"] ?? "",
                onInput: { newValue in
                    host.sendUserEvent(nodeId: node.id, event: "input", payload: newValue)
                }
            )

        case "Button", "button":
            Button(inlineText(children)) {
                host.sendUserEvent(nodeId: node.id, event: "click")
            }
            .buttonStyle(.borderedProminent)

        case "List", "ul":
            VStack(alignment: .leading, spacing: 8) {
                ForEach(children) { child in
                    YuaiNodeView(host: host, node: child)
                }
            }

        case "Item", "li":
            let isDone = style["text-decoration"] == "line-through"
            let isClickable = events.contains("click")
            HStack(spacing: 10) {
                Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isDone ? Color.secondary : Color.accentColor)
                    .font(.body)
                Text(inlineText(children))
                    .strikethrough(isDone, color: .secondary)
                    .foregroundStyle(mapColor(style["color"]) ?? .primary)
                    .fontWeight(style["font-weight"] == "bold" ? .bold : .regular)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 12)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.secondary.opacity(0.1))
            )
            .contentShape(Rectangle())
            .onTapGesture {
                if isClickable {
                    host.sendUserEvent(nodeId: node.id, event: "click")
                }
            }

        case "Row":
            HStack(spacing: parseSpacing(style["gap"]) ?? 8) {
                ForEach(children) { child in
                    YuaiNodeView(host: host, node: child)
                }
            }
            .modifier(YuaiContainerStyle(style: style))

        case "Text", "p", "span":
            let isStrike = style["text-decoration"] == "line-through"
            Text(inlineText(children))
                .strikethrough(isStrike)
                .foregroundStyle(mapColor(style["color"]) ?? .primary)
                .fontWeight(style["font-weight"] == "bold" ? .bold : .regular)

        default:
            VStack(alignment: .leading, spacing: parseSpacing(style["gap"]) ?? 10) {
                ForEach(children) { child in
                    YuaiNodeView(host: host, node: child)
                }
            }
            .modifier(YuaiContainerStyle(style: style))
        }
    }

    private func inlineText(_ children: [YuaiNode]) -> String {
        children.compactMap { child in
            if child.kind == "text" { return child.text }
            return inlineText(child.children ?? [])
        }.joined(separator: " ")
    }

    private func parseSpacing(_ raw: String?) -> CGFloat? {
        guard let raw else { return nil }
        if raw.hasSuffix("rem"), let v = Double(raw.dropLast(3)) {
            return CGFloat(v * 16.0)
        }
        if raw.hasSuffix("px"), let v = Double(raw.dropLast(2)) {
            return CGFloat(v)
        }
        return nil
    }

    private func mapColor(_ raw: String?) -> Color? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        if raw.hasPrefix("#") {
            let hex = String(raw.dropFirst())
            if hex.count == 6, let val = UInt64(hex, radix: 16) {
                let r = Double((val >> 16) & 0xFF) / 255.0
                let g = Double((val >> 8) & 0xFF) / 255.0
                let b = Double(val & 0xFF) / 255.0
                return Color(red: r, green: g, blue: b)
            }
            if hex.count == 3, let val = UInt64(hex, radix: 16) {
                let r = Double(((val >> 8) & 0xF) * 17) / 255.0
                let g = Double(((val >> 4) & 0xF) * 17) / 255.0
                let b = Double((val & 0xF) * 17) / 255.0
                return Color(red: r, green: g, blue: b)
            }
        }
        switch raw.lowercased() {
        case "white": return .white
        case "black": return .black
        case "red": return .red
        case "green": return .green
        case "yellow": return .yellow
        case "blue": return .blue
        case "cyan": return .cyan
        case "orange": return .orange
        case "pink": return .pink
        case "magenta", "purple": return .purple
        case "gray", "grey", "dim", "secondary": return .secondary
        case "primary": return .primary
        case "accent": return .accentColor
        case "transparent", "clear": return .clear
        default: return nil
        }
    }
}

private struct YuaiInputView: View {
    let placeholder: String
    let value: String
    let onInput: (String) -> Void
    @State private var localText: String = ""

    var body: some View {
        TextField(placeholder, text: $localText)
            .textFieldStyle(.roundedBorder)
            .onAppear { localText = value }
            .onChange(of: value) { _, newValue in
                if localText != newValue {
                    localText = newValue
                }
            }
            .onChange(of: localText) { _, newValue in
                if newValue != value {
                    onInput(newValue)
                }
            }
    }
}

private struct YuaiContainerStyle: ViewModifier {
    let style: [String: String]

    private func parsePt(_ raw: String?) -> CGFloat? {
        guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        if s.hasSuffix("rem"), let v = Double(s.dropLast(3)) { return CGFloat(v * 16.0) }
        if s.hasSuffix("px"), let v = Double(s.dropLast(2)) { return CGFloat(v) }
        if s.hasSuffix("pt"), let v = Double(s.dropLast(2)) { return CGFloat(v) }
        return Double(s).map { CGFloat($0) }
    }

    func body(content: Content) -> some View {
        let padAll = parsePt(style["padding"])
        let padTop = parsePt(style["padding-top"] ?? style["padding-vertical"]) ?? padAll ?? 0
        let padBottom = parsePt(style["padding-bottom"] ?? style["padding-vertical"]) ?? padAll ?? 0
        let padLeading = parsePt(style["padding-left"] ?? style["padding-horizontal"]) ?? padAll ?? 0
        let padTrailing = parsePt(style["padding-right"] ?? style["padding-horizontal"]) ?? padAll ?? 0
        let radius = parsePt(style["corner-radius"] ?? style["border-radius"]) ?? 0
        let rawBorder = style["border"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasBorder = rawBorder != nil && rawBorder != "none" && rawBorder != "0"
        let opacity = style["opacity"].flatMap(Double.init).map { min(max($0, 0), 1) } ?? 1.0

        content
            .padding(EdgeInsets(top: padTop, leading: padLeading, bottom: padBottom, trailing: padTrailing))
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                Group {
                    if hasBorder {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .stroke(Color.secondary.opacity(0.35), lineWidth: 1)
                    }
                }
            )
            .opacity(opacity)
    }
}

private struct YuaiAccessibilityModifier: ViewModifier {
    let attrs: [String: String]

    func body(content: Content) -> some View {
        let label = attrs["a11y-label"]
        let hint = attrs["a11y-hint"]
        let role = attrs["a11y-role"]
        let traits: AccessibilityTraits = role == "header" ? .isHeader : (role == "button" ? .isButton : [])
        content
            .modifier(OptionalA11yLabel(label: label))
            .modifier(OptionalA11yHint(hint: hint))
            .accessibilityAddTraits(traits)
    }
}

private struct OptionalA11yLabel: ViewModifier {
    let label: String?
    func body(content: Content) -> some View {
        if let label, !label.isEmpty {
            content.accessibilityLabel(label)
        } else {
            content
        }
    }
}

private struct OptionalA11yHint: ViewModifier {
    let hint: String?
    func body(content: Content) -> some View {
        if let hint, !hint.isEmpty {
            content.accessibilityHint(hint)
        } else {
            content
        }
    }
}
