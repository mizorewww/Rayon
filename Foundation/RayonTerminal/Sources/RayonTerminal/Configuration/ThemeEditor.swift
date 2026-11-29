import GhosttyTheme
import SwiftUI

extension TerminalSettings {
    /// The color a color setting gives: its own value, else the theme's,
    /// else Ghostty's default. Values that name another color follow it.
    func effectiveColor(_ key: String, dark: Bool) -> String {
        var value = rawValues(key).last ?? ""
        if value.isEmpty, let theme = TerminalThemes.theme(for: self.value("theme"), dark: dark) {
            value = theme.color(key) ?? ""
        }
        if value.isEmpty { value = Self.defaultValues(key).last ?? "" }
        switch value {
        case "cell-foreground": return key == "foreground" ? "#ffffff" : effectiveColor("foreground", dark: dark)
        case "cell-background": return key == "background" ? "#000000" : effectiveColor("background", dark: dark)
        case "":
            switch key {
            case "cursor-color", "selection-background", "bold-color", "search-background", "search-selected-background":
                return effectiveColor("foreground", dark: dark)
            default:
                return effectiveColor("background", dark: dark)
            }
        default: return value
        }
    }

    /// Palette entries set here, by index.
    var paletteOverrides: [Int: String] {
        var result: [Int: String] = [:]
        for item in rawValues("palette") {
            let parts = item.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, let index = Int(parts[0]), (0 ... 255).contains(index) { result[index] = parts[1] }
        }
        return result
    }

    func effectivePalette(_ index: Int, dark: Bool) -> String {
        if let color = paletteOverrides[index] { return color }
        if let color = TerminalThemes.theme(for: value("theme"), dark: dark)?.paletteColor(index) { return color }
        let defaults = SettingCatalog.shared.setting("palette")?.defaultValue.values ?? []
        return defaults.indices.contains(index) ? defaults[index] : "#000000"
    }

    /// Sets (or, nil, resets) one palette entry.
    func setPalette(_ index: Int, _ color: String?) {
        var slots = paletteOverrides
        slots[index] = color
        set("palette", slots.keys.sorted().map { "\($0)=\(slots[$0]!)" })
    }
}

/// `theme`: places the single-theme button directly on the `Color theme` row
/// when unified, or splits into Light and Dark rows when separate themes are enabled.
struct ThemeSettingRows<LabelView: View>: View {
    let label: LabelView
    private var settings: TerminalSettings { .shared }

    private var value: String { settings.value("theme") }
    private var sides: (light: String, dark: String)? { TerminalThemes.names(value) }

    var body: some View {
        if let sides {
            LabeledContent {
                EmptyView()
            } label: {
                label
            }
            separateToggle
            ThemeChoice(title: String(localized: "Light", bundle: .module), name: sides.light) {
                settings.set("theme", "light:\($0),dark:\(sides.dark)")
            }
            ThemeChoice(title: String(localized: "Dark", bundle: .module), name: sides.dark) {
                settings.set("theme", "light:\(sides.light),dark:\($0)")
            }
        } else {
            LabeledContent {
                ThemeChoiceButton(name: value) { settings.set("theme", $0) }
            } label: {
                label
                if !value.isEmpty, TerminalThemes.theme(named: value) == nil {
                    Text("“\(value)” is not a theme Rayon has, so it is not applied.", bundle: .module)
                        .foregroundStyle(.red)
                        .font(.caption)
                }
            }
            separateToggle
        }
    }

    private var separateToggle: some View {
        Toggle(.init("Separate themes for light and dark appearance", bundle: .module), isOn: Binding(
            get: { sides != nil },
            set: { separate in
                if separate {
                    settings.set("theme", "light:\(value),dark:\(value)")
                } else {
                    settings.set("theme", sides?.light ?? value)
                }
            }
        ))
    }
}

/// Labeled Light / Dark theme row when separate appearances are active.
private struct ThemeChoice: View {
    let title: String
    let name: String
    let select: (String) -> Void

    var body: some View {
        LabeledContent {
            ThemeChoiceButton(name: name, select: select)
        } label: {
            Text(title)
            if !name.isEmpty, TerminalThemes.theme(named: name) == nil {
                Text("“\(name)” is not a theme Rayon has, so it is not applied.", bundle: .module)
                    .foregroundStyle(.red)
                    .font(.caption)
            }
        }
    }
}

/// Button showing the active theme strip + name and opening `ThemeGallery`
/// downward below the control so `TerminalPreview` above remains unobstructed.
private struct ThemeChoiceButton: View {
    let name: String
    let select: (String) -> Void
    @State private var showsGallery = false

    var body: some View {
        Button { showsGallery = true } label: {
            HStack(spacing: 8) {
                if let theme = TerminalThemes.theme(named: name) {
                    ThemeStrip(theme: theme)
                        .frame(width: 64, height: 10)
                }
                Text(name.isEmpty ? String(localized: "No Theme", bundle: .module) : name)
            }
        }
        .popover(isPresented: $showsGallery, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
            ThemeGallery(selected: name, select: select)
        }
    }
}

/// Every theme, searchable; picking one applies it at once, so the preview
/// behind shows it while the gallery stays open.
private struct ThemeGallery: View {
    let selected: String
    let select: (String) -> Void
    @State private var search = ""

    private var themes: [GhosttyThemeDefinition] {
        search.isEmpty ? TerminalThemes.all : TerminalThemes.all.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField(String(localized: "Search themes", bundle: .module), text: $search,
                          prompt: Text("Search \(TerminalThemes.all.count) themes", bundle: .module))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.leading)
                Button(.init("No Theme", bundle: .module)) { select("") }
                    .disabled(selected.isEmpty)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 8) {
                    ForEach(themes) { theme in
                        ThemeSwatch(theme: theme, selected: theme.name == selected) { select(theme.name) }
                    }
                }
                .padding(2)
            }
            if themes.isEmpty {
                Text("No theme matches.", bundle: .module).foregroundStyle(.secondary)
            }
        }
        .padding()
        .multilineTextAlignment(.leading)
        .frame(minWidth: 340, idealWidth: 380, maxWidth: 420, minHeight: 260, idealHeight: 330)
        .background(.regularMaterial)
    }
}

/// A theme's first eight palette colors in a row.
private struct ThemeStrip: View {
    let theme: GhosttyThemeDefinition

    var body: some View {
        HStack(spacing: 1) {
            ForEach(0 ..< 8, id: \.self) { index in
                Rectangle().fill(Color(configHex: theme.paletteColor(index) ?? "#000000"))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 2))
    }
}

private struct ThemeSwatch: View {
    let theme: GhosttyThemeDefinition
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 6) {
                Text(theme.name).font(.caption.weight(.medium)).lineLimit(1)
                ThemeStrip(theme: theme)
                    .frame(height: 8)
            }
            .foregroundStyle(Color(configHex: theme.color("foreground") ?? "#ffffff"))
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(configHex: theme.color("background") ?? "#000000"), in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(selected ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: selected ? 2 : 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The 16 palette colors, or all 256: each with a lightweight swatch button,
/// hex field, and reset. Extended colors 16–255 render inside a bounded
/// scroll container so `LazyVGrid` stays genuinely lazy inside `Form(.grouped)`.
struct PaletteEditor: View {
    private var settings: TerminalSettings { .shared }
    @Environment(\.colorScheme) private var scheme
    @State private var showsAll = false

    private static let baseColumns = [GridItem(.adaptive(minimum: 190), spacing: 8)]
    private static let extendedColumns = [GridItem(.adaptive(minimum: 165), spacing: 8)]

    var body: some View {
        let overrides = settings.paletteOverrides
        let isDark = scheme == .dark
        VStack(alignment: .leading, spacing: 8) {
            Toggle(.init("Show all 256 colors", bundle: .module), isOn: $showsAll)
            LazyVGrid(columns: Self.baseColumns, alignment: .leading, spacing: 6) {
                ForEach(0 ..< 16, id: \.self) { index in
                    paletteCell(index: index, override: overrides[index], isDark: isDark)
                }
            }
            if showsAll {
                Divider()
                ScrollView {
                    LazyVGrid(columns: Self.extendedColumns, alignment: .leading, spacing: 6) {
                        ForEach(16 ..< 256, id: \.self) { index in
                            extendedPaletteCell(index: index, override: overrides[index], isDark: isDark)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(height: 320)
            }
        }
    }

    private func paletteCell(index: Int, override: String?, isDark: Bool) -> some View {
        HStack(spacing: 6) {
            Text("\(index)").monospacedDigit().foregroundStyle(.secondary).frame(width: 28, alignment: .trailing)
            ColorControl(
                effective: settings.effectivePalette(index, dark: isDark),
                value: override,
                title: String(localized: "Color \(index)", bundle: .module)
            ) { settings.setPalette(index, $0) }
            Button { settings.setPalette(index, nil) } label: {
                Label(.init("Reset Color \(index)", bundle: .module), systemImage: "arrow.counterclockwise")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .disabled(override == nil)
        }
    }

    /// Extended 16–255 cells display a lightweight swatch + hex readout without
    /// instantiating 240 AppKit `NSTextField`s; clicking opens the picker + hex field popover.
    private func extendedPaletteCell(index: Int, override: String?, isDark: Bool) -> some View {
        let effective = settings.effectivePalette(index, dark: isDark)
        return HStack(spacing: 6) {
            Text("\(index)").monospacedDigit().foregroundStyle(.secondary).frame(width: 28, alignment: .trailing)
            ColorSwatchButton(
                effective: effective,
                title: String(localized: "Color \(index)", bundle: .module),
                showHexLabel: true,
                displayText: override ?? effective,
                onReset: override == nil ? nil : { settings.setPalette(index, nil) }
            ) { settings.setPalette(index, $0) }
            Button { settings.setPalette(index, nil) } label: {
                Label(.init("Reset Color \(index)", bundle: .module), systemImage: "arrow.counterclockwise")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .disabled(override == nil)
        }
    }
}
