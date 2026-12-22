//
//  AppCommand.swift
//  RayonModule
//
//  The menu bar's commands whose keys Settings › Shortcuts can change, and
//  the keys that were changed. Menu items, tooltips and the page all ask
//  `CommandShortcuts`, so they always agree.
//

import RayonTerminal

public enum AppCommand: String, CaseIterable, Identifiable, Sendable {
    // The app
    case commandPalette
    case newSession
    case newWindow
    case newServer
    case showHome
    case showServers
    case showIdentities
    case showSnippets
    case showPortForward
    case deleteSelection
    case toggleSidebar
    case settings
    // Terminals
    case newTerminal
    case newLocalTerminal
    case openTerminals
    case closeTab
    case renameTerminal
    case muteTerminal
    case reconnectTerminal
    case previousTab
    case nextTab
    case findInTerminal
    case smallerText
    case largerText
    case actualSize
    // Panes
    case splitRight
    case splitDown
    case splitWithServer
    // Files and the editor
    case openFile
    case saveFile
    case closeFile
    case goBack
    case goForward
    case enclosingFolder
    case goToFolder
    case reload
    // The remote desktop in front
    case sendCtrlAltDelete
    case pasteToRemote
    case copyRemoteClipboard
    case toggleViewOnly
    case refreshScreen
    case reconnectDesktop
    case disconnectDesktop

    public var id: String {
        rawValue
    }

    /// Where the Shortcuts page lists it.
    public enum Group: String, CaseIterable, Identifiable, Sendable {
        case app
        case terminals
        case panes
        case files
        case remoteDesktop

        public var id: String {
            rawValue
        }

        public var commands: [AppCommand] {
            AppCommand.allCases.filter { $0.group == self }
        }
    }

    public var group: Group {
        switch self {
        case .commandPalette, .newSession, .newWindow, .newServer, .showHome, .showServers, .showIdentities, .showSnippets, .showPortForward,
             .deleteSelection, .toggleSidebar, .settings: .app
        case .newTerminal, .newLocalTerminal, .openTerminals, .closeTab, .renameTerminal, .muteTerminal, .reconnectTerminal,
             .previousTab, .nextTab, .findInTerminal, .smallerText, .largerText, .actualSize: .terminals
        case .splitRight, .splitDown, .splitWithServer: .panes
        case .openFile, .saveFile, .closeFile, .goBack, .goForward, .enclosingFolder, .goToFolder, .reload: .files
        case .sendCtrlAltDelete, .pasteToRemote, .copyRemoteClipboard, .toggleViewOnly, .refreshScreen, .reconnectDesktop,
             .disconnectDesktop: .remoteDesktop
        }
    }

    public var defaultShortcut: KeyCombination? {
        switch self {
        case .commandPalette: "super+shift+p"
        case .newSession: "super+n"
        case .newWindow: "super+ctrl+n"
        case .newServer: "super+shift+n"
        case .showHome: "super+1"
        case .showServers: "super+2"
        case .showIdentities: "super+3"
        case .showSnippets: "super+4"
        case .showPortForward: "super+5"
        case .deleteSelection: "super+backspace"
        case .toggleSidebar: "super+ctrl+s"
        case .settings: "super+,"
        case .newTerminal: "super+t"
        case .newLocalTerminal: "super+alt+t"
        case .openTerminals: "super+shift+t"
        case .closeTab: "super+w"
        case .previousTab: "super+shift+["
        case .nextTab: "super+shift+]"
        case .findInTerminal: "super+f"
        case .smallerText: "super+-"
        case .largerText: "super++"
        case .actualSize: "super+0"
        case .splitRight: "super+d"
        case .splitDown: "super+shift+d"
        case .splitWithServer: "super+alt+d"
        case .openFile: "super+o"
        case .saveFile: "super+s"
        case .goBack: "super+["
        case .goForward: "super+]"
        case .enclosingFolder: "super+arrow_up"
        case .goToFolder: "super+shift+g"
        case .reload: "super+r"
        case .pasteToRemote: "super+shift+v"
        case .refreshScreen: "super+r"
        case .reconnectDesktop: "super+shift+r"
        case .renameTerminal, .muteTerminal, .reconnectTerminal, .closeFile, .sendCtrlAltDelete, .copyRemoteClipboard,
             .toggleViewOnly, .disconnectDesktop: nil
        }
    }

    /// The kinds of page in front of which it works. Two commands of
    /// different pages share keys without getting in each other's way, as
    /// ⌘R reloads a folder and refreshes a screen.
    public struct Pages: OptionSet, Sendable {
        public let rawValue: Int

        public init(rawValue: Int) {
            self.rawValue = rawValue
        }

        public static let places = Pages(rawValue: 1)
        public static let terminal = Pages(rawValue: 2)
        public static let files = Pages(rawValue: 4)
        public static let editor = Pages(rawValue: 8)
        public static let desktop = Pages(rawValue: 16)
        public static let every: Pages = [.places, .terminal, .files, .editor, .desktop]
    }

    public var pages: Pages {
        switch self {
        // Once anything is open, ⌘1…⌘9 go to that, and the places give
        // theirs up.
        case .showHome, .showServers, .showIdentities, .showSnippets, .showPortForward, .deleteSelection: .places
        case .renameTerminal, .muteTerminal, .reconnectTerminal, .findInTerminal, .smallerText, .largerText, .actualSize,
             .splitRight, .splitDown, .splitWithServer: .terminal
        case .openFile, .saveFile, .closeFile: .editor
        case .goBack, .goForward, .enclosingFolder, .goToFolder, .reload: .files
        case .sendCtrlAltDelete, .pasteToRemote, .copyRemoteClipboard, .toggleViewOnly, .refreshScreen, .reconnectDesktop,
             .disconnectDesktop: .desktop
        default: .every
        }
    }
}

/// The keys of the commands that do not have their default ones. Kept as a
/// list of `command=keys`, the kind of value the settings record in iCloud
/// carries; one without keys has nothing after the "=".
public struct CommandShortcuts: Codable, Equatable, Sendable {
    /// By command id: one that only a newer Rayon has stays in here.
    private var changed: [String: KeyCombination?] = [:]

    public init() {}

    public init(from decoder: Decoder) throws {
        for entry in try decoder.singleValueContainer().decode([String].self) {
            let parts = entry.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2 else { continue }
            if parts[1].isEmpty {
                changed[parts[0]] = .some(nil)
            } else if let keys = KeyCombination(rawValue: parts[1]) {
                changed[parts[0]] = keys
            }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(changed.map { "\($0)=\($1?.rawValue ?? "")" }.sorted())
    }

    /// A command's keys; nil when it has none.
    public subscript(_ command: AppCommand) -> KeyCombination? {
        get { changed[command.id] ?? command.defaultShortcut }
        set { changed[command.id] = newValue == command.defaultShortcut ? nil : .some(newValue) }
    }

    public func isChanged(_ command: AppCommand) -> Bool {
        changed[command.id] != nil
    }

    public var isEmpty: Bool {
        changed.isEmpty
    }

    public mutating func reset(_ command: AppCommand) {
        changed[command.id] = nil
    }

    /// The other commands with the same keys on a page where both work. Two
    /// that come with the same keys are meant to have them.
    public func commands(sharingKeysWith command: AppCommand) -> [AppCommand] {
        guard let keys = self[command] else { return [] }
        return commands(using: keys, on: command.pages, includingDefaults: isChanged(command)).filter { $0 != command }
    }

    /// The commands with `keys` on any of `pages`; `includingDefaults` with
    /// those that come with them.
    public func commands(using keys: KeyCombination, on pages: AppCommand.Pages, includingDefaults: Bool) -> [AppCommand] {
        AppCommand.allCases.filter {
            self[$0] == keys && !$0.pages.isDisjoint(with: pages) && (includingDefaults || isChanged($0))
        }
    }
}
