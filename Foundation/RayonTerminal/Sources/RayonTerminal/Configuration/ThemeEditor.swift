import GhosttyTheme
import RayonDesign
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
            // Ghostty's own, which its list of settings only describes.
            case "search-background": return "#ffe082"
            case "search-selected-background": return "#f2a57e"
            case "search-foreground", "search-selected-foreground": return "#000000"
            case "cursor-color", "selection-background", "bold-color":
                return effectiveColor("foreground", dark: dark)
            default:
                return effectiveColor("background", dark: dark)
            }
        default: return value
        }
    }

    /// What is behind the terminal's text, for the app to draw around it.
    public func backgroundColor(dark: Bool) -> Color {
        Color(configHex: effectiveColor("background", dark: dark))
    }

    /// The color of the terminal's plain text.
    public func foregroundColor(dark: Bool) -> Color {
        Color(configHex: effectiveColor("foreground", dark: dark))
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

    /// Whether Ghostty makes the colors 16 to 255 that nothing sets. It does
    /// so in the terminal only, and leaves its own default palette as it is.
    func generatesPalette(dark: Bool) -> Bool {
        guard value("palette-generate") == "true" else { return false }
        let theme = TerminalThemes.theme(for: value("theme"), dark: dark)
        return !paletteOverrides.isEmpty || (0 ... 255).contains { theme?.paletteColor($0) != nil }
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
/// downward below `TerminalPreview` while staying inside the `720 pt` minimum
/// Settings window bounds.
private struct ThemeChoiceButton: View {
    let name: String
    let select: (String) -> Void
    @State private var showsGallery = false

    #if os(macOS)
        private static let galleryAnchor: PopoverAttachmentAnchor = .point(.bottomLeading)
    #else
        private static let galleryAnchor: PopoverAttachmentAnchor = .rect(.bounds)
    #endif

    private static let defaultPaletteHexes: [String] = {
        let defaults = SettingCatalog.shared.setting("palette")?.defaultValue.values ?? []
        return (0 ..< 8).map { defaults.indices.contains($0) ? defaults[$0] : "#000000" }
    }()

    var body: some View {
        Button { showsGallery = true } label: {
            HStack(spacing: 8) {
                if let theme = TerminalThemes.theme(named: name) {
                    ThemeStrip(theme: theme)
                        .frame(width: 64, height: 10)
                } else {
                    PaletteColorsStrip(hexes: Self.defaultPaletteHexes)
                        .frame(width: 64, height: 10)
                }
                Text(name.isEmpty ? String(localized: "No Theme", bundle: .module) : name)
            }
        }
        .popover(isPresented: $showsGallery, attachmentAnchor: Self.galleryAnchor, arrowEdge: .bottom) {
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
        search.isEmpty ? TerminalThemes.all : TerminalThemes.all.filter { $0.name.localizedStandardContains(search) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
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
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
                    ForEach(themes) { theme in
                        ThemeSwatch(theme: theme, selected: theme.name == selected) { select(theme.name) }
                    }
                }
                .padding(2)
            }
            // Always shown, as some Macs have it, it has a black track here.
            .scrollIndicators(.never)
            if themes.isEmpty {
                Text("No theme matches.", bundle: .module).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .multilineTextAlignment(.leading)
        .settingChooser(String(localized: "Theme", bundle: .module)) {
            $0.frame(minWidth: 280, idealWidth: 300, maxWidth: 320, minHeight: 185, idealHeight: 205)
                .background(.regularMaterial)
        }
    }
}

/// A theme's first eight palette colors in a row.
private struct ThemeStrip: View {
    let theme: GhosttyThemeDefinition

    var body: some View {
        PaletteColorsStrip(hexes: (0 ..< 8).map { theme.paletteColor($0) ?? "#000000" })
    }
}

private struct PaletteColorsStrip: View {
    let hexes: [String]

    var body: some View {
        HStack(spacing: 1) {
            ForEach(hexes.indices, id: \.self) { index in
                Rectangle().fill(Color(configHex: hexes[index]))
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

/// All 256 palette colors (`0...255`) organized into five compact ranges so
/// switching any range displays its swatches immediately in view without a
/// nested scroll view or mounting all 256 cells at once.
struct PaletteEditor: View {
    enum PaletteRange: Int, CaseIterable, Identifiable {
        case basic
        case cube1
        case cube2
        case cube3
        case grayscale

        var id: Int { rawValue }

        var indices: Range<Int> {
            switch self {
            case .basic: 0 ..< 16
            case .cube1: 16 ..< 88
            case .cube2: 88 ..< 160
            case .cube3: 160 ..< 232
            case .grayscale: 232 ..< 256
            }
        }

        var label: String {
            switch self {
            case .basic: "0–15"
            case .cube1: "16–87"
            case .cube2: "88–159"
            case .cube3: "160–231"
            case .grayscale: "232–255"
            }
        }
    }

    private var settings: TerminalSettings { .shared }
    @Environment(\.colorScheme) private var scheme
    @State private var paletteGroup: PaletteRange = .basic
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric private var indexWidth: CGFloat = 28
    @ScaledMetric private var baseWidth: CGFloat = 190
    @ScaledMetric private var extendedWidth: CGFloat = 165

    /// In the largest text sizes one color may be wider than the row.
    private func columns(minimum: CGFloat) -> [GridItem] {
        [GridItem(dynamicTypeSize.isAccessibilitySize ? .flexible() : .adaptive(minimum: minimum), spacing: 8)]
    }

    var body: some View {
        let overrides = settings.paletteOverrides
        let isDark = scheme == .dark
        VStack(alignment: .leading, spacing: 10) {
            Picker(selection: $paletteGroup) {
                ForEach(PaletteRange.allCases) { group in
                    Text(group.label).tag(group)
                }
            } label: {
                Text("Palette range", bundle: .module)
            }
            .labelsHidden()
            .rxSegmentedPicker()

            if paletteGroup == .basic {
                LazyVGrid(columns: columns(minimum: baseWidth), alignment: .leading, spacing: 6) {
                    ForEach(paletteGroup.indices, id: \.self) { index in
                        paletteCell(index: index, override: overrides[index], isDark: isDark)
                    }
                }
            } else {
                if settings.generatesPalette(dark: isDark) {
                    Text("Colors you did not set are generated in the terminal and look different from those shown here.", bundle: .module)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                LazyVGrid(columns: columns(minimum: extendedWidth), alignment: .leading, spacing: 6) {
                    ForEach(paletteGroup.indices, id: \.self) { index in
                        extendedPaletteCell(index: index, override: overrides[index], isDark: isDark)
                    }
                }
            }
        }
    }

    private func paletteCell(index: Int, override: String?, isDark: Bool) -> some View {
        HStack(spacing: 6) {
            Text("\(index)").monospacedDigit().foregroundStyle(.secondary).frame(width: indexWidth, alignment: .trailing)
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
            Text("\(index)").monospacedDigit().foregroundStyle(.secondary).frame(width: indexWidth, alignment: .trailing)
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
