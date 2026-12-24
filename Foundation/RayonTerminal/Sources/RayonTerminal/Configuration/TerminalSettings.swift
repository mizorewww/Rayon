import Foundation
import Observation

/// Per-key observable storage so mutating one setting only invalidates the
/// row/control bound to that key instead of every control on the page.
@MainActor @Observable
final class SettingSlot {
    var values: [String]?
    var isSet: Bool

    init(_ values: [String]?) {
        self.values = values
        isSet = values != nil
    }
}

/// Per-group modified-key counter so subpage badges and Restore Defaults only
/// re-render when a group's modified state flips between empty and non-empty.
@MainActor @Observable
final class GroupModifiedSlot {
    var isModified: Bool

    init(_ isModified: Bool) {
        self.isModified = isModified
    }
}

/// Tracks undo-stack mutations for the iOS navigation bar buttons without
/// subscribing setting rows to global config edits.
@MainActor @Observable
final class UndoRevisionSlot {
    var value = 0
}

/// The terminal's settings: each Ghostty option set, with its values, kept
/// as JSON in the app's Application Support folder. A change is applied to
/// every open terminal a moment later, once Ghostty accepts it, and saved
/// right then. Ghostty's config text is made from them in memory.
@MainActor @Observable
public final class TerminalSettings {
    public static let shared = TerminalSettings()

    /// Posted after a change was applied and saved.
    public static let didChange = Notification.Name("me.mizorewww.rayon.terminalSettings.didChange")

    private static let ioQueue = DispatchQueue(label: "me.mizorewww.rayon.terminalSettings.io", qos: .utility)

    public let fileURL: URL

    /// Backing snapshot of what Settings shows, including unapplied changes.
    /// Views read per-key `SettingSlot`s via `rawValues`/`values`/`value`/`isSet`
    /// rather than observing this dictionary directly.
    @ObservationIgnored private var configStorage: [String: [String]]
    var config: [String: [String]] { configStorage }

    @ObservationIgnored private var slots: [String: SettingSlot] = [:]
    @ObservationIgnored private var groupSlots: [String: GroupModifiedSlot] = [:]
    @ObservationIgnored private var groupModifiedCounts: [String: Int] = [:]
    @ObservationIgnored var cachedShortcutSource: [String]?
    @ObservationIgnored var cachedParsedShortcuts: [ParsedShortcut] = []
    @ObservationIgnored let undoRevision = UndoRevisionSlot()
    @ObservationIgnored private var directoryVerified = false

    /// What the terminals use and is saved.
    @ObservationIgnored public private(set) var applied: [String: [String]]
    /// When the applied settings last changed, here or from elsewhere; nil
    /// before they ever did.
    @ObservationIgnored public private(set) var modified: Date?
    /// Why the last change, or the settings at launch, were not applied.
    var issue: String?

    /// Undo and redo for Settings' own changes: the Settings window's, so
    /// ⌘Z and Edit › Undo reach them, else one of its own.
    @ObservationIgnored var undoManager: UndoManager {
        windowUndoManager ?? ownUndoManager
    }

    @ObservationIgnored private weak var windowUndoManager: UndoManager?
    @ObservationIgnored private let ownUndoManager: UndoManager = {
        let manager = UndoManager()
        manager.groupsByEvent = false
        return manager
    }()

    /// Registers changes with `manager` from now on: the Settings window's,
    /// from its environment.
    public func useUndoManager(_ manager: UndoManager?) {
        guard let manager, manager !== windowUndoManager else { return }
        undoManager.removeAllActions(withTarget: self)
        windowUndoManager = manager
    }

    /// Told the size when an applied change sets another font size, or takes
    /// the one set back to the default.
    @ObservationIgnored public var onFontSizeChange: ((Double) -> Void)?
    @ObservationIgnored private var pendingApply: Task<Void, Never>?

    private static var folder: URL {
        URL.applicationSupportDirectory
            .appending(path: Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName, directoryHint: .isDirectory)
    }

    public static var defaultFileURL: URL { folder.appending(path: "terminal-settings.json") }

    /// Reads the settings at `fileURL`.
    public init(fileURL: URL = defaultFileURL) {
        self.fileURL = fileURL
        var initial: [String: [String]] = [:]
        let data = Self.ioQueue.sync { try? Data(contentsOf: fileURL) }
        if let data, let stored = try? JSONDecoder().decode(Stored.self, from: data) {
            initial = stored.values
            modified = stored.modified
            directoryVerified = true
        }
        configStorage = initial
        applied = initial
        for key in initial.keys {
            if let groupID = SettingsLayout.groupIDByKey[key] {
                groupModifiedCounts[groupID, default: 0] += 1
            }
        }
    }

    /// Reads the installed fonts and the themes off the main actor, so the
    /// first visit to Settings does not wait on CoreText or decoding them.
    public nonisolated static func preload() {
        Task.detached(priority: .utility) {
            _ = FontLibrary.families
            _ = TerminalThemes.all
        }
    }

    private struct Stored: Codable, Sendable {
        var values: [String: [String]]
        var modified: Date
    }

    // MARK: Slots & Reading

    private func slot(for key: String) -> SettingSlot {
        if let existing = slots[key] { return existing }
        let created = SettingSlot(configStorage[key])
        slots[key] = created
        return created
    }

    private func groupSlot(for groupID: String) -> GroupModifiedSlot {
        if let existing = groupSlots[groupID] { return existing }
        let created = GroupModifiedSlot((groupModifiedCounts[groupID] ?? 0) > 0)
        groupSlots[groupID] = created
        return created
    }

    private func updateConfigStorage(_ next: [String: [String]]) {
        let previous = configStorage
        configStorage = next
        var keys = Set(previous.keys)
        keys.formUnion(next.keys)
        for key in keys where previous[key] != next[key] {
            let newValue = next[key]
            let wasSet = previous[key] != nil
            let nowSet = newValue != nil
            if let slot = slots[key] {
                slot.values = newValue
                if slot.isSet != nowSet {
                    slot.isSet = nowSet
                }
            }
            if wasSet != nowSet, let groupID = SettingsLayout.groupIDByKey[key] {
                let count = max(0, (groupModifiedCounts[groupID] ?? 0) + (nowSet ? 1 : -1))
                groupModifiedCounts[groupID] = count
                let isModified = count > 0
                if let gSlot = groupSlots[groupID], gSlot.isModified != isModified {
                    gSlot.isModified = isModified
                }
            }
        }
        undoRevision.value &+= 1
    }

    /// Explicit values set for `key` without falling back to defaults.
    func rawValues(_ key: String) -> [String] {
        slot(for: key).values ?? []
    }

    /// The values a key has: as set, else the terminal's default.
    func values(_ key: String) -> [String] {
        slot(for: key).values ?? Self.defaultValues(key)
    }

    /// The value of a single-valued key (Ghostty takes the last one).
    func value(_ key: String) -> String { values(key).last ?? "" }

    func isSet(_ key: String) -> Bool { slot(for: key).isSet }

    func isGroupModified(_ groupID: String) -> Bool {
        groupSlot(for: groupID).isModified
    }

    /// Rayon's terminal defaults where they differ from Ghostty's (font size,
    /// thickening, cursor), then Ghostty's own.
    nonisolated static func defaultValues(_ key: String) -> [String] {
        RayonTerminalConfiguration.runtimeDefaults[key] ?? SettingCatalog.shared.setting(key)?.defaultValue.values ?? []
    }

    // MARK: Changing

    /// Sets a key's values; none, or its default, removes it, so the
    /// default applies. The saved settings then hold only what differs, and
    /// a run switched off and on again from the default comes back to where
    /// it started. A color a theme sets keeps a value equal to the default,
    /// since it overrides the theme's.
    func set(_ key: String, _ values: [String]) {
        var next = config
        let isDefault = values == Self.defaultValues(key) && !TerminalThemes.colorKeys.contains(key) && key != "palette"
        next[key] = values.isEmpty || isDefault ? nil : values
        replace(with: next, run: "terminal.\(key)", name: SettingCatalog.shared.setting(key).map(SettingsLayout.title))
    }

    func set(_ key: String, _ value: String) {
        set(key, value.isEmpty ? [] : [value])
    }

    func reset(_ key: String) { set(key, []) }

    /// These keys go back to their defaults, in one change.
    func reset(_ keys: [String]) {
        var next = config
        for key in keys { next[key] = nil }
        replace(with: next)
    }

    /// Every setting goes back to its default.
    func resetAll() {
        replace(with: [:])
    }

    /// Shows `next`, with an undo step back to what was there, named after
    /// the setting changed when it is one (Edit › Undo Size). Changes to
    /// one key in a `run` (a dragged slider, a held stepper) share the
    /// run's first step.
    private func replace(with next: [String: [String]], run: String? = nil, name: String? = nil) {
        guard next != configStorage else { return }
        let previous = configStorage
        let undoManager = undoManager
        let register = {
            undoManager.beginUndoGrouping()
            undoManager.registerUndo(withTarget: self) { $0.replace(with: previous, name: name) }
            undoManager.setActionName(name ?? String(localized: "Setting Change", bundle: .module))
            undoManager.endUndoGrouping()
        }
        updateConfigStorage(next)
        if let run {
            SettingUndoRun.shared.record(run, from: previous, to: next, on: undoManager, register: register)
        } else {
            register()
        }
        scheduleApply()
    }

    /// A short pause after the last change, so dragging a slider does not
    /// reload Ghostty's configuration on every step.
    private func scheduleApply() {
        pendingApply?.cancel()
        pendingApply = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            self?.applyNow()
        }
    }

    /// Applies and saves a change still waiting out its pause: for the app
    /// to call as it quits or goes to the background.
    public func flush() {
        if pendingApply != nil { applyNow() }
        Self.ioQueue.sync {}
    }

    /// Applies what Settings shows to every terminal and saves it.
    @discardableResult
    func applyNow() -> Bool {
        pendingApply?.cancel()
        pendingApply = nil
        do {
            do {
                try checkNewFontFeatures(configStorage)
                try commit(configStorage)
                return true
            } catch is ConfigError {
                issue = try commitWhatIsAccepted()
            }
        } catch {
            issue = error.localizedDescription
        }
        return false
    }

    /// Commits the changes but the values Ghostty refuses, so a bad one does
    /// not keep the others from being saved, in a list neither; what to say
    /// about it.
    private func commitWhatIsAccepted() throws -> String {
        var accepted = applied
        var refusals: [String] = []
        for key in Set(configStorage.keys).union(applied.keys).sorted() where configStorage[key] != applied[key] {
            var next = accepted
            next[key] = configStorage[key]
            if refusal(in: next, of: key) == nil {
                accepted = next
                continue
            }
            var taken: [String] = []
            for value in configStorage[key] ?? [] {
                next[key] = taken + [value]
                if let refusal = refusal(in: next, of: key) {
                    refusals.append(refusal)
                } else {
                    taken.append(value)
                }
            }
            if !taken.isEmpty { accepted[key] = taken }
        }
        if accepted != applied { try commit(accepted) }
        return refusals.joined(separator: "\n")
    }

    /// What to say when Ghostty does not take the last value of `key`; nil
    /// when it does.
    private func refusal(in next: [String: [String]], of key: String) -> String? {
        do {
            try checkNewFontFeatures(next)
        } catch {
            return error.localizedDescription
        }
        do {
            try RayonTerminalConfiguration.apply(next)
            return nil
        } catch {
            let title = SettingCatalog.shared.setting(key).map(SettingsLayout.title) ?? key
            return String(localized: "“\(title)” does not take \(next[key]?.last ?? ""), which is not saved.", bundle: .module)
        }
    }

    /// Ghostty takes any font feature and passes over one it cannot read
    /// without a word, so a feature typed in Settings is checked first. One
    /// already applied (from a backup, Ghostty's config or another device)
    /// is left for Ghostty to skip: it must not keep the rest from applying,
    /// or every later change in Settings from saving.
    private func checkNewFontFeatures(_ next: [String: [String]]) throws {
        let applied = Set(applied["font-feature"] ?? [])
        for value in next["font-feature"] ?? [] where !applied.contains(value) {
            try FontFeatureValue.validate(value)
        }
    }

    /// Validates `next` with Ghostty, applies it to every terminal and enqueues
    /// persistence on the serial background queue, then makes it the applied
    /// settings and announces it (to sync, say). Nothing changes when Ghostty
    /// rejects it or its destination directory cannot be created.
    private func commit(_ next: [String: [String]]) throws {
        let oldSize = applied["font-size"]?.last
        try RayonTerminalConfiguration.apply(next)
        let date = Date()
        do {
            try ensureSaveDirectory()
        } catch {
            try? RayonTerminalConfiguration.apply(applied)
            throw SaveError(message: String(localized: "The terminal settings were not saved: \(error.localizedDescription)", bundle: .module))
        }
        enqueueWrite(Stored(values: next, modified: date))
        applied = next
        modified = date
        issue = nil
        NotificationCenter.default.post(name: Self.didChange, object: self)
        let size = next["font-size"]?.last
        if size != oldSize, let points = (size ?? Self.defaultValues("font-size").last).flatMap(Double.init) {
            onFontSizeChange?(points)
        }
    }

    private struct SaveError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private func ensureSaveDirectory() throws {
        guard !directoryVerified else { return }
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        directoryVerified = true
    }

    private func enqueueWrite(_ stored: Stored) {
        let url = fileURL
        Self.ioQueue.async { [weak self] in
            do {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
                let data = try encoder.encode(stored)
                try data.write(to: url, options: .atomic)
            } catch {
                let description = error.localizedDescription
                DispatchQueue.main.async { [weak self] in
                    self?.issue = String(localized: "The terminal settings were not saved: \(description)", bundle: .module)
                }
            }
        }
    }

    /// Replaces every setting (a restored backup, say), once Ghostty accepts
    /// them. Keys the catalog does not have are dropped.
    public func load(_ values: [String: [String]]) throws {
        try take(values.filter { SettingCatalog.shared.setting($0.key) != nil && !$0.value.isEmpty })
    }

    /// Shows `next` and commits it, in place of any change not applied yet.
    /// What Settings shows is `next` before the change is announced, so a
    /// listener that changes the settings again builds on it. Undo forgets
    /// the changes before: undoing one would put back what `next` replaced,
    /// and sync would send that on.
    private func take(_ next: [String: [String]]) throws {
        pendingApply?.cancel()
        pendingApply = nil
        let previous = configStorage
        updateConfigStorage(next)
        do {
            try commit(next)
        } catch {
            updateConfigStorage(previous)
            throw error
        }
        undoManager.removeAllActions(withTarget: self)
        SettingUndoRun.shared.end()
        undoRevision.value &+= 1
    }

    /// What the last "Import from Ghostty…" found, until it is shown.
    struct GhosttyImport {
        /// No Ghostty configuration was found.
        var found = true
        var imported = 0
        var skipped: [String] = []
    }

    var lastImport: GhosttyImport?

    #if os(macOS)
        /// Sets the options Ghostty's own configuration on this Mac sets, over
        /// these, as one change Undo takes back. Options Rayon's terminal
        /// does not use are skipped and reported.
        func importFromGhostty() {
            guard let parsed = GhosttyConfigImport.loadFiles(GhosttyConfigImport.ghosttyFiles) else {
                lastImport = GhosttyImport(found: false)
                return
            }
            replace(with: configStorage.merging(parsed.values) { $1 }, name: String(localized: "Import from Ghostty", bundle: .module))
            lastImport = GhosttyImport(imported: parsed.values.count, skipped: parsed.skipped)
        }
    #endif

    /// Changes that came from elsewhere (another device): applied at once,
    /// over what is being edited here, and not undone by Undo.
    func adopt(_ changes: [String: [String]?]) {
        // Without a value Ghostty refused, which Settings still shows.
        if pendingApply != nil { applyNow() }
        var next = applied
        for (key, values) in changes { next[key] = values.flatMap { $0.isEmpty ? nil : $0 } }
        guard next != applied else { return }
        do {
            try take(next)
        } catch {
            issue = error.localizedDescription
        }
    }
}

#if DEBUG
    /// For the app's Settings benchmark: an edit as a control would make it.
    @MainActor
    public enum ConfigBenchmark {
        public static func edit(_ key: String, _ value: String?) {
            if let value { TerminalSettings.shared.set(key, value) } else { TerminalSettings.shared.reset(key) }
        }

        public static func value(_ key: String) -> String? {
            TerminalSettings.shared.isSet(key) ? TerminalSettings.shared.value(key) : nil
        }
    }
#endif
