import Foundation
import GhosttyTerminal
import GhosttyTheme

/// The configuration every terminal shares: Rayon's base, the theme's
/// colors, the settings that apply inside Rayon, then the app's clipboard
/// policy. Changing it keeps open terminals, their SSH backends and their
/// scrollback.
@MainActor
enum RayonTerminalConfiguration {
    static let didApply = Notification.Name("RayonTerminalConfigurationDidApply")

    /// The font size the applied settings set, if they set one; terminals
    /// read it when told `didApply`.
    private(set) static var appliedFontSize: Double?

    /// The app's Copy on Select preference. The app stores it with its own
    /// preferences and sets it here; a `copy-on-select` setting is not used.
    private(set) static var copyOnSelect = true
    /// Whether a program in a terminal may read and replace the system
    /// clipboard (OSC 52). Like Copy on Select, the app stores them.
    private(set) static var clipboardRead = TerminalAccess.ask
    private(set) static var clipboardWrite = TerminalAccess.allow

    static let controller: TerminalController = {
        let controller = TerminalController(configuration: base)
        do {
            try apply(TerminalSettings.shared.applied, to: controller)
            appliedFontSize = TerminalSettings.shared.applied["font-size"]?.last.flatMap(Double.init)
        } catch {
            TerminalSettings.shared.issue = String(localized: "The terminal settings were not applied: \(error.localizedDescription)", bundle: .module)
        }
        return controller
    }()

    /// `clipboard`, not `true`: the runtime advertises a selection clipboard
    /// that nothing on Apple platforms reads, and `true` may copy only there.
    private static var copyOnSelectValue: String { copyOnSelect ? "clipboard" : "none" }

    /// Applies to every terminal, open ones included, keeping their scrollback.
    static func setCopyOnSelect(_ enabled: Bool) {
        guard copyOnSelect != enabled else { return }
        copyOnSelect = enabled
        try? apply(TerminalSettings.shared.applied)
    }

    /// Applies to every terminal, open ones included, keeping their scrollback.
    static func setClipboardAccess(read: TerminalAccess, write: TerminalAccess) {
        guard clipboardRead != read || clipboardWrite != write else { return }
        clipboardRead = read
        clipboardWrite = write
        try? apply(TerminalSettings.shared.applied)
    }

    /// Ghostty's search bindings, which Rayon leaves to its own find bar: with
    /// them bound, Escape ended Ghostty's search instead of reaching the remote
    /// program (vim stayed in insert mode) and left the bar showing a query
    /// whose highlights were gone.
    nonisolated static let unboundTriggers = ["escape", "super+f", "super+shift+f", "super+e", "super+g", "super+shift+g"]

    /// Ghostty's bindings for tabs and splits, which are Rayon's own. On the
    /// Mac the menu bar has a key first; an iPad's menu gets only what the
    /// view with the keyboard leaves.
    #if os(iOS)
        nonisolated private static let tabTriggers = [
            "super+t", "super+w", "super+d", "super+shift+d",
            "super+shift+bracket_left", "super+shift+bracket_right", "super+shift+[", "super+shift+]",
        ] + (1 ... 9).flatMap { ["super+digit_\($0)", "super+\($0)"] }
    #else
        nonisolated private static let tabTriggers: [String] = []
    #endif

    /// What every terminal starts from, ahead of the user's settings.
    nonisolated static let base: TerminalConfiguration = (unboundTriggers + tabTriggers).reduce(defaults) {
        $0.custom("keybind", "\($1)=unbind")
    }

    nonisolated private static let defaults: TerminalConfiguration = {
        #if os(macOS)
            // A pane is a card with round corners, which Ghostty's own 2 points
            // put the text into.
            TerminalConfiguration.default.custom("window-padding-x", "10").custom("window-padding-y", "8")
        #else
            // The library's is 10 on iOS; Rayon's terminals start at 14 everywhere.
            TerminalConfiguration.default.custom("font-size", "14")
        #endif
    }()

    /// Values Rayon's terminal starts from where they differ from Ghostty's own
    /// defaults (font size, thickened text, blinking block cursor). Settings
    /// shows these as the defaults, because they are what the terminal uses.
    /// Of two values for a key the last counts, as it does for Ghostty.
    nonisolated static let runtimeDefaults: [String: [String]] = {
        var result: [String: [String]] = [:]
        for line in defaults.rendered.components(separatedBy: "\n") {
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            result[key] = [value]
        }
        return result
    }()

    /// The settings Settings shows, but `theme`, which `lines` resolves into colors.
    nonisolated static let supportedKeys: Set<String> = Set(SettingsLayout.categories.flatMap(\.keys)).subtracting(["theme"])

    nonisolated static let supportedActions: Set<String> = [
        "ignore", "unbind", "csi", "esc", "text", "cursor_key", "reset", "copy_to_clipboard", "paste_from_clipboard",
        "paste_from_selection", "copy_url_to_clipboard", "copy_title_to_clipboard", "increase_font_size", "decrease_font_size",
        "reset_font_size", "set_font_size", "clear_screen", "select_all", "scroll_to_top", "scroll_to_bottom",
        "scroll_to_selection", "scroll_to_row", "scroll_page_up", "scroll_page_down", "scroll_page_fractional", "scroll_page_lines",
        "adjust_selection", "jump_to_prompt", "toggle_readonly", "toggle_mouse_reporting", "end_key_sequence",
    ]

    /// Whether a `keybind` value takes effect inside Rayon.
    nonisolated static func applies(keybind value: String) -> Bool {
        if value == "clear" { return true }
        let binding = Keybinding(value)
        return binding.errors.isEmpty && supportedActions.contains(binding.action)
            && !binding.prefixes.contains("global") && !binding.prefixes.contains("all")
    }

    /// Builds the configuration for one appearance from the cached theme
    /// `TerminalConfiguration`, overlaying only user-set keys and clipboard policy.
    static func configuration(for config: [String: [String]], dark: Bool) -> TerminalConfiguration {
        let themeBase = TerminalThemes.configuration(for: config["theme"]?.last ?? "", dark: dark)
        return TerminalConfiguration(startingFrom: themeBase) { builder in
            for (key, values) in config.sorted(by: { $0.key < $1.key }) where supportedKeys.contains(key) {
                for value in values where key != "keybind" || applies(keybind: value) {
                    builder.withCustom(key, value)
                }
            }
            builder.withCustom("copy-on-select", copyOnSelectValue)
            builder.withCustom("clipboard-read", clipboardRead.rawValue)
            builder.withCustom("clipboard-write", clipboardWrite.rawValue)
        }
    }

    /// The whole configuration one appearance gets, as Ghostty reads it.
    static func contents(_ config: [String: [String]], dark: Bool) -> String {
        let overlay = configuration(for: config, dark: dark).rendered
        return overlay.isEmpty ? base.rendered : "\(base.rendered)\n\(overlay)"
    }

    /// Applies `config` to `target` (every terminal, by default) once Ghostty
    /// accepts it; otherwise throws Ghostty's diagnostics and changes nothing.
    /// `setTheme` is the one validation: it loads the appearance in use and
    /// keeps the old configuration when Ghostty reports a problem. The other
    /// appearance differs only in the theme's colors, which are always valid,
    /// so it needs no Ghostty of its own to check.
    static func apply(_ config: [String: [String]], to target: TerminalController? = nil) throws {
        let shared = target == nil
        let target = target ?? controller
        let theme = TerminalTheme(
            light: configuration(for: config, dark: false),
            dark: configuration(for: config, dark: true)
        )
        if target.theme != theme, !target.setTheme(theme) {
            throw ConfigError(target.lastConfigurationIssue ?? String(localized: "Ghostty did not accept the configuration", bundle: .module))
        }
        if shared {
            appliedFontSize = config["font-size"]?.last.flatMap(Double.init)
            NotificationCenter.default.post(name: didApply, object: nil)
        }
    }
}
