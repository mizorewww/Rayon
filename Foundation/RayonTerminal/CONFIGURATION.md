# Terminal settings in Rayon

Rayon's single **Settings** holds the app's own pages and every terminal
category in one native SwiftUI view: a sidebar list and a grouped `Form` on
macOS, a `NavigationStack` of lists and forms on iOS, with one search across
all of it. There is no web view, JavaScript runtime or downloaded font.

The terminal's shortcuts are a category of their own on iOS, **Keyboard**. On
the Mac they are the last group of the app's **Shortcuts** page
(`TerminalShortcutSections`), below the menu bar's commands (`AppCommand`), so
that one search covers both and each names what else has its keys.

## The file

The options that are set are kept as JSON in `terminal-settings.json`, in the
app's Application Support folder; Ghostty's configuration text is made from
them in memory. A change is applied to every open terminal about a quarter of
a second after the last edit, once libghostty accepts both the light and the
dark variant, and only then written. A change Ghostty rejects is shown with
Ghostty's diagnostic and neither applied nor saved. Undo and Redo cover
Settings' own changes.

On the Mac, **Import from Ghostty** reads Ghostty's own configuration files,
`config-file` includes too, sets the options Rayon has and names the ones it
skipped. The settings backup (`.rayonsettings`) carries the terminal settings;
restoring one applies them at once. iCloud sync carries every key except the
ones that belong to a device (font size, window padding).

## The model

- `settings.json`: the Ghostty options that take effect in Rayon's terminal
  (86), each with its name, documentation, default, platforms and input type,
  derived from
  [zerebos/ghostty-config](https://github.com/zerebos/ghostty-config/tree/fa7489fdb50015571d15375c2a3806f2ba1f6bf3)
  (Apache-2.0). `SettingControlKind` maps each to a native control: `Toggle`,
  `Slider`, number field with `Stepper` and presets, `Picker` (segmented when
  short), BlossomColorPicker colors, lists, flag sets, linked pairs, durations,
  lengths and byte counts; fonts, theme, palette, shortcuts and code point
  maps have editors of their own.
- `SettingsLayout`: the categories and groups. They hold exactly
  `RayonTerminalConfiguration.supportedKeys` and `theme`; a test checks that
  every option appears exactly once.
- Themes: GhosttyTheme's catalog plus `themes.json`, the iTerm2-Color-Schemes
  themes it does not ship (633 in all), with one theme or one each for light
  and dark appearance.
- Shortcuts: Ghostty's defaults until the list is changed; then the settings
  hold `keybind = clear` and the whole list, so a deleted default stays deleted.
  Window, tab and split actions are not shown, since Rayon manages those.

## Applying

`RayonTerminalConfiguration` builds what terminals get: Rayon's base (its
defaults and the unbinding of Ghostty's own search keys, which Rayon's find
bar replaces), the theme's colors, the supported keys that are set, then the
app's Copy on Select and clipboard access preferences. Existing surfaces, SSH
backends and scrollback stay alive; fractional font sizes stay fractional;
toolbar zoom survives a view's reappearance.

The preview above the terminal categories is a real `RayonTerminalView`,
connected to nothing, showing a fixed ANSI sample with the applied settings.

## Validation

`swift test --package-path Foundation/RayonTerminal` covers reachability of
every option, themes, import from Ghostty, apply/reject/undo, sync, shortcut
semantics, compound values and live surface/font continuity.

Data refresh instructions live in `Workflow/Scripts/GhosttyConfig/README.md`.
