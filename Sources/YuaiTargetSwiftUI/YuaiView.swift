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

/// Strict 1-to-1 declarative SwiftUI output driver for Yuai.
/// Applies ONLY attributes, events, and styles explicitly passed down from the Yuai VM.
public struct YuaiRootView: View {
    @ObservedObject var host: YuaiHost

    public init(host: YuaiHost) {
        self.host = host
    }

    public var body: some View {
        if host.nodes.count == 1, let root = host.nodes.first {
            YuaiNodeView(host: host, node: root)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(host.nodes) { node in
                    YuaiNodeView(host: host, node: node)
                }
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
                if children.count == 1, let only = children.first {
                    YuaiNodeView(host: host, node: only)
                        .modifier(OptionalNavigationTitle(title: attrs["title"]))
                } else {
                    VStack(alignment: .leading, spacing: parsePt(style["gap"]) ?? 0) {
                        ForEach(children) { child in
                            YuaiNodeView(host: host, node: child)
                        }
                    }
                    .modifier(OptionalNavigationTitle(title: attrs["title"]))
                }
            }
            .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))

        case "Section", "ios::Section", "macos::Section":
            if let header = attrs["title"], !header.isEmpty {
                Section(header: Text(header)) {
                    ForEach(children) { child in
                        YuaiNodeView(host: host, node: child)
                    }
                }
                .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))
            } else {
                Section {
                    ForEach(children) { child in
                        YuaiNodeView(host: host, node: child)
                    }
                }
                .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))
            }

        case "Badge", "ios::Badge", "macos::Badge":
            Text(inlineText(children))
                .modifier(YuaiTextStyle(style: style, isMono: false, colorResolver: mapColor))
                .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))

        case "Heading", "h1", "h2", "h3":
            Text(inlineText(children))
                .modifier(YuaiTextStyle(style: style, isMono: false, colorResolver: mapColor))
                .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))
                .accessibilityAddTraits(.isHeader)

        case "Input", "input", "TextField", "ios::TextField":
            YuaiInputView(
                placeholder: attrs["placeholder"] ?? attrs["prompt"] ?? "",
                value: attrs["value"] ?? attrs["text"] ?? "",
                onInput: { newValue in
                    host.sendUserEvent(nodeId: node.id, event: "input", payload: newValue)
                }
            )
            .modifier(YuaiTextStyle(style: style, isMono: false, colorResolver: mapColor))
            .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))

        case "SecureField", "ios::SecureField":
            YuaiSecureInputView(
                placeholder: attrs["placeholder"] ?? "",
                value: attrs["value"] ?? "",
                onInput: { newValue in
                    host.sendUserEvent(nodeId: node.id, event: "input", payload: newValue)
                }
            )
            .modifier(YuaiTextStyle(style: style, isMono: false, colorResolver: mapColor))
            .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))

        case "Textarea", "textarea", "TextEditor", "ios::TextEditor":
            YuaiTextareaView(
                placeholder: attrs["placeholder"] ?? "",
                value: attrs["value"] ?? attrs["text"] ?? "",
                onInput: { newValue in
                    host.sendUserEvent(nodeId: node.id, event: "input", payload: newValue)
                }
            )
            .modifier(YuaiTextStyle(style: style, isMono: false, colorResolver: mapColor))
            .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))

        case "Select", "select", "Picker", "ios::Picker":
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
            .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))

        case "Checkbox", "Toggle":
            let isChecked = attrs["checked"] == "true" || attrs["checked"] == ""
            let isDisabled = attrs["disabled"] == "true" || attrs["disabled"] == ""
            YuaiToggleView(
                label: attrs["label"] ?? "",
                checked: isChecked,
                onChange: { next in
                    host.sendUserEvent(nodeId: node.id, event: "change", payload: next)
                }
            )
            .disabled(isDisabled)
            .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))

        case "Button", "button", "ios::Button":
            let isDisabled = attrs["disabled"] == "true" || attrs["disabled"] == ""
            let action: () -> Void = {
                if attrs["type"] == "submit", let submit = formSubmit {
                    submit()
                } else {
                    host.sendUserEvent(nodeId: node.id, event: "click")
                }
            }
            Button(action: action) {
                Text(inlineText(children))
                    .modifier(YuaiTextStyle(style: style, isMono: false, colorResolver: mapColor))
            }
            .disabled(isDisabled)
            .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))

        case "Form", "form":
            let submitAction: () -> Void = {
                host.sendUserEvent(nodeId: node.id, event: "submit")
            }
            VStack(alignment: .leading, spacing: parsePt(style["gap"]) ?? 0) {
                ForEach(children) { child in
                    YuaiNodeView(host: host, node: child)
                }
            }
            .environment(\.yuaiFormSubmit, submitAction)
            .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))

        case "ScrollView", "ios::ScrollView":
            let isHorizontal = attrs["axis"] == "horizontal" || style["overflow-x"] == "auto" || style["overflow-x"] == "scroll"
            ScrollView(isHorizontal ? .horizontal : .vertical) {
                if isHorizontal {
                    HStack(alignment: parseVerticalAlignment(style["align-items"]), spacing: parsePt(style["gap"]) ?? 0) {
                        ForEach(children) { child in
                            YuaiNodeView(host: host, node: child)
                        }
                    }
                } else {
                    VStack(alignment: parseHorizontalAlignment(style["align-items"]), spacing: parsePt(style["gap"]) ?? 0) {
                        ForEach(children) { child in
                            YuaiNodeView(host: host, node: child)
                        }
                    }
                }
            }
            .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))

        case "Divider", "hr":
            Divider()
                .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))

        case "Spacer":
            Spacer()

        case "List", "ul":
            VStack(alignment: parseHorizontalAlignment(style["align-items"]), spacing: parsePt(style["gap"]) ?? 0) {
                ForEach(children) { child in
                    YuaiNodeView(host: host, node: child)
                }
            }
            .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))

        case "Item", "li":
            let isClickable = events.contains("click")
            HStack(alignment: parseVerticalAlignment(style["align-items"]), spacing: parsePt(style["gap"]) ?? 0) {
                ForEach(children) { child in
                    YuaiNodeView(host: host, node: child)
                }
            }
            .modifier(YuaiTextStyle(style: style, isMono: false, colorResolver: mapColor))
            .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))
            .modifier(OptionalTapGesture(enabled: isClickable) {
                host.sendUserEvent(nodeId: node.id, event: "click")
            })

        case "Row", "HStack", "ios::HStack":
            let isClickable = events.contains("click")
            HStack(alignment: parseVerticalAlignment(style["align-items"]), spacing: parsePt(style["gap"]) ?? 0) {
                ForEach(children) { child in
                    YuaiNodeView(host: host, node: child)
                }
            }
            .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))
            .modifier(OptionalTapGesture(enabled: isClickable) {
                host.sendUserEvent(nodeId: node.id, event: "click")
            })

        case "Text", "p", "Span", "span", "Code", "code", "ios::Text":
            let isMono = tag == "Code" || tag == "code"
            Text(inlineText(children))
                .modifier(YuaiTextStyle(style: style, isMono: isMono, colorResolver: mapColor))
                .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))

        case "Label", "ios::Label":
            if let sysImg = attrs["systemImage"], !sysImg.isEmpty {
                Label(attrs["title"] ?? inlineText(children), systemImage: sysImg)
                    .modifier(YuaiTextStyle(style: style, isMono: false, colorResolver: mapColor))
                    .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))
            } else {
                Text(attrs["title"] ?? inlineText(children))
                    .modifier(YuaiTextStyle(style: style, isMono: false, colorResolver: mapColor))
                    .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))
            }

        case "Image", "ios::Image":
            if let sysName = attrs["systemName"], !sysName.isEmpty {
                Image(systemName: sysName)
                    .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))
            } else if let name = attrs["name"] ?? attrs["src"], !name.isEmpty {
                Image(name)
                    .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))
            }

        case "Link", "ios::Link":
            if let raw = attrs["destination"] ?? attrs["href"], let url = URL(string: raw) {
                Link(attrs["title"] ?? inlineText(children), destination: url)
                    .modifier(YuaiTextStyle(style: style, isMono: false, colorResolver: mapColor))
                    .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))
            }

        case "ProgressView", "ios::ProgressView":
            if let v = attrs["value"].flatMap(Double.init), let t = attrs["total"].flatMap(Double.init), t > 0 {
                ProgressView(value: v, total: t)
                    .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))
            } else {
                ProgressView()
                    .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))
            }

        case "Slider", "ios::Slider":
            YuaiSliderView(
                value: attrs["value"].flatMap(Double.init) ?? 0,
                minVal: attrs["min"].flatMap(Double.init) ?? 0,
                maxVal: attrs["max"].flatMap(Double.init) ?? 1,
                onChange: { v in host.sendUserEvent(nodeId: node.id, event: "change", payload: v) }
            )
            .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))

        case "Stepper", "ios::Stepper":
            YuaiStepperView(
                label: attrs["label"] ?? inlineText(children),
                value: attrs["value"].flatMap(Double.init) ?? 0,
                step: attrs["step"].flatMap(Double.init) ?? 1,
                onChange: { v in host.sendUserEvent(nodeId: node.id, event: "change", payload: v) }
            )
            .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))

        case "ZStack", "ios::ZStack":
            ZStack {
                ForEach(children) { child in
                    YuaiNodeView(host: host, node: child)
                }
            }
            .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))

        case "LazyVStack", "ios::LazyVStack":
            LazyVStack(alignment: parseHorizontalAlignment(style["align-items"]), spacing: parsePt(style["gap"]) ?? 0) {
                ForEach(children) { child in
                    YuaiNodeView(host: host, node: child)
                }
            }
            .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))

        case "LazyHStack", "ios::LazyHStack":
            LazyHStack(alignment: parseVerticalAlignment(style["align-items"]), spacing: parsePt(style["gap"]) ?? 0) {
                ForEach(children) { child in
                    YuaiNodeView(host: host, node: child)
                }
            }
            .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))

        case "Group", "ios::Group":
            Group {
                ForEach(children) { child in
                    YuaiNodeView(host: host, node: child)
                }
            }

        case "GroupBox", "ios::GroupBox":
            GroupBox(attrs["label"] ?? "") {
                ForEach(children) { child in
                    YuaiNodeView(host: host, node: child)
                }
            }
            .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))

        case "DisclosureGroup", "ios::DisclosureGroup":
            DisclosureGroup(attrs["label"] ?? "") {
                ForEach(children) { child in
                    YuaiNodeView(host: host, node: child)
                }
            }
            .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))

        case "TabView", "ios::TabView":
            TabView {
                ForEach(children) { child in
                    YuaiNodeView(host: host, node: child)
                }
            }
            .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))

        case "Menu", "ios::Menu":
            Menu(attrs["label"] ?? "") {
                ForEach(children) { child in
                    YuaiNodeView(host: host, node: child)
                }
            }
            .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))

        case "Grid", "ios::Grid":
            Grid(horizontalSpacing: parsePt(style["column-gap"] ?? style["gap"]) ?? 0, verticalSpacing: parsePt(style["row-gap"] ?? style["gap"]) ?? 0) {
                ForEach(children) { child in
                    YuaiNodeView(host: host, node: child)
                }
            }
            .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))

        case "GridRow", "ios::GridRow":
            GridRow {
                ForEach(children) { child in
                    YuaiNodeView(host: host, node: child)
                }
            }

        case "LabeledContent", "ios::LabeledContent":
            LabeledContent(attrs["label"] ?? "") {
                ForEach(children) { child in
                    YuaiNodeView(host: host, node: child)
                }
            }
            .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))

        case "VStack", "ios::VStack", "Column":
            let isClickable = events.contains("click")
            VStack(alignment: parseHorizontalAlignment(style["align-items"]), spacing: parsePt(style["gap"]) ?? 0) {
                ForEach(children) { child in
                    YuaiNodeView(host: host, node: child)
                }
            }
            .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))
            .modifier(OptionalTapGesture(enabled: isClickable) {
                host.sendUserEvent(nodeId: node.id, event: "click")
            })

        default:
            if children.count == 1,
               let only = children.first,
               only.tag == "NavigationStack" || only.tag == "ios::NavigationStack" || only.tag == "macos::NavigationStack" {
                YuaiNodeView(host: host, node: only)
            } else {
                let isClickable = events.contains("click")
                VStack(alignment: parseHorizontalAlignment(style["align-items"]), spacing: parsePt(style["gap"]) ?? 0) {
                    ForEach(children) { child in
                        YuaiNodeView(host: host, node: child)
                    }
                }
                .modifier(YuaiContainerStyle(style: style, colorResolver: mapColor))
                .modifier(OptionalTapGesture(enabled: isClickable) {
                    host.sendUserEvent(nodeId: node.id, event: "click")
                })
            }
        }
    }

    private func inlineText(_ children: [YuaiNode]) -> String {
        children.compactMap { child in
            if child.kind == "text" { return child.text }
            return inlineText(child.children ?? [])
        }.joined(separator: " ")
    }

    private func parseHorizontalAlignment(_ raw: String?) -> HorizontalAlignment {
        switch raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "center": return .center
        case "end", "flex-end", "trailing": return .trailing
        default: return .leading
        }
    }

    private func parseVerticalAlignment(_ raw: String?) -> VerticalAlignment {
        switch raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "start", "flex-start", "top": return .top
        case "end", "flex-end", "bottom": return .bottom
        default: return .center
        }
    }

    private func parsePt(_ raw: String?) -> CGFloat? {
        guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        if s.hasSuffix("rem"), let v = Double(s.dropLast(3)) { return CGFloat(v * 16.0) }
        if s.hasSuffix("px"), let v = Double(s.dropLast(2)) { return CGFloat(v) }
        if s.hasSuffix("pt"), let v = Double(s.dropLast(2)) { return CGFloat(v) }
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

private struct OptionalNavigationTitle: ViewModifier {
    let title: String?
    func body(content: Content) -> some View {
        if let title, !title.isEmpty {
            content.navigationTitle(title)
        } else {
            content
        }
    }
}

private struct OptionalTapGesture: ViewModifier {
    let enabled: Bool
    let action: () -> Void
    func body(content: Content) -> some View {
        if enabled {
            content.contentShape(Rectangle()).onTapGesture(perform: action)
        } else {
            content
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
            .onAppear { localText = value }
            .onChange(of: value) { _, newValue in
                if localText != newValue { localText = newValue }
            }
            .onChange(of: localText) { _, newValue in
                if newValue != value { onInput(newValue) }
            }
    }
}

private struct YuaiSecureInputView: View {
    let placeholder: String
    let value: String
    let onInput: (String) -> Void
    @State private var localText: String = ""

    var body: some View {
        SecureField(placeholder, text: $localText)
            .onAppear { localText = value }
            .onChange(of: value) { _, newValue in
                if localText != newValue { localText = newValue }
            }
            .onChange(of: localText) { _, newValue in
                if newValue != value { onInput(newValue) }
            }
    }
}

private struct YuaiSliderView: View {
    let value: Double
    let minVal: Double
    let maxVal: Double
    let onChange: (Double) -> Void
    @State private var localValue: Double = 0

    var body: some View {
        Slider(value: $localValue, in: minVal...max(maxVal, minVal + 0.001))
            .onAppear { localValue = value }
            .onChange(of: value) { _, newValue in
                if localValue != newValue { localValue = newValue }
            }
            .onChange(of: localValue) { _, newValue in
                if newValue != value { onChange(newValue) }
            }
    }
}

private struct YuaiStepperView: View {
    let label: String
    let value: Double
    let step: Double
    let onChange: (Double) -> Void
    @State private var localValue: Double = 0

    var body: some View {
        Stepper(label, value: $localValue, step: step)
            .onAppear { localValue = value }
            .onChange(of: value) { _, newValue in
                if localValue != newValue { localValue = newValue }
            }
            .onChange(of: localValue) { _, newValue in
                if newValue != value { onChange(newValue) }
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
            .onAppear { localText = value }
            .onChange(of: value) { _, newValue in
                if localText != newValue { localText = newValue }
            }
            .onChange(of: localText) { _, newValue in
                if newValue != value { onInput(newValue) }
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
        .onAppear { selection = value }
        .onChange(of: value) { _, newValue in
            if selection != newValue { selection = newValue }
        }
        .onChange(of: selection) { _, newValue in
            if newValue != value { onChange(newValue) }
        }
    }
}

private struct YuaiToggleView: View {
    let label: String
    let checked: Bool
    let onChange: (Bool) -> Void
    @State private var localChecked: Bool = false

    var body: some View {
        let toggle = Toggle(label, isOn: $localChecked)
            .onAppear { localChecked = checked }
            .onChange(of: checked) { _, newValue in
                if localChecked != newValue { localChecked = newValue }
            }
            .onChange(of: localChecked) { _, newValue in
                if newValue != checked { onChange(newValue) }
            }
        if label.isEmpty {
            toggle.labelsHidden()
        } else {
            toggle
        }
    }
}

/// Applies ONLY text styles explicitly passed down from Yuai.
private struct YuaiTextStyle: ViewModifier {
    let style: [String: String]
    let isMono: Bool
    let colorResolver: (String?) -> Color?

    private func parsePt(_ raw: String?) -> CGFloat? {
        guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        if s.hasSuffix("rem"), let v = Double(s.dropLast(3)) { return CGFloat(v * 16.0) }
        if s.hasSuffix("px"), let v = Double(s.dropLast(2)) { return CGFloat(v) }
        if s.hasSuffix("pt"), let v = Double(s.dropLast(2)) { return CGFloat(v) }
        return Double(s).map { CGFloat($0) }
    }

    private func parseWeight(_ raw: String?) -> Font.Weight? {
        switch raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "100", "thin": return .thin
        case "200", "extralight": return .ultraLight
        case "300", "light": return .light
        case "400", "normal", "regular": return .regular
        case "500", "medium": return .medium
        case "600", "semibold": return .semibold
        case "700", "bold": return .bold
        case "800", "extrabold": return .heavy
        case "900", "black": return .black
        default: return nil
        }
    }

    func body(content: Content) -> some View {
        let fontSize = parsePt(style["font-size"])
        let mono = isMono || style["font-family"] == "monospace" || style["font-family"] == "mono"
        let weight = parseWeight(style["font-weight"])
        let fg = colorResolver(style["color"])
        let isStrike = style["text-decoration"]?.contains("line-through") == true
        let isUnderline = style["text-decoration"]?.contains("underline") == true

        content
            .modifier(OptionalFont(size: fontSize, mono: mono))
            .modifier(OptionalWeight(weight: weight))
            .modifier(OptionalForeground(color: fg))
            .strikethrough(isStrike)
            .underline(isUnderline)
    }
}

private struct OptionalFont: ViewModifier {
    let size: CGFloat?
    let mono: Bool
    func body(content: Content) -> some View {
        if let size {
            content.font(.system(size: size, design: mono ? .monospaced : .default))
        } else if mono {
            content.font(.system(.body, design: .monospaced))
        } else {
            content
        }
    }
}

private struct OptionalWeight: ViewModifier {
    let weight: Font.Weight?
    func body(content: Content) -> some View {
        if let weight { content.fontWeight(weight) } else { content }
    }
}

private struct OptionalForeground: ViewModifier {
    let color: Color?
    func body(content: Content) -> some View {
        if let color { content.foregroundStyle(color) } else { content }
    }
}

/// Applies ONLY layout/box styles explicitly passed down from Yuai.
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

    private func parseBorder(_ raw: String?) -> (CGFloat, Color)? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty, raw != "none", raw != "0" else { return nil }
        let parts = raw.split(separator: " ").map(String.init)
        let width = parts.compactMap { parsePt($0) }.first ?? 1
        let color = parts.compactMap { colorResolver($0) }.first ?? .primary
        return (width, color)
    }

    func body(content: Content) -> some View {
        let padAll = parsePt(style["padding"])
        let padTop = parsePt(style["padding-top"] ?? style["padding-vertical"]) ?? padAll
        let padBottom = parsePt(style["padding-bottom"] ?? style["padding-vertical"]) ?? padAll
        let padLeading = parsePt(style["padding-left"] ?? style["padding-horizontal"]) ?? padAll
        let padTrailing = parsePt(style["padding-right"] ?? style["padding-horizontal"]) ?? padAll
        let hasPadding = padTop != nil || padBottom != nil || padLeading != nil || padTrailing != nil

        let marginAll = parsePt(style["margin"])
        let mTop = parsePt(style["margin-top"] ?? style["margin-vertical"]) ?? marginAll
        let mBottom = parsePt(style["margin-bottom"] ?? style["margin-vertical"]) ?? marginAll
        let mLeading = parsePt(style["margin-left"] ?? style["margin-horizontal"]) ?? marginAll
        let mTrailing = parsePt(style["margin-right"] ?? style["margin-horizontal"]) ?? marginAll
        let hasMargin = mTop != nil || mBottom != nil || mLeading != nil || mTrailing != nil

        let radius = parsePt(style["corner-radius"] ?? style["border-radius"])
        let bg = colorResolver(style["background"] ?? style["background-color"])
        let border = parseBorder(style["border"])
        let opacity = style["opacity"].flatMap(Double.init).map { min(max($0, 0), 1) }
        let isFullWidth = style["width"] == "100%"
        let fixedWidth = isFullWidth ? nil : parsePt(style["width"])
        let fixedHeight = parsePt(style["height"])

        content
            .modifier(OptionalFrame(width: fixedWidth, height: fixedHeight, fullWidth: isFullWidth))
            .modifier(OptionalEdgePadding(enabled: hasPadding, top: padTop ?? 0, leading: padLeading ?? 0, bottom: padBottom ?? 0, trailing: padTrailing ?? 0))
            .modifier(OptionalBackground(color: bg, radius: radius ?? 0))
            .modifier(OptionalClip(radius: radius))
            .modifier(OptionalBorder(border: border, radius: radius ?? 0))
            .modifier(OptionalOpacity(opacity: opacity))
            .modifier(OptionalEdgePadding(enabled: hasMargin, top: mTop ?? 0, leading: mLeading ?? 0, bottom: mBottom ?? 0, trailing: mTrailing ?? 0))
    }
}

private struct OptionalFrame: ViewModifier {
    let width: CGFloat?
    let height: CGFloat?
    let fullWidth: Bool
    func body(content: Content) -> some View {
        if fullWidth {
            content.frame(maxWidth: .infinity, alignment: .leading)
        } else if width != nil || height != nil {
            content.frame(width: width, height: height, alignment: .leading)
        } else {
            content
        }
    }
}

private struct OptionalEdgePadding: ViewModifier {
    let enabled: Bool
    let top: CGFloat
    let leading: CGFloat
    let bottom: CGFloat
    let trailing: CGFloat
    func body(content: Content) -> some View {
        if enabled {
            content.padding(EdgeInsets(top: top, leading: leading, bottom: bottom, trailing: trailing))
        } else {
            content
        }
    }
}

private struct OptionalBackground: ViewModifier {
    let color: Color?
    let radius: CGFloat
    func body(content: Content) -> some View {
        if let color {
            content.background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(color))
        } else {
            content
        }
    }
}

private struct OptionalClip: ViewModifier {
    let radius: CGFloat?
    func body(content: Content) -> some View {
        if let radius, radius > 0 {
            content.clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            content
        }
    }
}

private struct OptionalBorder: ViewModifier {
    let border: (CGFloat, Color)?
    let radius: CGFloat
    func body(content: Content) -> some View {
        if let (width, color) = border {
            content.overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(color, lineWidth: width)
            )
        } else {
            content
        }
    }
}

private struct OptionalOpacity: ViewModifier {
    let opacity: Double?
    func body(content: Content) -> some View {
        if let opacity { content.opacity(opacity) } else { content }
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
        if let label, !label.isEmpty { content.accessibilityLabel(label) } else { content }
    }
}

private struct OptionalA11yHint: ViewModifier {
    let hint: String?
    func body(content: Content) -> some View {
        if let hint, !hint.isEmpty { content.accessibilityHint(hint) } else { content }
    }
}
