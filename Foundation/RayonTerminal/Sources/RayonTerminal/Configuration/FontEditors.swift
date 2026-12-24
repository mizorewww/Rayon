import RayonDesign
import SwiftUI

/// The family a per-style setting applies to: its own family, else the main font.
@MainActor
private func family(for key: String, prefix: String) -> String {
    let settings = TerminalSettings.shared
    let own = key.replacingOccurrences(of: prefix, with: "font-family")
    return settings.rawValues(own).first ?? settings.rawValues("font-family").first ?? ""
}

/// A button showing the chosen family; it opens the searchable list of
/// installed fonts without instantiating hundreds of CoreText faces up front.
struct FontPicker: View {
    @Binding var family: String
    let placeholder: String
    /// Whether the list has the placeholder too, for no family.
    var offersNone = true
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            HStack {
                Text(family.isEmpty ? placeholder : family)
                    .font(.body)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.caption2).foregroundStyle(.secondary)
            }
        }
        #if os(iOS)
            // A plain button takes the taps of its whole row, with every
            // other one there.
            .buttonStyle(.borderless)
        #endif
        .help(.init("Choose an installed font", bundle: .module))
        .popover(isPresented: $open, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
            FontFamilyList(selection: $family, placeholder: offersNone ? placeholder : nil) { open = false }
        }
    }
}

/// Installed families rendered in fast system font (previewing only the active
/// selection) so opening and scrolling the font picker never stalls CoreText.
private struct FontFamilyList: View {
    @Binding var selection: String
    let placeholder: String?
    let done: () -> Void
    @State private var search = ""
    @State private var monospacedOnly: Bool

    init(selection: Binding<String>, placeholder: String?, done: @escaping () -> Void) {
        _selection = selection
        self.placeholder = placeholder
        self.done = done
        let current = selection.wrappedValue
        _monospacedOnly = State(initialValue: current.isEmpty || FontLibrary.isMonospaced(current))
    }

    private var families: [FontLibrary.Family] {
        FontLibrary.families.filter { family in
            (!monospacedOnly || family.monospaced) && (search.isEmpty || family.name.localizedStandardContains(search))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(String(localized: "Search fonts", bundle: .module), text: $search)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading)
            Toggle(.init("Monospaced fonts only", bundle: .module), isOn: $monospacedOnly)
            if !selection.isEmpty {
                Text(verbatim: "AaBbCc 0123 -> != \(selection)")
                    .font(.custom(selection, size: 13))
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 6))
            }
            ScrollViewReader { proxy in
                List {
                    if let placeholder { row(name: "", title: placeholder) }
                    ForEach(families) { family in
                        row(name: family.name, title: family.name).id(family.name)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .onAppear { if !selection.isEmpty { proxy.scrollTo(selection, anchor: .center) } }
            }
            if families.isEmpty { Text("No installed font matches.", bundle: .module).foregroundStyle(.secondary) }
        }
        .padding()
        .multilineTextAlignment(.leading)
        .settingChooser(String(localized: "Font", bundle: .module)) {
            $0.frame(minWidth: 300, idealWidth: 330, minHeight: 260, idealHeight: 330)
                .background(.regularMaterial)
        }
    }

    private func row(name: String, title: String) -> some View {
        Button {
            selection = name
            done()
        } label: {
            HStack {
                Text(title).font(.body).lineLimit(1)
                Spacer()
                if selection == name { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// `font-family…`: the font, then fallbacks tried in order for characters it lacks.
struct FontFamilyEditor: View {
    let key: String
    let placeholder: String
    private var settings: TerminalSettings { .shared }
    @State private var addingFallback = false

    var body: some View {
        let families = settings.rawValues(key)
        // On iOS the row has its control below its title.
        #if os(iOS)
            let alignment = HorizontalAlignment.leading
        #else
            let alignment = HorizontalAlignment.trailing
        #endif
        VStack(alignment: alignment, spacing: 6) {
            FontPicker(family: Binding(get: { families.first ?? "" }, set: { name in
                // The built-in font has no name to put before the fallbacks,
                // and the first of them would take its place.
                settings.set(key, name.isEmpty ? [] : [name] + families.dropFirst())
            }), placeholder: placeholder)
            ForEach(Array(families.enumerated().dropFirst()), id: \.offset) { index, family in
                HStack {
                    Text("Fallback", bundle: .module).font(.caption).foregroundStyle(.secondary)
                    FontPicker(family: Binding(get: { family }, set: { name in
                        var next = families
                        next[index] = name
                        settings.set(key, next.filter { !$0.isEmpty })
                    }), placeholder: String(localized: "Choose…", bundle: .module), offersNone: false)
                    Button(role: .destructive) {
                        var next = families
                        next.remove(at: index)
                        settings.set(key, next)
                    } label: { Label(.init("Remove Fallback", bundle: .module), systemImage: "minus.circle") }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                }
            }
            if !families.isEmpty {
                if addingFallback {
                    HStack {
                        Text("Fallback", bundle: .module).font(.caption).foregroundStyle(.secondary)
                        FontPicker(family: Binding(get: { "" }, set: { name in
                            addingFallback = false
                            if !name.isEmpty { settings.set(key, families + [name]) }
                        }), placeholder: String(localized: "Choose…", bundle: .module), offersNone: false)
                        Button(.init("Cancel", bundle: .module)) { addingFallback = false }.buttonStyle(.borderless)
                    }
                } else {
                    Button(.init("Add Fallback", bundle: .module), systemImage: "plus") { addingFallback = true }
                        .buttonStyle(.borderless)
                        .rxFormButtons()
                        .help(.init("Used for characters the font does not have", bundle: .module))
                }
            }
        }
    }
}

/// `font-style…`: the styles the family actually has.
struct FontStylePicker: View {
    let key: String
    private var settings: TerminalSettings { .shared }

    var body: some View {
        let family = family(for: key, prefix: "font-style")
        let styles = FontLibrary.styles(of: family)
        let value = settings.value(key)
        Picker(.init("Style", bundle: .module), selection: Binding(get: { value }, set: { settings.set(key, $0) })) {
            Text("Default", bundle: .module).tag("default")
            if key != "font-style" { Text("Disabled (use regular)", bundle: .module).tag("false") }
            Divider()
            ForEach(styles, id: \.self) { Text($0).tag($0) }
            if !["default", "false"].contains(value), !styles.contains(value) {
                Text(value).tag(value)
            }
        }
        .labelsHidden()
        .fixedSize()
        .help(family.isEmpty ? String(localized: "Styles of the built-in font", bundle: .module) : String(localized: "Styles installed for \(family)", bundle: .module))
    }
}

/// `font-feature`: the font's OpenType features as switches, grouped as the
/// font groups them. A switch left at the font's default writes nothing.
struct FontFeatureEditor: View {
    private var settings: TerminalSettings { .shared }

    /// `tag`, `+tag`, `tag=1` turn a feature on; `-tag`, `tag=0` turn it off.
    static func parse(_ entry: String) -> (tag: String, on: Bool) {
        let trimmed = entry.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("-") { return (String(trimmed.dropFirst()), false) }
        if trimmed.hasPrefix("+") { return (String(trimmed.dropFirst()), true) }
        if let eq = trimmed.firstIndex(of: "=") {
            let value = trimmed[trimmed.index(after: eq)...].lowercased()
            return (String(trimmed[..<eq]), !["0", "off", "false"].contains(value))
        }
        return (trimmed, true)
    }

    var body: some View {
        let family = settings.rawValues("font-family").first ?? ""
        let entries = settings.rawValues("font-feature")
        let parsedEntries = entries.map { (raw: $0, parsed: Self.parse($0)) }
        let stateByTag = Dictionary(parsedEntries.map { ($0.parsed.tag, $0.parsed.on) }, uniquingKeysWith: { _, latest in latest })
        let features = FontLibrary.features(of: family)
        let known = Set(features.map(\.tag))
        let groups = features.map(\.group).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        VStack(alignment: .leading, spacing: 10) {
            if features.isEmpty { Text("\(family) has no OpenType features to switch.", bundle: .module).foregroundStyle(.secondary) }
            ForEach(groups, id: \.self) { group in
                VStack(alignment: .leading, spacing: 4) {
                    Text(group).font(.caption).foregroundStyle(.secondary)
                    RXFlowLayout {
                        ForEach(features.filter { $0.group == group }) { feature in
                            let on = stateByTag[feature.tag] ?? feature.defaultOn
                            Toggle(feature.name, isOn: Binding(get: { on }, set: { now in
                                var next = parsedEntries.filter { $0.parsed.tag != feature.tag }.map(\.raw)
                                if now != feature.defaultOn { next.append(now ? feature.tag : "-" + feature.tag) }
                                settings.set("font-feature", next)
                            }))
                            .toggleStyle(.button)
                            .help(feature.defaultOn ? String(localized: "\(feature.tag) · on by default", bundle: .module) : feature.tag)
                        }
                    }
                }
            }
            let others = parsedEntries.filter { !known.contains($0.parsed.tag) }.map(\.raw)
            if !others.isEmpty {
                Text("Other", bundle: .module).font(.caption).foregroundStyle(.secondary)
                RXFlowLayout {
                    ForEach(others, id: \.self) { entry in
                        Button(entry, systemImage: "xmark.circle") { settings.set("font-feature", entries.filter { $0 != entry }) }
                            .help(.init("Remove \(entry)", bundle: .module))
                    }
                }
                .rxFormButtons()
            }
            AddValueField(placeholder: String(localized: "Other feature, e.g. ss07 or -liga", bundle: .module)) { value in
                settings.set("font-feature", entries.filter { Self.parse($0).tag != Self.parse(value).tag } + [value])
            }
            if family.isEmpty {
                Text("These are the built-in font's features; choose a font under Font to see its own.", bundle: .module)
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// `font-variation…`: a slider per axis of the chosen variable font. An axis
/// left at its default writes nothing.
struct FontVariationEditor: View {
    let key: String
    private var settings: TerminalSettings { .shared }

    var body: some View {
        let family = family(for: key, prefix: "font-variation")
        let axes = FontLibrary.axes(of: family)
        let entries = settings.rawValues(key)
        VStack(alignment: .leading, spacing: 6) {
            if family.isEmpty {
                Text("Choose a variable font under Font to adjust its axes.", bundle: .module).foregroundStyle(.secondary)
            } else if axes.isEmpty {
                Text("\(family) is not a variable font.", bundle: .module).foregroundStyle(.secondary)
            }
            ForEach(axes) { axis in
                let value = entries.reversed().lazy.compactMap { entry -> Double? in
                    let parts = entry.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                    return parts.count == 2 && parts[0] == axis.tag ? Double(parts[1]) : nil
                }.first ?? axis.defaultValue
                LabeledContent {
                    SliderControl(
                        title: axis.name,
                        numericValue: value,
                        displayText: value.configText,
                        range: axis.minimum ... max(axis.maximum, axis.minimum + 0.01),
                        step: axis.maximum - axis.minimum > 10 ? 1 : 0.01
                    ) { number in
                        var next = entries.filter { !$0.hasPrefix(axis.tag + "=") }
                        if abs(number - axis.defaultValue) > 0.0001 { next.append("\(axis.tag)=\(number.configText)") }
                        settings.set(key, next)
                    }
                } label: {
                    Text(axis.name).help(axis.tag)
                }
            }
        }
    }
}

/// `font-codepoint-map`: "these characters use this font", one rule per row.
struct CodepointMapEditor: View {
    private var settings: TerminalSettings { .shared }
    @State private var pending: CodepointMapping?

    var body: some View {
        let entries = settings.rawValues("font-codepoint-map")
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                let remove = { settings.set("font-codepoint-map", entries.enumerated().filter { $0.offset != index }.map(\.element)) }
                if let mapping = CodepointMapping(entry) {
                    row(
                        ranges: Binding(get: { mapping.ranges }, set: { ranges in
                            var next = entries
                            next[index] = CodepointMapping(ranges: ranges, family: mapping.family).rendered
                            settings.set("font-codepoint-map", next)
                        }),
                        family: Binding(get: { mapping.family }, set: { family in
                            var next = entries
                            next[index] = CodepointMapping(ranges: mapping.ranges, family: family).rendered
                            settings.set("font-codepoint-map", next)
                        }),
                        remove: remove
                    )
                } else {
                    HStack {
                        Text(entry).font(.body.monospaced()).foregroundStyle(.secondary)
                        Spacer()
                        removeButton(remove)
                    }
                }
            }
            if let pending {
                row(
                    ranges: Binding(get: { pending.ranges }, set: { self.pending?.ranges = $0 }),
                    family: Binding(get: { "" }, set: { family in
                        guard !family.isEmpty else { return }
                        settings.set("font-codepoint-map", entries + [CodepointMapping(ranges: pending.ranges, family: family).rendered])
                        self.pending = nil
                    }),
                    remove: { self.pending = nil }
                )
            } else {
                Button(.init("Add Rule", bundle: .module), systemImage: "plus") {
                    pending = CodepointMapping(ranges: CodepointRangeSet.presets[0].ranges, family: "")
                }
                .rxFormButtons()
            }
        }
    }

    private func row(ranges: Binding<String>, family: Binding<String>, remove: @escaping () -> Void) -> some View {
        let use = Text("use", bundle: .module).foregroundStyle(.secondary)
        let font = FontPicker(family: family, placeholder: String(localized: "Choose a font…", bundle: .module), offersNone: false)
        return ViewThatFits(in: .horizontal) {
            HStack {
                CodepointRangePicker(ranges: ranges).fixedSize()
                use.fixedSize()
                font
                Spacer()
                removeButton(remove)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    CodepointRangePicker(ranges: ranges)
                    Spacer()
                    removeButton(remove)
                }
                HStack {
                    use
                    font
                }
            }
        }
    }

    private func removeButton(_ remove: @escaping () -> Void) -> some View {
        Button(role: .destructive, action: remove) { Label(.init("Remove Rule", bundle: .module), systemImage: "minus.circle") }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
    }
}

/// A named character set, or ranges typed as Ghostty writes them.
private struct CodepointRangePicker: View {
    @Binding var ranges: String
    @State private var editing = false

    var body: some View {
        Menu {
            Picker(.init("Characters", bundle: .module), selection: $ranges) {
                ForEach(CodepointRangeSet.presets) { Text($0.name).tag($0.ranges) }
                if !CodepointRangeSet.presets.contains(where: { $0.ranges == ranges }) {
                    Text(ranges).tag(ranges)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Button(.init("Custom Ranges…", bundle: .module)) { editing = true }
        } label: {
            Text(CodepointRangeSet.describe(ranges)).lineLimit(2).multilineTextAlignment(.leading)
        }
        .help(ranges)
        .popover(isPresented: $editing) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Character Ranges", bundle: .module).font(.headline)
                Text("Hexadecimal code points or ranges, separated by commas: U+E000-U+F8FF,U+1F600", bundle: .module)
                    .font(.caption).foregroundStyle(.secondary)
                    // Not a largest width: the popover is as high as its text
                    // in the width it would like to have.
                    .frame(width: 300, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                CommitField("U+E000-U+F8FF", text: ranges, width: 300, monospaced: true) { text in
                    let cleaned = text.replacingOccurrences(of: " ", with: "")
                    if !cleaned.isEmpty { ranges = cleaned }
                }
            }
            .multilineTextAlignment(.leading)
            .padding()
            .background(.regularMaterial)
            .presentationCompactAdaptation(.popover)
        }
    }
}
