import BlossomColorPicker
import GhosttyTerminal
import SwiftUI

/// A color setting: the BlossomColorPicker swatch, its hex value, and the
/// named values the setting also takes (Ghostty's "cell-foreground", say).
struct ColorControl: View {
    /// The color shown: the setting's own, else what applies (theme, default).
    let effective: String
    /// The setting's own value, nil when it is not set.
    let value: String?
    var presets: [Setting.Option] = []
    let title: String
    let set: (String) -> Void
    @Environment(\.self) private var environment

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
            CommitField("#RRGGBB", text: value ?? effective, width: 84, monospaced: true) { set($0) }
            // Taken when the picker closes: a value set while it is open would
            // make a new picker under the pointer.
            BlossomColorPicker(initialColor: Color(configHex: effective), onDismiss: { color in
                let hex = color.configHex(in: environment)
                if hex.lowercased() != effective.lowercased() { set(hex) }
            })
                .frame(width: 22, height: 22)
                // The picker's own ring is white; this one keeps a near-white
                // swatch visible on a light background.
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.2), lineWidth: 0.5).allowsHitTesting(false))
                // The picker keeps the color it was made with; a value from
                // elsewhere (theme, undo, reset) makes a new one.
                .id(effective)
                .accessibilityLabel(title)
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
    var width: CGFloat? = nil
    var monospaced = false
    let commit: (String) -> Void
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
        // The prompt given as one too: in a Mac form the title is the
        // row's label, hidden here, and an empty field showed nothing.
        TextField(prompt, text: $draft, prompt: Text(prompt))
            .labelsHidden()
            .focused($focused)
            .font(monospaced ? .body.monospaced() : .body)
            .multilineTextAlignment(.leading)
            .frame(width: width)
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
