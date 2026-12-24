#if os(macOS)
    import AppKit
#endif
import RayonDesign
import SwiftUI

/// The control a setting gets, from its catalog entry: one table instead of
/// a view per setting. The few options with an editor of their own (fonts,
/// theme, palette, shortcuts) are named here too.
enum SettingControlKind {
    case toggle
    case slider(ClosedRange<Double>, step: Double)
    case number(min: Double?, max: Double?, step: Double, presets: [Setting.Option])
    case choice([Setting.Option])
    case color(presets: [Setting.Option])
    case text(placeholder: String)
    case list(placeholder: String)
    case flags([Setting.Feature])
    case pair(labels: [String])
    case scrollSpeed
    case duration(allowEmpty: Bool)
    case length
    case bytes
    case theme
    case palette
    case shortcuts
    case fontFamily(placeholder: String)
    case fontStyle
    case fontFeatures
    case fontVariations
    case codepointMap

    init(_ setting: Setting) {
        let widget = setting.widget
        let key = setting.key
        switch key {
        case "font-family": self = .fontFamily(placeholder: String(localized: "Built-in (JetBrains Mono)", bundle: .module)); return
        case "font-family-bold", "font-family-italic", "font-family-bold-italic": self = .fontFamily(placeholder: String(localized: "Same as the main font", bundle: .module)); return
        case "font-style", "font-style-bold", "font-style-italic", "font-style-bold-italic": self = .fontStyle; return
        case "font-feature": self = .fontFeatures; return
        case "font-variation", "font-variation-bold", "font-variation-italic", "font-variation-bold-italic": self = .fontVariations; return
        case "font-codepoint-map": self = .codepointMap; return
        case "scrollback-limit", "image-storage-limit": self = .bytes; return
        case "keybind": self = .shortcuts; return
        default: break
        }
        switch widget?.type {
        case "switch": self = .toggle
        case "range": self = .slider((widget?.min ?? 0) ... (widget?.max ?? 1), step: widget?.step ?? 0.01)
        case "number": self = .number(min: widget?.min, max: widget?.max, step: widget?.step ?? 1, presets: [])
        case "custom-number": self = .number(min: widget?.min, max: widget?.max, step: widget?.step ?? 1, presets: SettingsLayout.localized(key, widget?.presets ?? []))
        case "dropdown", "pill": self = .choice(SettingsLayout.localized(key, widget?.options ?? []))
        case "color": self = .color(presets: [])
        case "custom-color": self = .color(presets: SettingsLayout.localized(key, widget?.presets ?? []))
        case "feature-list": self = .flags((widget?.features ?? []).map {
                Setting.Feature(id: $0.id, label: SettingsLayout.optionName(key, value: $0.id, fallback: $0.label), defaultValue: $0.defaultValue)
            })
        case "dual-number": self = .pair(labels: widget?.labels.map { $0.map { SettingsLayout.optionName(key, value: $0, fallback: $0) } }
                ?? [String(localized: "First", bundle: .module), String(localized: "Second", bundle: .module)])
        case "scroll-multiplier": self = .scrollSpeed
        case "duration": self = .duration(allowEmpty: widget?.allowEmpty == true)
        case "number-units": self = .length
        case "theme": self = .theme
        case "palette": self = .palette
        case "repeatable-text": self = .list(placeholder: widget?.placeholder ?? String(localized: "Value", bundle: .module))
        default:
            self = setting.repeatable == true ? .list(placeholder: widget?.placeholder ?? String(localized: "Value", bundle: .module)) : .text(placeholder: widget?.placeholder ?? String(localized: "Not set", bundle: .module))
        }
    }

    /// Editors that take the row's whole width, under its title.
    var isWide: Bool {
        switch self {
        case .list, .flags, .palette, .shortcuts, .fontFeatures, .fontVariations, .codepointMap: true
        #if os(iOS)
            // Its rows come and go, and the system's row does not grow when
            // they no longer fit beside the title.
            case .fontFamily: true
        #endif
        default: false
        }
    }
}

/// One setting in a Form: its title and summary, marked while it is
/// changed, and its control. Reset and Ghostty's documentation are in its
/// context menu, so every row holds one control and nothing that comes and
/// goes beside it.
struct SettingRow: View {
    let setting: Setting
    var query = ""
    private var settings: TerminalSettings { .shared }
    @Environment(\.dynamicTypeSize) private var typeSize

    private var kind: SettingControlKind { SettingControlKind(setting) }

    private var isDisabled: Bool {
        switch setting.key {
        case "font-thicken-strength":
            settings.value("font-thicken") != "true"
        case "palette-harmonious":
            settings.value("palette-generate") != "true"
        default:
            false
        }
    }

    var body: some View {
        row
            .disabled(isDisabled)
            .contextMenu {
                SettingRowContextMenu(key: setting.key)
            }
    }

    @ViewBuilder private var row: some View {
        if case .shortcuts = kind {
            // The list has a page of its own; a search result points there.
            LabeledContent {
                let count = settings.parsedShortcuts.filter(\.applies).count
                Text("\(count) shortcuts", bundle: .module)
                    .foregroundStyle(.secondary)
            } label: {
                label
            }
        } else if case .theme = kind {
            ThemeSettingRows(label: label)
        } else if case .toggle = kind {
            Toggle(isOn: Binding(get: { settings.value(setting.key) == "true" }, set: { settings.set(setting.key, String($0)) })) {
                label
            }
        } else if kind.isWide || typeSize.isAccessibilitySize {
            // Beside a control the largest text sizes leave little room, and
            // the system's row cuts an explanation that wraps there.
            VStack(alignment: .leading, spacing: 8) {
                LabeledContent {} label: { label }
                SettingControl(setting: setting, kind: kind)
            }
        } else {
            LabeledContent {
                SettingControl(setting: setting, kind: kind)
            } label: {
                label
            }
        }
    }

    private var title: AttributedString {
        var text = AttributedString(SettingsLayout.title(setting))
        for token in query.split(whereSeparator: \.isWhitespace) {
            if let range = text.range(of: String(token), options: [.caseInsensitive, .diacriticInsensitive]) {
                text[range].foregroundColor = .accentColor
                text[range].font = .body.bold()
            }
        }
        return text
    }

    /// The form draws what comes after the title as an explanation.
    @ViewBuilder private var label: some View {
        HStack(spacing: 6) {
            Text(title)
            ModifiedIndicator(key: setting.key)
            if setting.deprecated != nil {
                Text("Deprecated", bundle: .module).font(.caption).foregroundStyle(.orange)
            }
        }
        let summary = SettingsLayout.summary(setting)
        if !summary.isEmpty {
            Text(summary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Isolates `isSet` observation inside the context menu so toggling between
/// default and modified values never re-evaluates `SettingRow.body`.
private struct SettingRowContextMenu: View {
    let key: String
    @Environment(\.openURL) private var openURL

    var body: some View {
        let settings = TerminalSettings.shared
        Button(.init("Reset to Default", bundle: .module)) { settings.reset(key) }
            .disabled(!settings.isSet(key))
        Button(.init("Ghostty Documentation", bundle: .module)) { openURL(Setting.documentationURL(key)) }
    }
}

/// Fixed-footprint modified indicator so toggling between default and custom
/// values does not invalidate the enclosing row's HStack layout. The mark is
/// only there when it applies: VoiceOver read a hidden one in a switch's name.
private struct ModifiedIndicator: View {
    let key: String

    var body: some View {
        ZStack {
            if TerminalSettings.shared.isSet(key) { ModifiedMark() }
        }
        .frame(width: 6, height: 6)
    }
}

/// The dot after a setting that differs from its default.
struct ModifiedMark: View {
    var body: some View {
        Circle()
            .fill(.tint)
            .frame(width: 6, height: 6)
            .help(.init("Changed from the default", bundle: .module))
            .accessibilityLabel(Text("Changed from the default", bundle: .module))
    }
}

/// The control for a kind of setting.
struct SettingControl: View {
    let setting: Setting
    let kind: SettingControlKind
    private var settings: TerminalSettings { .shared }
    @Environment(\.colorScheme) private var scheme

    private var key: String { setting.key }
    private var value: String { settings.value(key) }
    private func set(_ value: String) { settings.set(key, value) }

    var body: some View {
        switch kind {
        case .toggle, .shortcuts:
            EmptyView()
        case let .slider(range, step):
            SliderControl(
                title: SettingsLayout.title(setting),
                numericValue: Double(value) ?? range.lowerBound,
                displayText: value,
                range: range,
                step: step
            ) { set($0.configText) }
        case let .number(min, max, step, presets):
            HStack(spacing: 6) {
                if !presets.isEmpty {
                    Menu {
                        ForEach(presets) { preset in Button(preset.name) { set(preset.value) } }
                    } label: {
                        Text("Presets", bundle: .module)
                    }
                    .fixedSize()
                }
                CommitField(setting.widget?.placeholder ?? String(localized: "Default", bundle: .module), text: value, width: 90) { set($0) }
                Stepper(SettingsLayout.title(setting), onIncrement: { nudge(+1) }, onDecrement: { nudge(-1) })
                    .labelsHidden()
            }
            .help(rangeHelp(min, max))
        case let .choice(options):
            choice(options)
        case let .color(presets):
            ColorControl(
                effective: settings.effectiveColor(key, dark: scheme == .dark),
                value: settings.isSet(key) ? value : nil,
                presets: presets,
                title: SettingsLayout.title(setting)
            ) { set($0) }
        case let .text(placeholder):
            CommitField(placeholder, text: value, width: 200) { set($0) }
        case let .list(placeholder):
            ListEditor(key: key, placeholder: placeholder)
        case let .flags(features):
            FlagsEditor(value: value, features: features) { set($0) }
        case let .pair(labels):
            PairEditor(value: value, labels: labels, scroll: false, fallback: []) { set($0) }
        case .scrollSpeed:
            PairEditor(value: value, labels: [String(localized: "Trackpad", bundle: .module), String(localized: "Wheel", bundle: .module)], scroll: true,
                       fallback: PairValue.parse(setting.defaultValue.values.first ?? "", scroll: true).values) { set($0) }
        case let .duration(allowEmpty):
            DurationEditor(value: value, allowEmpty: allowEmpty) { set($0) }
        case .length:
            LengthEditor(value: value) { set($0) }
        case .bytes:
            BytesEditor(title: SettingsLayout.title(setting), value: value) { set($0) }
        case .theme:
            EmptyView()
        case .palette:
            PaletteEditor()
        case let .fontFamily(placeholder):
            FontFamilyEditor(key: key, placeholder: placeholder)
        case .fontStyle:
            FontStylePicker(key: key)
        case .fontFeatures:
            FontFeatureEditor()
        case .fontVariations:
            FontVariationEditor(key: key)
        case .codepointMap:
            CodepointMapEditor()
        }
    }

    private func nudge(_ sign: Double) {
        guard case let .number(min, max, step, _) = kind else { return }
        let next = (Double(value) ?? 0) + sign * step
        set(Swift.min(max ?? .greatestFiniteMagnitude, Swift.max(min ?? -.greatestFiniteMagnitude, next)).configText)
    }

    private func rangeHelp(_ min: Double?, _ max: Double?) -> String {
        switch (min, max) {
        case let (min?, max?): String(localized: "From \(min.configText) to \(max.configText)", bundle: .module)
        case let (min?, nil): String(localized: "At least \(min.configText)", bundle: .module)
        case let (nil, max?): String(localized: "At most \(max.configText)", bundle: .module)
        default: SettingsLayout.title(setting)
        }
    }

    @ViewBuilder private func choice(_ options: [Setting.Option]) -> some View {
        let other = value.isEmpty ? String(localized: "Default", bundle: .module) : value
        let picker = Picker(SettingsLayout.title(setting), selection: Binding(get: { value }, set: { set($0) })) {
            ForEach(options) { option in
                Text(option.name).tag(option.value)
            }
            if !options.contains(where: { $0.value == value }) {
                Text(other).tag(value)
            }
        }
        .labelsHidden()
        if options.count <= 3, options.allSatisfy({ $0.name.columns <= 10 }), options.contains(where: { $0.value == value }) {
            picker.rxSegmentedPicker().fixedSize()
        } else {
            ViewThatFits(in: .horizontal) {
                picker.pickerStyle(.menu).fixedSize()
                // A long name is shortened where the row has no room for it.
                // On iOS it wraps, and the system's menu counts one line only.
                #if os(iOS)
                    Menu {
                        picker.pickerStyle(.inline)
                    } label: {
                        HStack {
                            Text(options.first { $0.value == value }?.name ?? other)
                                .multilineTextAlignment(.leading)
                            Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                        }
                    }
                    .accessibilityLabel(SettingsLayout.title(setting))
                    .accessibilityValue(options.first { $0.value == value }?.name ?? other)
                #else
                    picker.pickerStyle(.menu)
                #endif
            }
        }
    }
}

private extension String {
    /// A Chinese or Japanese character is as wide as two letters.
    var columns: Int { unicodeScalars.reduce(0) { $0 + ($1.value >= 0x2E80 ? 2 : 1) } }
}

// MARK: - Compound values

/// A repeatable setting: one field per value, in order.
private struct ListEditor: View {
    let key: String
    let placeholder: String
    private var settings: TerminalSettings { .shared }

    var body: some View {
        let values = settings.values(key)
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                HStack {
                    CommitField(placeholder, text: value, monospaced: true) { text in
                        var next = values
                        next[index] = text
                        settings.set(key, next.filter { !$0.isEmpty })
                    }
                    Button { var next = values; next.swapAt(index, index - 1); settings.set(key, next) } label: {
                        Label(.init("Move Up", bundle: .module), systemImage: "arrow.up")
                    }
                    .disabled(index == 0)
                    Button(role: .destructive) { var next = values; next.remove(at: index); settings.set(key, next) } label: {
                        Label(.init("Remove", bundle: .module), systemImage: "minus.circle")
                    }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
            }
            AddValueField(placeholder: placeholder) { settings.set(key, values + [$0]) }
        }
    }
}

/// A field that adds what is typed into it.
struct AddValueField: View {
    let placeholder: String
    let add: (String) -> Void
    @State private var text = ""

    var body: some View {
        HStack {
            // Inside a Form the title would be the field's label, beside
            // an empty field; it is the placeholder instead.
            TextField(placeholder, text: $text, prompt: Text(placeholder))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading)
                .font(.body.monospaced())
                .onSubmit(commit)
                #if os(iOS)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                #endif
            Button(.init("Add", bundle: .module), systemImage: "plus", action: commit)
                .rxFormButtons()
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private func commit() {
        let value = text.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return }
        add(value)
        text = ""
    }
}

/// A set of switches written as `a,no-b`: only those that differ from their default.
private struct FlagsEditor: View {
    let value: String
    let features: [Setting.Feature]
    let set: (String) -> Void

    private func isOn(_ feature: Setting.Feature) -> Bool {
        if value == "true" || value == "false" { return value == "true" }
        var result = feature.defaultValue
        for token in value.components(separatedBy: ",").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if token == feature.id { result = true }
            if token == "no-" + feature.id { result = false }
        }
        return result
    }

    var body: some View {
        RXFlowLayout(spacing: 8) {
            ForEach(features) { feature in
                Toggle(feature.label, isOn: Binding(get: { isOn(feature) }, set: { on in
                    var state = Dictionary(uniqueKeysWithValues: features.map { ($0.id, isOn($0)) })
                    state[feature.id] = on
                    set(features.filter { state[$0.id] != $0.defaultValue }
                        .map { state[$0.id] == true ? $0.id : "no-" + $0.id }.joined(separator: ","))
                }))
                .toggleStyle(.button)
                .help(feature.label)
            }
        }
    }
}

/// Two numbers that may be linked into one (paddings), or the two scroll speeds.
private struct PairEditor: View {
    let value: String
    let labels: [String]
    let scroll: Bool
    let fallback: [String]
    let set: (String) -> Void

    var body: some View {
        let parsed = PairValue.parse(value, scroll: scroll, fallback: fallback.count == 2 ? fallback : ["1", "3"])
        let parts = parsed.values
        HStack(spacing: 6) {
            // The labels come first: the fields can be narrower, words cannot.
            Text(labels[0])
                .font(.caption)
                .foregroundStyle(.secondary)
                .layoutPriority(1)
            CommitField(labels[0], text: parts[0], width: 54) {
                set(PairValue.render($0, parsed.linked ? $0 : parts[1], linked: parsed.linked, scroll: scroll))
            }
            if !scroll {
                Toggle(isOn: Binding(get: { parsed.linked }, set: { linked in
                    set(PairValue.render(parts[0], parts[1], linked: linked, scroll: false))
                })) {
                    Label(parsed.linked ? String(localized: "Linked", bundle: .module) : String(localized: "Separate", bundle: .module), systemImage: parsed.linked ? "link" : "link.badge.plus")
                }
                .toggleStyle(.button)
                .labelStyle(.iconOnly)
                .help(parsed.linked ? String(localized: "One value for both; turn off to set them separately", bundle: .module) : String(localized: "Use one value for both", bundle: .module))
            }
            Text(labels[1])
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(minWidth: 46, alignment: .trailing)
                .layoutPriority(1)
            CommitField(labels[1], text: parts[1], width: 54) {
                set(PairValue.render(parsed.linked ? $0 : parts[0], $0, linked: parsed.linked, scroll: scroll))
            }
            .disabled(parsed.linked)
        }
    }
}

private struct DurationEditor: View {
    let value: String
    let allowEmpty: Bool
    let set: (String) -> Void

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            CommitField(String(localized: "e.g. 1h30m", bundle: .module), text: value, width: 120, monospaced: true) { set($0) }
            switch Result(catching: { try DurationValue.parse(value, allowEmpty: allowEmpty) }) {
            case let .success(segments):
                if !segments.isEmpty { Text(DurationValue.describe(segments)).font(.caption).foregroundStyle(.secondary) }
            case let .failure(error):
                Text(error.localizedDescription).font(.caption).foregroundStyle(.red)
            }
        }
    }
}

/// Points, or a percentage of the font's own value.
private struct LengthEditor: View {
    let value: String
    let set: (String) -> Void

    var body: some View {
        let parsed = LengthValue.parse(value)
        HStack(spacing: 6) {
            CommitField(String(localized: "Default", bundle: .module), text: parsed.number, width: 90) { set(LengthValue.render($0, percent: parsed.percent)) }
            Picker(.init("Unit", bundle: .module), selection: Binding(get: { parsed.percent }, set: { set(LengthValue.render(parsed.number, percent: $0)) })) {
                Text("pt", bundle: .module).tag(false)
                Text(verbatim: "%").tag(true)
            }
            .labelsHidden()
            .rxSegmentedPicker()
            .fixedSize()
        }
    }
}

/// A byte count, edited in megabytes; a small one (an imported 5000
/// bytes) keeps its digits rather than rounding to 0.
private struct BytesEditor: View {
    /// The setting's, for the field and stepper to be read by.
    let title: String
    let value: String
    let set: (String) -> Void
    @ScaledMetric private var fieldWidth: CGFloat = 80
    /// Far below Int.max, so the conversion cannot trap.
    private static let maxMegabytes: Double = 1e12

    private var megabytes: Double { (Double(value) ?? 0) / 1_000_000 }

    private func set(megabytes: Double) {
        set(String(Int(min(max(0, megabytes), Self.maxMegabytes) * 1_000_000)))
    }

    var body: some View {
        HStack(spacing: 6) {
            TextField(title, value: Binding(get: { megabytes }, set: { set(megabytes: $0) }), format: .number.precision(.significantDigits(1 ... 6)))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading)
                .frame(width: fieldWidth)
            Stepper(title, onIncrement: { set(megabytes: megabytes + 1) }, onDecrement: { set(megabytes: megabytes - 1) })
                .labelsHidden()
            Text("MB", bundle: .module).foregroundStyle(.secondary)
        }
    }
}

/// Slider + numeric readout with a constant layout footprint so dragging or
/// stepping a slider never invalidates parent `Form` or `NSHostingView.minSize()`.
struct SliderControl: View {
    let title: String
    let numericValue: Double
    let displayText: String
    let range: ClosedRange<Double>
    let step: Double
    let onChange: (Double) -> Void
    @ScaledMetric private var valueWidth: CGFloat = 48

    var body: some View {
        #if os(macOS)
            HStack(spacing: 8) {
                FixedWidthSlider(
                    title: title,
                    value: numericValue,
                    range: range,
                    step: step,
                    onChange: onChange
                )
                .frame(width: 160, height: 20)
                FixedWidthValueLabel(text: displayText, width: 48)
                    .frame(width: 48, height: 18)
            }
        #else
            HStack(spacing: 8) {
                Slider(
                    value: Binding(get: { numericValue }, set: onChange),
                    in: range,
                    step: step
                )
                // One width: the form measures the row with the least and
                // draws it with the most, which cut the explanation beside it.
                .frame(width: 140)
                Text(displayText)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: valueWidth, alignment: .trailing)
            }
        #endif
    }
}

#if os(macOS)
    private struct FixedWidthSlider: NSViewRepresentable {
        let title: String
        let value: Double
        let range: ClosedRange<Double>
        let step: Double
        let onChange: (Double) -> Void
        @Environment(\.isEnabled) private var isEnabled

        final class Bar: NSSlider {
            var fixedWidth: CGFloat = 160

            override var intrinsicContentSize: NSSize {
                NSSize(width: fixedWidth, height: 20)
            }

            override func invalidateIntrinsicContentSize() {
                // Constant footprint: value changes never invalidate parent Form layout.
            }
        }

        final class Coordinator: NSObject {
            var parent: FixedWidthSlider

            init(_ parent: FixedWidthSlider) {
                self.parent = parent
            }

            @objc func valueChanged(_ sender: NSSlider) {
                let lower = parent.range.lowerBound
                let upper = parent.range.upperBound
                let raw = min(upper, max(lower, sender.doubleValue))
                let snapped = parent.step > 0
                    ? min(upper, max(lower, lower + ((raw - lower) / parent.step).rounded() * parent.step))
                    : raw
                if sender.doubleValue != snapped {
                    sender.doubleValue = snapped
                }
                if abs(snapped - parent.value) > 0.000_001 {
                    parent.onChange(snapped)
                }
            }
        }

        func makeCoordinator() -> Coordinator {
            Coordinator(self)
        }

        func makeNSView(context: Context) -> Bar {
            let slider = Bar(
                value: value,
                minValue: range.lowerBound,
                maxValue: range.upperBound,
                target: context.coordinator,
                action: #selector(Coordinator.valueChanged(_:))
            )
            slider.isContinuous = true
            apply(to: slider)
            return slider
        }

        func updateNSView(_ slider: Bar, context: Context) {
            context.coordinator.parent = self
            if slider.minValue != range.lowerBound { slider.minValue = range.lowerBound }
            if slider.maxValue != range.upperBound { slider.maxValue = range.upperBound }
            if abs(slider.doubleValue - value) > 0.000_001 {
                slider.doubleValue = value
            }
            apply(to: slider)
        }

        private func apply(to slider: Bar) {
            if slider.isEnabled != isEnabled { slider.isEnabled = isEnabled }
            slider.setAccessibilityLabel(title)
        }
    }

    private struct FixedWidthValueLabel: NSViewRepresentable {
        let text: String
        let width: CGFloat
        @Environment(\.isEnabled) private var isEnabled

        final class Readout: NSTextField {
            var fixedWidth: CGFloat = 48

            override var intrinsicContentSize: NSSize {
                NSSize(width: fixedWidth, height: 18)
            }

            override func invalidateIntrinsicContentSize() {
                // Constant footprint: digit string updates never invalidate parent Form layout.
            }
        }

        func makeNSView(context _: Context) -> Readout {
            let label = Readout(labelWithString: text)
            label.fixedWidth = width
            label.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            label.textColor = .secondaryLabelColor
            label.alignment = .right
            label.lineBreakMode = .byTruncatingTail
            label.usesSingleLineMode = true
            label.alphaValue = isEnabled ? 1 : 0.5
            return label
        }

        func updateNSView(_ label: Readout, context _: Context) {
            label.fixedWidth = width
            if label.stringValue != text {
                label.stringValue = text
            }
            let targetAlpha: CGFloat = isEnabled ? 1 : 0.5
            if label.alphaValue != targetAlpha {
                label.alphaValue = targetAlpha
            }
        }
    }
#endif
