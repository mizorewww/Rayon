import BlossomColorPicker
import GhosttyTerminal
import SwiftUI
#if os(macOS)
    import AppKit
#endif

/// A color setting: a lightweight color swatch button that mounts
/// `BlossomColorPicker` lazily inside a popover only when clicked, paired with
/// its hex field and optional named presets (such as `"cell-foreground"`).
struct ColorControl: View {
    /// The color shown: the setting's own, else what applies (theme, default).
    let effective: String
    /// The setting's own value, nil when it is not set.
    let value: String?
    var presets: [Setting.Option] = []
    let title: String
    let set: (String) -> Void

    // Seven monospaced characters and the border, in the platform's text size.
    #if os(macOS)
        private static let hexWidth: CGFloat = 84
    #else
        private static let hexWidth: CGFloat = 92
    #endif

    var body: some View {
        HStack(spacing: 8) {
            if !presets.isEmpty {
                Menu {
                    ForEach(presets) { preset in
                        Button(preset.name) { set(preset.value) }
                    }
                } label: {
                    Text(presets.first { $0.value == value }?.name ?? String(localized: "Presets", bundle: .module))
                }
                .fixedSize()
                .help(.init("A value that follows the cell under it", bundle: .module))
            }
            CommitField("#RRGGBB", text: value ?? effective, width: Self.hexWidth, monospaced: true) { set($0) }
            ColorSwatchButton(effective: effective, title: title, set: set)
        }
    }
}

/// Lightweight native swatch button that avoids instantiating `BlossomColorPicker`
/// (and its JSON petal layout + `GeometryReader`) until clicked.
struct ColorSwatchButton: View {
    let effective: String
    let title: String
    var showHexLabel = false
    var displayText: String? = nil
    var onReset: (() -> Void)? = nil
    let set: (String) -> Void
    @State private var showingPopover = false
    @ScaledMetric(relativeTo: .callout) private var hexLabelWidth: CGFloat = 74

    var body: some View {
        Button {
            showingPopover = true
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(Color(configHex: effective))
                    .frame(width: 22, height: 22)
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.22), lineWidth: 0.75))
                if showHexLabel {
                    Text(displayText ?? effective)
                        .font(.callout.monospaced())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .frame(width: hexLabelWidth, alignment: .leading)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(displayText ?? effective)
        .popover(isPresented: $showingPopover) {
            LazyColorPickerPopover(effective: effective, title: title, onReset: onReset, set: set)
        }
    }
}

private struct LazyColorPickerPopover: View {
    let effective: String
    let title: String
    let onReset: (() -> Void)?
    let set: (String) -> Void
    @Environment(\.self) private var environment
    @State private var draftColor: Color

    init(effective: String, title: String, onReset: (() -> Void)? = nil, set: @escaping (String) -> Void) {
        self.effective = effective
        self.title = title
        self.onReset = onReset
        self.set = set
        _draftColor = State(initialValue: Color(configHex: effective))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(.headline)
                Spacer(minLength: 8)
                if let onReset {
                    Button(.init("Reset", bundle: .module), action: onReset)
                        .controlSize(.small)
                }
            }
            HStack(spacing: 10) {
                BlossomColorPicker(initialColor: draftColor, onDismiss: { color in
                    draftColor = color
                    commitColor(color)
                })
                .frame(width: 28, height: 28)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.2), lineWidth: 0.5).allowsHitTesting(false))

                ColorPicker(title, selection: Binding(
                    get: { draftColor },
                    set: { color in
                        draftColor = color
                        commitColor(color)
                    }
                ), supportsOpacity: false)
                .labelsHidden()

                CommitField("#RRGGBB", text: draftColor.configHex(in: environment), width: 92, monospaced: true) { typed in
                    set(typed)
                    draftColor = Color(configHex: typed)
                }
            }
        }
        .padding(12)
        .multilineTextAlignment(.leading)
        .background(.regularMaterial)
        .presentationCompactAdaptation(.popover)
    }

    private func commitColor(_ color: Color) {
        let hex = color.configHex(in: environment)
        if hex.lowercased() != effective.lowercased() {
            set(hex)
        }
    }
}

extension Color {
    /// Resolves any Ghostty color literal (`#RRGGBB`, `#RGB`, or X11/CSS named color)
    /// via `GhosttyTerminal.TerminalColor` and `ghostty_config_get`.
    init(configHex: String) {
        if let terminalColor = GhosttyConfigRuntime.resolveColor(configHex) {
            self.init(terminalColor)
        } else {
            self = .black
        }
    }

    /// Formats the sRGB `#rrggbb` hex value using SwiftUI's native `Color.Resolved`.
    func configHex(in environment: EnvironmentValues = EnvironmentValues()) -> String {
        let resolved = resolve(in: environment)
        func byte(_ value: Float) -> UInt8 {
            UInt8((min(max(Double(value), 0), 1) * 255).rounded())
        }
        return String(format: "#%02x%02x%02x", byte(resolved.red), byte(resolved.green), byte(resolved.blue))
    }
}

/// A text field that sets its value when editing ends (Return, or focus
/// leaving it), not on every keystroke: a half-typed color or number is not
/// handed to Ghostty. Its text leads: a Form trails a row's value, and the
/// field sits there.
struct CommitField: View {
    let prompt: String
    let text: String
    /// In the default text size; in larger ones the field grows while its row
    /// has room, then its text shrinks.
    var width: CGFloat? = nil
    var monospaced = false
    let commit: (String) -> Void
    @ScaledMetric private var scale: CGFloat = 1.0
    @State private var draft = ""
    @FocusState private var focused: Bool

    init(_ prompt: String, text: String, width: CGFloat? = nil, monospaced: Bool = false, commit: @escaping (String) -> Void) {
        self.prompt = prompt
        self.text = text
        self.width = width
        self.monospaced = monospaced
        self.commit = commit
    }

    var body: some View {
        #if os(macOS)
            if let width {
                FixedWidthCommitField(
                    prompt: prompt,
                    text: text,
                    width: width,
                    monospaced: monospaced,
                    commit: commit
                )
                .frame(width: width, height: 22)
            } else {
                standardField
            }
        #else
            standardField
        #endif
    }

    private var standardField: some View {
        // The prompt given as one too: in a Mac form the title is the
        // row's label, hidden here, and an empty field showed nothing.
        TextField(prompt, text: $draft, prompt: Text(prompt))
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .focused($focused)
            .font(monospaced ? .body.monospaced() : .body)
            .multilineTextAlignment(.leading)
            .minimumScaleFactor(width == nil ? 1 : 0.5)
            .frame(minWidth: width, maxWidth: width.map { $0 * max(1, scale) })
            .onAppear { draft = text }
            .onChange(of: text) { _, new in if !focused { draft = new } }
            .onChange(of: focused) { _, now in if !now, draft != text { commit(draft) } }
            .onSubmit { if draft != text { commit(draft) } }
            #if os(iOS)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            #endif
    }
}

#if os(macOS)
    /// Rounded-bezel `NSTextField` with a constant intrinsic footprint so programmatic
    /// stepper/preset updates never invalidate parent `Form` or `NSHostingView.minSize()`.
    private struct FixedWidthCommitField: NSViewRepresentable {
        let prompt: String
        let text: String
        let width: CGFloat
        let monospaced: Bool
        let commit: (String) -> Void
        @Environment(\.isEnabled) private var isEnabled

        final class Field: NSTextField {
            var fixedWidth: CGFloat = 90

            override var intrinsicContentSize: NSSize {
                NSSize(width: fixedWidth, height: 22)
            }

            override func invalidateIntrinsicContentSize() {
                // Width and height are fixed; suppress upward layout invalidation on string edits.
            }
        }

        final class Coordinator: NSObject, NSTextFieldDelegate {
            var parent: FixedWidthCommitField

            init(_ parent: FixedWidthCommitField) {
                self.parent = parent
            }

            func controlTextDidEndEditing(_ obj: Notification) {
                guard let field = obj.object as? NSTextField else { return }
                let typed = field.stringValue
                if typed != parent.text {
                    parent.commit(typed)
                }
            }

            func control(_ control: NSControl, textView _: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
                guard commandSelector == #selector(NSResponder.insertNewline(_:)),
                      let field = control as? NSTextField
                else { return false }
                let typed = field.stringValue
                if typed != parent.text {
                    parent.commit(typed)
                }
                field.window?.makeFirstResponder(nil)
                return true
            }
        }

        func makeCoordinator() -> Coordinator {
            Coordinator(self)
        }

        func makeNSView(context: Context) -> Field {
            let field = Field(frame: NSRect(x: 0, y: 0, width: width, height: 22))
            field.fixedWidth = width
            field.bezelStyle = .roundedBezel
            field.isBezeled = true
            field.drawsBackground = true
            field.usesSingleLineMode = true
            field.lineBreakMode = .byTruncatingTail
            field.cell?.wraps = false
            field.cell?.isScrollable = true
            field.delegate = context.coordinator
            apply(to: field)
            field.stringValue = text
            return field
        }

        func updateNSView(_ field: Field, context: Context) {
            context.coordinator.parent = self
            field.fixedWidth = width
            apply(to: field)
            if field.currentEditor() == nil, field.stringValue != text {
                field.stringValue = text
            }
        }

        private func apply(to field: Field) {
            let targetFont = monospaced
                ? NSFont.monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
                : NSFont.systemFont(ofSize: NSFont.systemFontSize)
            if field.font != targetFont { field.font = targetFont }
            if field.placeholderString != prompt { field.placeholderString = prompt }
            if field.isEnabled != isEnabled { field.isEnabled = isEnabled }
            field.setAccessibilityTitle(prompt)
        }
    }
#endif
