import RayonDesign
import SwiftUI

// MARK: - Shortcuts in effect

struct ParsedShortcut {
    let index: Int
    let raw: String
    let binding: Keybinding
    let applies: Bool
    /// Ghostty's own, as it comes.
    let isDefault: Bool
    let searchText: String
    /// What else in the terminal has the same keys.
    let usedBy: [String]

    func answers(_ query: ShortcutQuery) -> Bool {
        applies && query.matches(searchText, steps: binding.steps)
    }
}

extension TerminalSettings {
    nonisolated static let defaultShortcuts = SettingCatalog.shared.setting("keybind")?.defaultValue.values ?? []

    /// The shortcuts in effect: after the last `keybind = clear`, the
    /// ones set; else Ghostty's defaults and then the ones set.
    var shortcuts: [String] {
        let own = rawValues("keybind")
        if let clear = own.lastIndex(of: "clear") { return Array(own[(clear + 1)...]) }
        return Self.defaultShortcuts + own
    }

    /// Parsed shortcut models cached against the current `keybind` slot so
    /// view renders and search queries never re-parse unchanged bindings.
    var parsedShortcuts: [ParsedShortcut] {
        let entries = shortcuts
        if cachedShortcutSource == entries {
            return cachedParsedShortcuts
        }
        let defaults = Set(Self.defaultShortcuts)
        let parsed = entries.map(Keybinding.init)
        let applies = parsed.map(KeybindingNames.applies)
        let byKeys = Dictionary(grouping: parsed.indices.filter { applies[$0] && parsed[$0].errors.isEmpty }) { parsed[$0].canonical }
        let built = entries.indices.map { index -> ParsedShortcut in
            let binding = parsed[index]
            let same = applies[index] ? byKeys[binding.canonical] ?? [] : []
            return ParsedShortcut(
                index: index,
                raw: entries[index],
                binding: binding,
                applies: applies[index],
                isDefault: defaults.contains(entries[index]),
                searchText: applies[index] ? KeybindingNames.searchText(binding, raw: entries[index]) : "",
                usedBy: same.contains(index) ? same.filter { $0 != index }.map { KeybindingNames.summary(parsed[$0]) } : []
            )
        }
        cachedShortcutSource = entries
        cachedParsedShortcuts = built
        return built
    }

    /// Makes `list` the whole set of shortcuts.
    func setShortcuts(_ list: [String]) {
        set("keybind", Set(list) == Set(Self.defaultShortcuts) ? [] : ["clear"] + list)
    }
}

// MARK: - List

/// Every shortcut Rayon's terminal takes, as form sections by what it does.
/// Click the keys to record others; pick the action from the menu beside
/// them; Advanced… edits sequences and Ghostty's own syntax. One of
/// Ghostty's own that was removed stays listed without keys.
struct KeybindingList: View {
    /// Only the shortcuts that answer it show.
    var query = ShortcutQuery("")
    /// What outside the terminal has these keys too; whether the terminal's
    /// shortcut is still Ghostty's own comes with them.
    var usedBy: (KeyCombination, _ isDefault: Bool) -> [String] = { _, _ in [] }
    private var settings: TerminalSettings { .shared }
    @State private var editing: Editing?
    /// The row whose recorder is listening; one at a time.
    @State private var recording: Int?
    /// The row whose action popover is currently open; mounted lazily on click.
    @State private var pickingActionRowID: Int?
    /// A shortcut being added: its action is chosen, its keys are being
    /// recorded. It is saved once they are, and dropped if recording stops.
    @State private var draft: Keybinding?
    @State private var confirmReset = false

    private static let draftID = -1

    private struct Editing: Identifiable {
        let id = UUID()
        /// The shortcut's place in the list; nil for a new one.
        let index: Int?
        var raw: String
    }

    /// A shortcut as shown.
    private struct Row: Identifiable {
        /// Its place in the list; below zero for one that is not in it.
        let id: Int
        /// Without steps when it has no keys.
        var binding: Keybinding
        let raw: String
        /// What else has the same keys.
        var usedBy: [String] = []
        /// The one of Ghostty's own it was before it was changed.
        var original: String?
    }

    var body: some View {
        let groups = groups()
        #if os(macOS)
            let option = SettingCatalog.shared.setting("macos-option-as-alt").flatMap { setting in
                query.matches(SettingsLayout.searchBlobByKey[setting.key] ?? "", steps: []) ? setting : nil
            }
            // Without a row of its own, its header would take the style of
            // the group below.
            let hasOwnRows = option != nil || draft != nil
            if hasOwnRows {
                presenting(Section {
                    if let option { SettingRow(setting: option) }
                    draftRow
                } header: {
                    HStack {
                        Text("Inside the Terminal", bundle: .module)
                        Spacer()
                        addMenu
                            .menuStyle(.button)
                            .controlSize(.small)
                    }
                })
            }
        #else
            let hasOwnRows = true
            let hidden = settings.parsedShortcuts.filter { !$0.applies }.count
            presenting(Section {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        addMenu
                        Spacer()
                        restoreButton
                    }
                    VStack(alignment: .leading) {
                        addMenu
                        restoreButton
                    }
                }
                .buttonStyle(.borderless)
                .rxFormButtons()
                draftRow
            } footer: {
                if hidden > 0 {
                    Text("\(hidden) of Ghostty's shortcuts are for windows, tabs and splits, which Rayon manages itself; they are not shown.", bundle: .module)
                }
            })
        #endif
        ForEach(groups, id: \.title) { group in
            let section = Section(group.title) {
                ForEach(group.rows) { row($0) }
            }
            if !hasOwnRows, group.title == groups.first?.title {
                presenting(section)
            } else {
                section
            }
        }
    }

    #if os(iOS)
        private var restoreButton: some View {
            Button(.init("Restore Defaults…", bundle: .module)) { confirmReset = true }
                .disabled(!settings.isSet("keybind"))
        }
    #endif

    /// The dialogs, on one view only: on a group of sections each would get its own.
    private func presenting(_ content: some View) -> some View {
        content
            .confirmationDialog(Text("Restore the default shortcuts?", bundle: .module), isPresented: $confirmReset, titleVisibility: .visible) {
                Button(.init("Restore Defaults", bundle: .module), role: .destructive) { settings.reset("keybind") }
            }
            .sheet(item: $editing) { item in
                KeybindingBuilder(raw: item.raw) { raw in
                    save(Keybinding(raw), at: item.index)
                    editing = nil
                } cancel: {
                    editing = nil
                }
            }
            .onChange(of: recording) { if recording != Self.draftID { draft = nil } }
    }

    // MARK: Rows

    private static let defaults = TerminalSettings.defaultShortcuts.map { (raw: $0, binding: Keybinding($0)) }
        .filter { KeybindingNames.applies($0.binding) }

    private func groups() -> [(title: String, rows: [Row])] {
        let list = settings.parsedShortcuts
        let present = Set(list.map(\.raw))
        var missing = Array(Self.defaults.enumerated().filter { !present.contains($0.element.raw) })
        var rows = list.filter(\.applies).map { entry in
            var row = Row(id: entry.index, binding: entry.binding, raw: entry.raw, usedBy: entry.usedBy)
            if let keys = entry.binding.steps.count == 1 ? KeyCombination(rawValue: entry.binding.steps[0]) : nil {
                row.usedBy += usedBy(keys, entry.isDefault)
            }
            if !entry.isDefault, let index = missing.firstIndex(where: {
                $0.element.binding.action == entry.binding.action && $0.element.binding.argument == entry.binding.argument
            }) {
                row.original = missing.remove(at: index).element.raw
            }
            return row
        }
        rows += missing.map { offset, element in
            var binding = element.binding
            binding.steps = []
            return Row(id: Self.draftID - 1 - offset, binding: binding, raw: element.raw, original: element.raw)
        }
        if !query.isEmpty {
            rows = rows.filter { query.matches(KeybindingNames.searchText($0.binding, raw: $0.raw), steps: $0.binding.steps) }
        }
        let placed = Dictionary(grouping: rows.map { (row: $0, place: KeybindingNames.place(of: $0.binding)) }, by: \.place.group)
        return KeybindingNames.listedGroups.compactMap { title in
            placed[title].map { members in
                (title, members.sorted { ($0.place.index, KeybindingNames.summary($0.row.binding)) < ($1.place.index, KeybindingNames.summary($1.row.binding)) }.map(\.row))
            }
        }
    }

    private func row(_ row: Row) -> some View {
        ShortcutRow(
            steps: row.binding.steps,
            usedBy: row.usedBy,
            isRecording: isRecording(row.id),
            record: row.binding.steps.count > 1 || !ShortcutRecorder.canRecord ? nil : { step in
                var next = row.binding
                next.steps = [step]
                save(next, at: row.id)
            },
            edit: { advanced(row) },
            clear: { remove(row) },
            reset: row.original.map { original in { save(Keybinding(original), at: row.id) } }
        ) {
            HStack(spacing: 6) {
                actionMenu(row)
                if !row.binding.errors.isEmpty {
                    let errors = row.binding.errors.joined(separator: "\n")
                    Image(systemName: "exclamationmark.octagon.fill")
                        .foregroundStyle(.red)
                        .help(errors)
                        .accessibilityLabel(errors)
                }
            }
        }
        .contextMenu {
            Button(.init("Advanced…", bundle: .module)) { advanced(row) }
            if row.id >= 0 {
                Button(.init("Delete", bundle: .module), role: .destructive) { remove(row) }
            }
        }
        #if os(iOS)
        .swipeActions {
            if row.id >= 0 {
                Button(.init("Delete", bundle: .module), role: .destructive) { remove(row) }
            }
        }
        #endif
    }

    /// The shortcut being added, on top, where its prompt is in sight.
    @ViewBuilder private var draftRow: some View {
        if let draft {
            row(Row(id: Self.draftID, binding: draft, raw: draft.rendered))
        }
    }

    // MARK: Changes

    /// Puts `binding` at `index`, or adds it for one that is not in the list.
    private func save(_ binding: Keybinding, at index: Int?) {
        var next = settings.shortcuts
        if let index, next.indices.contains(index) { next[index] = binding.rendered } else { next.append(binding.rendered) }
        settings.setShortcuts(next)
    }

    /// Ghostty has no line for an action without keys, so clearing a
    /// shortcut's keys removes it; Undo brings it back.
    private func remove(_ row: Row) {
        var next = settings.shortcuts
        guard next.indices.contains(row.id) else { return }
        next.remove(at: row.id)
        settings.setShortcuts(next)
    }

    private func advanced(_ row: Row) {
        editing = Editing(index: row.id < 0 ? nil : row.id, raw: row.raw)
    }

    /// Gives `row` (nil: a new shortcut) another action. One that needs text
    /// or a sequence opens the advanced editor; a number or a choice gets a
    /// default to change there.
    private func choose(_ action: String, argument: String?, for row: Row?) {
        var next = row?.binding ?? Keybinding()
        next.action = action
        next.argument = argument ?? Self.defaultArgument(action)
        let definition = KeybindingCatalog.shared.actionsByName[action]
        let needsText = next.argument == nil && ["text", "free"].contains(definition?.type) && definition?.allowEmpty != true
        if let row, row.id >= 0 {
            if needsText { editing = Editing(index: row.id, raw: next.rendered) } else { save(next, at: row.id) }
            return
        }
        // One without keys gets some to change in the advanced editor.
        if next.steps.isEmpty { next.steps = Keybinding().steps }
        if needsText || !ShortcutRecorder.canRecord {
            recording = nil
            editing = Editing(index: nil, raw: next.rendered)
        } else {
            draft = next
            recording = Self.draftID
        }
    }

    private static func defaultArgument(_ action: String) -> String? {
        guard let definition = KeybindingCatalog.shared.actionsByName[action] else { return nil }
        switch definition.type {
        case "enum": return definition.allowEmpty == true ? nil : definition.options?.first
        case "number", "integer", "unsignedInteger": return action == "set_font_size" ? "13" : String(Int(max(definition.min ?? 1, 1)))
        case "resize": return "right,10"
        default: return nil
        }
    }

    // MARK: Cells

    private func isRecording(_ id: Int) -> Binding<Bool> {
        Binding(get: { recording == id }, set: { on in
            if on { recording = id } else if recording == id { recording = nil }
        })
    }

    /// Lightweight button showing the shortcut's action title that lazily mounts
    /// an action picker popover only for the clicked row (replacing 38-item nested
    /// `Menu`s + `IdealWidthUpToProposal` double-measurement per visible row).
    private func actionMenu(_ row: Row) -> some View {
        let summary = KeybindingNames.summary(row.binding)
        let isPicking = Binding(
            get: { pickingActionRowID == row.id },
            set: { open in
                if open { pickingActionRowID = row.id } else if pickingActionRowID == row.id { pickingActionRowID = nil }
            }
        )
        return Button {
            pickingActionRowID = row.id
        } label: {
            HStack(spacing: 4) {
                Text(summary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(summary + "\n" + row.raw)
        .popover(isPresented: isPicking, arrowEdge: .bottom) {
            ActionPickerPopover(selectedAction: row.binding.action, selectedArgument: row.binding.argument) { action, argument in
                pickingActionRowID = nil
                choose(action, argument: argument, for: row)
            }
        }
    }

    private var addMenu: some View {
        Menu {
            ForEach(KeybindingNames.groups, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.actions, id: \.self) { action in
                        Button(KeybindingNames.action(action)) { choose(action, argument: nil, for: nil) }
                    }
                }
            }
            Section(KeybindingNames.lineEditing) {
                ForEach(KeybindingNames.lineEditingSequences, id: \.title) { sequence in
                    Button(sequence.title) { choose(sequence.action, argument: sequence.argument, for: nil) }
                }
            }
            Divider()
            Button(.init("Advanced…", bundle: .module)) {
                recording = nil
                editing = Editing(index: nil, raw: Keybinding().rendered)
            }
        } label: {
            Label(.init("Add Shortcut", bundle: .module), systemImage: "plus")
        }
        .fixedSize()
    }
}

#if os(macOS)
    /// The terminal's own shortcuts, for the app's Shortcuts page.
    public struct TerminalShortcutSections: View {
        private let query: ShortcutQuery
        private let usedBy: (KeyCombination, Bool) -> [String]

        /// `usedBy` names the app's commands with the same keys; it is told
        /// whether the terminal's shortcut is still Ghostty's own.
        public init(query: ShortcutQuery, usedBy: @escaping (KeyCombination, _ isDefault: Bool) -> [String]) {
            self.query = query
            self.usedBy = usedBy
        }

        public var body: some View {
            KeybindingList(query: query, usedBy: usedBy)
        }
    }

    public extension TerminalSettings {
        private static let shortcutKeys = ["keybind", "macos-option-as-alt"]

        /// Whether anything `TerminalShortcutSections` shows was changed.
        var hasOwnShortcuts: Bool {
            Self.shortcutKeys.contains(where: isSet)
        }

        func resetShortcuts() {
            reset(Self.shortcutKeys)
        }

        /// What the terminal does with these keys, for the app's commands to
        /// name; `includingDefaults` with Ghostty's own shortcuts.
        func shortcuts(using keys: KeyCombination, includingDefaults: Bool) -> [String] {
            parsedShortcuts.filter { entry in
                entry.applies && (includingDefaults || !entry.isDefault)
                    && entry.binding.steps.count == 1 && KeyCombination(rawValue: entry.binding.steps[0]) == keys
            }
            .map { KeybindingNames.summary($0.binding) }
        }

        /// Whether `TerminalShortcutSections` shows anything for `query`.
        func hasShortcuts(for query: ShortcutQuery) -> Bool {
            query.matches(SettingsLayout.searchBlobByKey["macos-option-as-alt"] ?? "", steps: [])
                || parsedShortcuts.contains { $0.answers(query) }
        }
    }
#endif

// MARK: - Builder

/// One shortcut: its keys (recorded or picked), its action and the action's
/// argument, and when it applies; Ghostty's own syntax underneath.
struct KeybindingBuilder: View {
    @State var raw: String
    let save: (String) -> Void
    let cancel: () -> Void
    @State private var recordingStep: Int?

    init(raw: String, save: @escaping (String) -> Void, cancel: @escaping () -> Void) {
        _raw = State(initialValue: raw)
        self.save = save
        self.cancel = cancel
    }

    private var parsed: Keybinding { Keybinding(raw) }
    private var definition: KeybindingAction? { KeybindingCatalog.shared.actionsByName[parsed.action] }

    private func edit(_ mutation: (inout Keybinding) -> Void) {
        var next = parsed
        mutation(&next)
        raw = next.rendered
    }

    var body: some View {
        NavigationStack {
            Form {
                ForEach(Array(parsed.steps.enumerated()), id: \.offset) { index, step in
                    Section(parsed.steps.count > 1 ? String(localized: "Keys, step \(index + 1)", bundle: .module) : String(localized: "Keys", bundle: .module)) {
                        stepEditor(index: index, step: step)
                    }
                }
                Section {
                    Button(.init("Add Step", bundle: .module), systemImage: "plus") { edit { $0.steps.append("key_k") } }
                        .disabled(parsed.steps.count >= 4)
                        .help(.init("Make a sequence: press the first keys, release, then the next", bundle: .module))
                }
                Section {
                    Picker(.init("Action", bundle: .module), selection: Binding(get: { parsed.action }, set: { name in edit { $0.action = name; $0.argument = nil } })) {
                        ForEach(KeybindingNames.groups, id: \.title) { group in
                            Section(group.title) {
                                ForEach(group.actions, id: \.self) { Text(KeybindingNames.action($0)).tag($0) }
                            }
                        }
                    }
                    argumentEditor
                } footer: {
                    if let description = definition?.description { Text(description) }
                }
                Section {
                    Toggle(.init("Also send the keys to the program", bundle: .module), isOn: prefix("unconsumed"))
                    Toggle(.init("Only when the action can run", bundle: .module), isOn: prefix("performable"))
                } header: {
                    Text("When", bundle: .module)
                }
                Section {
                    // A labelled field in a Mac Form trails its text whatever
                    // the alignment; the header names this one.
                    TextField(String(localized: "Ghostty syntax", bundle: .module), text: $raw)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.leading)
                        .font(.body.monospaced())
                        #if os(iOS)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        #endif
                } header: {
                    Text("Ghostty Syntax", bundle: .module)
                } footer: {
                    if !parsed.errors.isEmpty {
                        Text(parsed.errors.joined(separator: "\n")).foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(parsed.steps.isEmpty ? String(localized: "Shortcut", bundle: .module) : KeybindingNames.trigger(parsed))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(.init("Cancel", bundle: .module), action: cancel) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(.init("Save", bundle: .module)) { save(raw) }
                        .disabled(!parsed.errors.isEmpty || recordingStep != nil)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 520)
        #endif
    }

    private func prefix(_ name: String) -> Binding<Bool> {
        Binding(get: { parsed.prefixes.contains(name) }, set: { on in
            edit {
                $0.prefixes.removeAll { $0 == name || $0 == "global" || $0 == "all" }
                if on { $0.prefixes.append(name) }
            }
        })
    }

    @ViewBuilder private func stepEditor(index: Int, step: String) -> some View {
        let (mods, key) = Keybinding.splitStep(step)
        HStack {
            // Without a keyboard to record from, the pickers below set the keys.
            if ShortcutRecorder.canRecord {
                ShortcutRecorder(
                    steps: [step],
                    isRecording: Binding(get: { recordingStep == index }, set: { on in
                        if on { recordingStep = index } else if recordingStep == index { recordingStep = nil }
                    })
                ) { recorded in
                    edit { if $0.steps.indices.contains(index) { $0.steps[index] = recorded } }
                }
            } else {
                KeyCaps(text: KeybindingNames.step(step))
            }
            Spacer()
            if parsed.steps.count > 1 {
                Button(role: .destructive) { edit { $0.steps.remove(at: index) } } label: {
                    Label(.init("Remove Step", bundle: .module), systemImage: "minus.circle")
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
            }
        }
        RXFlowLayout(spacing: 8) {
            ForEach(KeybindingNames.modifiers, id: \.id) { modifier in
                Toggle(modifier.symbol + " " + modifier.name, isOn: Binding(get: { mods.contains(modifier.id) }, set: { on in
                    edit {
                        var (current, key) = Keybinding.splitStep($0.steps[index])
                        current.removeAll { $0 == modifier.id }
                        if on { current.append(modifier.id) }
                        $0.steps[index] = (current.sorted() + [key]).joined(separator: "+")
                    }
                }))
                .toggleStyle(.button)
            }
        }
        Picker(.init("Key", bundle: .module), selection: Binding(get: { key }, set: { name in edit { $0.steps[index] = (mods.sorted() + [name]).joined(separator: "+") } })) {
            ForEach(KeybindingNames.keyGroups, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.keys, id: \.self) { Text(KeybindingNames.key($0)).tag($0) }
                }
            }
            if !KeybindingNames.keyGroups.contains(where: { $0.keys.contains(key) }) {
                Text(KeybindingNames.key(key)).tag(key)
            }
        }
    }

    @ViewBuilder private var argumentEditor: some View {
        if let definition, definition.type != "none" {
            let argument = Binding(get: { parsed.argument ?? "" }, set: { value in edit { $0.argument = value.isEmpty ? nil : value } })
            switch definition.type {
            case "enum":
                Picker(.init("Option", bundle: .module), selection: argument) {
                    if definition.allowEmpty == true { Text("Default", bundle: .module).tag("") }
                    ForEach(definition.options ?? [], id: \.self) { Text(KeybindingNames.option($0)).tag($0) }
                }
            case "number", "integer", "unsignedInteger":
                LabeledContent(definition.name.contains("font") ? String(localized: "Points", bundle: .module) : String(localized: "Amount", bundle: .module)) {
                    HStack {
                        TextField("1", text: argument)
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.leading)
                            .frame(width: 80)
                        Stepper(String(localized: "Amount", bundle: .module), onIncrement: { argument.wrappedValue = format((Double(argument.wrappedValue) ?? 0) + 1) },
                                onDecrement: {
                                    let next = (Double(argument.wrappedValue) ?? 0) - 1
                                    argument.wrappedValue = format(definition.type == "unsignedInteger" ? max(0, next) : next)
                                })
                            .labelsHidden()
                    }
                }
            default:
                // In a LabeledContent with its own label hidden: a labelled
                // field in a Mac Form trails its text whatever the alignment.
                LabeledContent(definition.type == "text" ? String(localized: "Text", bundle: .module) : String(localized: "Sequence", bundle: .module)) {
                    TextField(definition.type == "text" ? String(localized: "Text to type (\\n, \\x1b…)", bundle: .module) : String(localized: "Sequence", bundle: .module), text: argument)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.leading)
                        .font(.body.monospaced())
                }
            }
        }
    }

    private func format(_ number: Double) -> String {
        // Beyond this the Int conversion would trap; keep the text as typed.
        guard number.isFinite, abs(number) <= 9e15 else { return String(number) }
        return number.rounded() == number ? String(Int(number)) : String(number)
    }
}

/// Lazy popover listing all terminal keybinding actions and line-editing sequences.
private struct ActionPickerPopover: View {
    let selectedAction: String
    let selectedArgument: String?
    let select: (String, String?) -> Void

    var body: some View {
        List {
            ForEach(KeybindingNames.groups, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.actions, id: \.self) { action in
                        actionRow(
                            title: KeybindingNames.action(action),
                            isSelected: selectedAction == action && (selectedArgument ?? "").isEmpty
                        ) {
                            select(action, nil)
                        }
                    }
                }
            }
            Section(KeybindingNames.lineEditing) {
                ForEach(KeybindingNames.lineEditingSequences, id: \.title) { sequence in
                    actionRow(
                        title: sequence.title,
                        isSelected: selectedAction == sequence.action && selectedArgument == sequence.argument
                    ) {
                        select(sequence.action, sequence.argument)
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        // Always shown, as some Macs have it, it has a black track here.
        .scrollIndicators(.never)
        .multilineTextAlignment(.leading)
        .settingChooser(String(localized: "Action", bundle: .module)) {
            $0.frame(minWidth: 260, idealWidth: 280, minHeight: 280, idealHeight: 340)
        }
    }

    private func actionRow(title: String, isSelected: Bool, choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            HStack {
                Text(title)
                    .lineLimit(1)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
