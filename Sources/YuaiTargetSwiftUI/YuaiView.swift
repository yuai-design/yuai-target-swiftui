import SwiftUI

/// Environment hook so `<Button type="submit">` inside a `<Form>` triggers the enclosing form's `submit` event.
private struct YuaiFormSubmitKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    var yuaiFormSubmit: (() -> Void)? {
        get { self[YuaiFormSubmitKey.self] }
        set { self[YuaiFormSubmitKey.self] = newValue }
    }
}

/// Declarative SwiftUI output driver for Yuai — runs natively on both macOS and iOS.
public struct YuaiRootView: View {
    @ObservedObject var host: YuaiHost

    public init(host: YuaiHost) {
        self.host = host
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(host.nodes) { node in
                YuaiNodeView(host: host, node: node)
            }
        }
    }
}

private struct YuaiNodeView: View {
    @ObservedObject var host: YuaiHost
    @Environment(\.yuaiFormSubmit) private var formSubmit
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
        case "NavigationStack", "ios::NavigationStack", "macos::NavigationStack":
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: parseSpacing(style["gap"]) ?? 14) {
                        ForEach(children) { child in
                            YuaiNodeView(host: host, node: child)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .navigationTitle(attrs["title"] ?? "")
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case "Section", "ios::Section", "macos::Section":
            VStack(alignment: .leading, spacing: 8) {
                if let header = attrs["title"], !header.isEmpty {
                    Text(header.uppercased())
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
                VStack(alignment: .leading, spacing: parseSpacing(style["gap"]) ?? 8) {
                    ForEach(children) { child in
                        YuaiNodeView(host: host, node: child)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.secondary.opacity(0.09))
                )
            }

        case "Badge", "ios::Badge", "macos::Badge":
            Text(inlineText(children))
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .foregroundStyle(mapColor(style["color"]) ?? .accentColor)
                .background(
                    Capsule()
                        .fill((mapColor(style["background"]) ?? Color.accentColor).opacity(0.16))
                )

        case "Heading", "h1", "h2", "h3":
            Text(inlineText(children))
                .font(.title2.weight(.bold))
                .foregroundStyle(mapColor(style["color"]) ?? .primary)

        case "Input", "input":
            YuaiInputView(
                placeholder: attrs["placeholder"] ?? "",
                value: attrs["value"] ?? "",
                onInput: { newValue in
                    host.sendUserEvent(nodeId: node.id, event: "input", payload: newValue)
                }
            )

        case "Textarea", "textarea":
            YuaiTextareaView(
                placeholder: attrs["placeholder"] ?? "",
                value: attrs["value"] ?? "",
                onInput: { newValue in
                    host.sendUserEvent(nodeId: node.id, event: "input", payload: newValue)
                }
            )

        case "Select", "select":
            let options: [(String, String)] = children.compactMap { child in
                guard child.tag == "Option" || child.tag == "option" else { return nil }
                let label = inlineText(child.children ?? [])
                let val = child.attrs?["value"] ?? label
                return (val, label)
            }
            YuaiSelectView(
                label: attrs["yuai:label"] ?? attrs["a11y-label"] ?? "",
                value: attrs["value"] ?? options.first?.0 ?? "",
                options: options,
                onChange: { newValue in
                    host.sendUserEvent(nodeId: node.id, event: "change", payload: newValue)
                }
            )

        case "Checkbox", "Toggle":
            let isChecked = attrs["checked"] == "true" || attrs["checked"] == ""
            let isDisabled = attrs["disabled"] == "true" || attrs["disabled"] == ""
            YuaiToggleView(
                label: attrs["yuai:label"] ?? attrs["a11y-label"] ?? "",
                checked: isChecked,
                onChange: { next in
                    host.sendUserEvent(nodeId: node.id, event: "change", payload: next)
                }
            )
            .disabled(isDisabled)

        case "Button", "button":
            let isDisabled = attrs["disabled"] == "true" || attrs["disabled"] == ""
            let isSelected = attrs["data-selected"] == "true"
            let isPrimary = attrs["data-ui"] == "primary" || attrs["type"] == "submit" || isSelected
            let isSubtle = attrs["data-ui"] == "ghost" || attrs["data-ui"] == "subtle"
            let action: () -> Void = {
                if attrs["type"] == "submit", let submit = formSubmit {
                    submit()
                } else {
                    host.sendUserEvent(nodeId: node.id, event: "click")
                }
            }
            if isPrimary {
                Button(inlineText(children), action: action)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(isDisabled)
            } else if isSubtle {
                Button(inlineText(children), action: action)
                    .buttonStyle(.plain)
                    .foregroundStyle(mapColor(style["color"]) ?? .accentColor)
                    .disabled(isDisabled)
            } else {
                Button(inlineText(children), action: action)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isDisabled)
            }

        case "Form", "form":
            let submitAction: () -> Void = {
                host.sendUserEvent(nodeId: node.id, event: "submit")
            }
            VStack(alignment: .leading, spacing: parseSpacing(style["gap"]) ?? 10) {
                ForEach(children) { child in
                    YuaiNodeView(host: host, node: child)
                }
            }
            .environment(\.yuaiFormSubmit, submitAction)
            .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))

        case "ScrollView":
            ScrollView {
                VStack(alignment: .leading, spacing: parseSpacing(style["gap"]) ?? 10) {
                    ForEach(children) { child in
                        YuaiNodeView(host: host, node: child)
                    }
                }
            }
            .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))

        case "Divider", "hr":
            Divider()

        case "Spacer":
            Spacer(minLength: 4)

        case "List", "ul":
            VStack(alignment: .leading, spacing: parseSpacing(style["gap"]) ?? 8) {
                ForEach(children) { child in
                    YuaiNodeView(host: host, node: child)
                }
            }

        case "Item", "li":
            let isDone = style["text-decoration"] == "line-through"
            let isClickable = events.contains("click")
            HStack(spacing: 10) {
                if children.allSatisfy({ $0.kind == "text" }) {
                    Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isDone ? Color.secondary : Color.accentColor)
                        .font(.body)
                    Text(inlineText(children))
                        .strikethrough(isDone, color: .secondary)
                        .foregroundStyle(mapColor(style["color"]) ?? .primary)
                        .fontWeight(style["font-weight"] == "bold" ? .bold : .regular)
                    Spacer(minLength: 0)
                } else {
                    ForEach(children) { child in
                        YuaiNodeView(host: host, node: child)
                    }
                }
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
            let isClickable = events.contains("click")
            let isScrollableBar = attrs["data-ui"] == "projects" || attrs["data-ui"] == "status-tabs"
            let isIssueRow = attrs["data-ui"] == "issue-row"
            let isSelected = attrs["data-selected"] == "true"
            let rowContent = HStack(alignment: isIssueRow ? .top : .center, spacing: parseSpacing(style["gap"]) ?? 8) {
                ForEach(children) { child in
                    YuaiNodeView(host: host, node: child)
                }
            }
            if isScrollableBar {
                ScrollView(.horizontal, showsIndicators: false) {
                    rowContent
                }
            } else if isIssueRow {
                rowContent
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(isSelected ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.08))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(isSelected ? Color.accentColor : Color.secondary.opacity(0.2), lineWidth: isSelected ? 1.5 : 1)
                    )
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if isClickable {
                            host.sendUserEvent(nodeId: node.id, event: "click")
                        }
                    }
            } else {
                rowContent
                    .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if isClickable {
                            host.sendUserEvent(nodeId: node.id, event: "click")
                        }
                    }
            }

        case "Text", "p", "Span", "span", "Code", "code":
            let isStrike = style["text-decoration"] == "line-through"
            let isMono = tag == "Code" || tag == "code" || style["font-family"] == "monospace"
            let fontSize = parseSpacing(style["font-size"])
            Text(inlineText(children))
                .strikethrough(isStrike)
                .font(fontSize.map { .system(size: $0, design: isMono ? .monospaced : .default) } ?? (isMono ? .caption.monospaced() : .body))
                .foregroundStyle(mapColor(style["color"]) ?? (isMono ? .secondary : .primary))
                .fontWeight(style["font-weight"] == "bold" || style["font-weight"] == "600" || style["font-weight"] == "700" ? .semibold : .regular)
                .fixedSize(horizontal: false, vertical: true)

        default:
            if children.count == 1,
               let only = children.first,
               only.tag == "NavigationStack" || only.tag == "ios::NavigationStack" || only.tag == "macos::NavigationStack" {
                YuaiNodeView(host: host, node: only)
            } else {
                let isClickable = events.contains("click")
                VStack(alignment: .leading, spacing: parseSpacing(style["gap"]) ?? 10) {
                    ForEach(children) { child in
                        YuaiNodeView(host: host, node: child)
                    }
                }
                .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))
                .contentShape(Rectangle())
                .onTapGesture {
                    if isClickable {
                        host.sendUserEvent(nodeId: node.id, event: "click")
                    }
                }
            }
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
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasSuffix("rem"), let v = Double(s.dropLast(3)) {
            return CGFloat(v * 16.0)
        }
        if s.hasSuffix("px"), let v = Double(s.dropLast(2)) {
            return CGFloat(v)
        }
        if s.hasSuffix("pt"), let v = Double(s.dropLast(2)) {
            return CGFloat(v)
        }
        return Double(s).map { CGFloat($0) }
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

private struct YuaiTextareaView: View {
    let placeholder: String
    let value: String
    let onInput: (String) -> Void
    @State private var localText: String = ""

    var body: some View {
        TextField(placeholder, text: $localText, axis: .vertical)
            .lineLimit(3...6)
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

private struct YuaiSelectView: View {
    let label: String
    let value: String
    let options: [(String, String)]
    let onChange: (String) -> Void
    @State private var selection: String = ""

    var body: some View {
        Picker(label, selection: $selection) {
            ForEach(options, id: \.0) { opt in
                Text(opt.1).tag(opt.0)
            }
        }
        .pickerStyle(.menu)
        .onAppear { selection = value }
        .onChange(of: value) { _, newValue in
            if selection != newValue {
                selection = newValue
            }
        }
        .onChange(of: selection) { _, newValue in
            if newValue != value {
                onChange(newValue)
            }
        }
    }
}

private struct YuaiToggleView: View {
    let label: String
    let checked: Bool
    let onChange: (Bool) -> Void
    @State private var localChecked: Bool = false

    var body: some View {
        Toggle(label, isOn: $localChecked)
            .labelsHidden()
            .onAppear { localChecked = checked }
            .onChange(of: checked) { _, newValue in
                if localChecked != newValue {
                    localChecked = newValue
                }
            }
            .onChange(of: localChecked) { _, newValue in
                if newValue != checked {
                    onChange(newValue)
                }
            }
    }
}

private struct YuaiContainerStyle: ViewModifier {
    let style: [String: String]
    let colorResolver: (String?) -> Color?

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
        let bg = colorResolver(style["background"] ?? style["background-color"])
        let rawBorder = style["border"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasBorder = rawBorder != nil && rawBorder != "none" && rawBorder != "0"
        let opacity = style["opacity"].flatMap(Double.init).map { min(max($0, 0), 1) } ?? 1.0

        content
            .padding(EdgeInsets(top: padTop, leading: padLeading, bottom: padBottom, trailing: padTrailing))
            .background(
                Group {
                    if let bg {
                        RoundedRectangle(cornerRadius: radius, style: .continuous).fill(bg)
                    }
                }
            )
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
        let label = attrs["yuai:label"] ?? attrs["a11y-label"]
        let hint = attrs["yuai:hint"] ?? attrs["a11y-hint"]
        let role = attrs["yuai:role"] ?? attrs["a11y-role"]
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
