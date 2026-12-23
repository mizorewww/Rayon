//
//  SettingsGroup.swift
//  Rayon
//
//  What Settings is made of: Rayon's own pages, each a form of titled
//  groups, the Mac's Shortcuts, and the terminal's categories and their
//  subpages from RayonTerminal. Search finds a Rayon group by its words.
//

import RayonModule
import RayonTerminal
import SwiftUI

enum SettingsPage: Hashable {
    case general
    /// The Mac's; the iPhone and iPad keep the appearance under General.
    case interface
    case notifications
    /// The Mac's; the iPhone and iPad have the terminal's Keyboard page.
    case shortcuts
    case connection
    case sync
    case terminal(TerminalSettingsCategory)
    /// A group of a terminal category's settings, opened from its page.
    case terminalSubpage(TerminalSettingsSubpage)
    case about

    /// What the router and preview hooks name it by.
    var id: String {
        switch self {
        case .general: "general"
        case .interface: "interface"
        case .notifications: "notifications"
        case .shortcuts: "shortcuts"
        case .connection: "connection"
        case .sync: "sync"
        case let .terminal(category): category.id
        case let .terminalSubpage(subpage): subpage.id
        case .about: "about"
        }
    }

    /// The page the sidebar shows as selected: a subpage's category.
    var sidebarPage: SettingsPage {
        if case let .terminalSubpage(subpage) = self { .terminal(subpage.category) } else { self }
    }

    init?(id: String) {
        switch id {
        case "general": self = .general
        case "interface": self = .interface
        case "notifications": self = .notifications
        #if os(macOS)
            case "shortcuts": self = .shortcuts
        #endif
        case "connection": self = .connection
        case "sync": self = .sync
        case "about": self = .about
        default:
            if let subpage = TerminalSettingsSubpage(id: id) {
                self = .terminalSubpage(subpage)
            } else if let category = TerminalSettingsCategory.all.first(where: { $0.id == id }) {
                self = .terminal(category)
            } else {
                return nil
            }
        }
    }

    var title: String {
        switch self {
        case .general: String(localized: "General")
        case .interface: String(localized: "Interface")
        case .notifications: String(localized: "Notifications")
        case .shortcuts: String(localized: "Shortcuts")
        case .connection: String(localized: "Connection")
        case .sync: String(localized: "Sync & Backup")
        case let .terminal(category): category.title
        case let .terminalSubpage(subpage): subpage.title
        case .about: String(localized: "About")
        }
    }

    var icon: String {
        switch self {
        case .general: "gearshape"
        case .interface: "macwindow.on.rectangle"
        case .notifications: "bell.badge"
        case .shortcuts: "command"
        case .connection: "network"
        case .sync: "arrow.triangle.2.circlepath.icloud"
        case let .terminal(category): category.icon
        case let .terminalSubpage(subpage): subpage.category.icon
        case .about: "info.circle"
        }
    }

    /// The color of the page's icon in the Mac's list, which tells the pages
    /// apart at a glance.
    var tint: Color {
        switch self {
        case .general, .about: .gray
        case .interface: .indigo
        case .notifications: .red
        case .shortcuts: Color(white: 0.4)
        case .connection: .blue
        case .sync: .cyan
        case let .terminalSubpage(subpage): SettingsPage.terminal(subpage.category).tint
        case let .terminal(category):
            switch category.id {
            case "text": .teal
            case "colors": .pink
            case "cursor": .orange
            case "window": .purple
            case "input": .green
            default: .gray
            }
        }
    }

    /// Whether the page shows the live terminal preview.
    var previews: Bool {
        switch self {
        case let .terminal(category): category.previews
        case let .terminalSubpage(subpage): subpage.category.previews
        default: false
        }
    }

    /// The list, by what the pages are for: the Mac tells the sections
    /// apart by the space between them alone.
    static let sections: [SettingsSection] = {
        let terminal = TerminalSettingsCategory.all.map(SettingsPage.terminal)
        #if os(macOS)
            return [
                SettingsSection(pages: [.general, .interface, .notifications, .shortcuts]),
                SettingsSection(pages: [.connection, .sync]),
                // The app's own Shortcuts has the terminal's too.
                SettingsSection(pages: terminal.filter { $0.id != SettingsPage.shortcuts.id }),
                SettingsSection(pages: [.about]),
            ]
        #else
            return [
                SettingsSection(title: "Rayon", pages: [.general, .connection, .sync]),
                SettingsSection(title: String(localized: "Terminal"), pages: terminal),
                SettingsSection(title: String(localized: "App"), pages: [.about]),
            ]
        #endif
    }()

    /// Every page, subpages after their category: what the benchmark visits.
    static var all: [SettingsPage] {
        sections.flatMap(\.pages).flatMap { page -> [SettingsPage] in
            guard case let .terminal(category) = page else { return [page] }
            return [page] + category.subpages.map(SettingsPage.terminalSubpage)
        }
    }

    /// Rayon's groups on this page; on a terminal page they come first.
    var groups: [SettingsGroup] {
        SettingsGroup.allCases.filter { $0.page == self && $0.isAvailable }
    }
}

struct SettingsSection: Identifiable {
    var title = ""
    let pages: [SettingsPage]

    /// Not its first page's id: the Mac's sidebar takes a section whose
    /// identity equals the selection for selected too, and highlighted its
    /// header together with the first row.
    var id: String {
        "section:" + (pages.first?.id ?? "")
    }
}

enum SettingsGroup: String, CaseIterable, Identifiable {
    case appearance
    case sidebar
    case panes
    case alerts
    case alertDelivery
    case language
    case sessions
    case recent
    case sync
    case data
    case ssh
    case uuRemote
    case monitor
    case terminalAccess
    case terminalClipboard
    case about
    case diagnostics
    case acknowledgements

    var id: String {
        rawValue
    }

    var page: SettingsPage {
        switch self {
        #if os(macOS)
            case .appearance: .interface
        #else
            case .appearance: .general
        #endif
        case .sidebar, .panes: .interface
        case .language, .sessions, .recent: .general
        case .sync, .data: .sync
        case .alerts, .alertDelivery: .notifications
        case .ssh, .uuRemote, .monitor: .connection
        case .terminalAccess, .terminalClipboard: SettingsPage(id: "input") ?? .general
        case .about, .diagnostics, .acknowledgements: .about
        }
    }

    var title: String {
        switch self {
        case .appearance: String(localized: "Appearance")
        case .sidebar: String(localized: "Sidebar")
        case .panes: String(localized: "Panes")
        case .alerts: String(localized: "Terminals You Are Not Looking At")
        case .alertDelivery: String(localized: "Delivery")
        case .language: String(localized: "Language")
        case .sessions: String(localized: "Sessions")
        case .recent: String(localized: "Recent")
        case .sync: String(localized: "iCloud")
        case .data: String(localized: "Backup")
        case .ssh: String(localized: "SSH")
        case .uuRemote: String(localized: "NetEase UU Remote")
        case .monitor: String(localized: "Monitor")
        case .terminalAccess: String(localized: "What Programs on a Server May Do")
        case .terminalClipboard: String(localized: "Copy and Paste")
        case .about: String(localized: "Rayon")
        case .diagnostics: String(localized: "Diagnostics & Usage")
        case .acknowledgements: String(localized: "Acknowledgements")
        }
    }

    /// The words search finds the group by, besides its page and title.
    var keywords: String {
        switch self {
        case .appearance: "appearance dark light mode theme system effects animation background home glow gradient reduce motion"
        case .sidebar: "terminal tabs sidebar strip above library list icons servers identities snippets port forwards layout"
        case .panes: "split panes inactive dim opacity focus"
        case .alerts: "notifications bell alert dock badge sound ended finished failed command message connection lost background terminal"
        case .alertDelivery: "notifications alert sound permission allow macos system settings"
        case .language: "language localization translation locale region restart english chinese japanese french spanish 简体中文 繁體中文 日本語 français español"
        case .sessions: "open sessions automatically ask before closing confirmation quit"
        case .recent: "recent servers history quick connect commands record remember"
        case .sync: "icloud sync cloud servers identities snippets port forwards terminal settings credentials devices"
        case .data: "data backup export import restore ssh config openssh archive"
        case .ssh: "ssh timeout connect wait reconnect retry automatically dropped lost host key known hosts fingerprint terminfo ghostty"
        case .uuRemote: "uu remote netease remote desktop device account qr login"
        case .monitor: "monitor refresh interval status"
        case .terminalAccess: "clipboard pasteboard read write replace share remote osc52 programs links open url browser click allow ask never security permission"
        case .terminalClipboard: "copy on select selection clipboard pasteboard automatically"
        case .about: "version build license source github issues agreement"
        case .diagnostics: "diagnostics usage telemetry analytics crash reports privacy policy data sent anonymous log container files"
        case .acknowledgements: "acknowledgements credits libraries ghostty"
        }
    }

    /// The names on the group's rows, which search finds it by in the
    /// interface's language.
    private var names: [LocalizedStringResource] {
        switch self {
        case .appearance: ["Light or dark", "Animate Home"]
        case .sidebar: ["Terminal tabs", "Library"]
        case .panes: ["Dim inactive panes"]
        case .alerts: ["Notification", "Dock badge", "Sound", "Bell", "Command finished", "Command failed", "Message from a program", "Connection lost"]
        case .alertDelivery: ["Sound", "Notifications from Rayon"]
        case .language: []
        case .sessions: ["Show a session when it connects", "Ask before closing a session"]
        case .recent: ["Remember recent servers", "Number to keep", "Include Quick Connect commands"]
        case .sync: ["Sync with iCloud", "iCloud account", "Sync now", "Servers", "Identities", "Snippets", "Port forwards", "Terminal settings", "Settings", "Data in iCloud"]
        case .data: ["Your data", "Rayon's settings", "OpenSSH config"]
        case .ssh: ["Connection timeout", "Reconnect automatically", "Stop trying after", "Install Ghostty's terminfo", "Saved host keys"]
        case .uuRemote: ["Account", "Devices"]
        case .monitor: ["Refresh"]
        case .terminalAccess: ["Replace the clipboard", "Read the clipboard", "Open links to other apps"]
        case .terminalClipboard: ["Copy on select"]
        case .about: ["Version", "Build", "Source code", "Report a problem", "Legal", "License", "Agreement…"]
        case .diagnostics:
            #if os(macOS)
                ["Privacy", "Privacy Policy…", "View What's Sent…"]
            #else
                ["Privacy", "Privacy Policy…", "View What's Sent…", "App container", "Logs"]
            #endif
        case .acknowledgements: ["Maintained by", "Originally created by", "Terminal", "Libraries"]
        }
    }

    /// Text under the group's rows.
    var footer: String? {
        #if os(macOS)
            if self == .alerts {
                return String(localized: "The sidebar always marks the terminal. Rayon hears of finished and failed commands only where the shell has Ghostty's integration.")
            }
        #else
            if self == .language {
                return String(localized: "To use another language, open Settings › Apps › Rayon › Language. The Settings app lists it once your device has more than one preferred language.")
            }
        #endif
        return nil
    }

    /// The iPhone and iPad keep the UU Remote account under More, and have no
    /// sidebar of terminals nor Dock.
    var isAvailable: Bool {
        #if os(macOS)
            true
        #else
            ![.uuRemote, .sidebar, .panes, .alerts, .alertDelivery].contains(self)
        #endif
    }

    @MainActor @ViewBuilder private var sidebarRows: some View {
        #if os(macOS)
            SidebarSettings()
        #endif
    }

    @MainActor @ViewBuilder private var panesRows: some View {
        #if os(macOS)
            PaneSettings()
        #endif
    }

    @MainActor @ViewBuilder private var alertsRows: some View {
        #if os(macOS)
            TerminalAlertSettings()
        #endif
    }

    @MainActor @ViewBuilder private var alertDeliveryRows: some View {
        #if os(macOS)
            AlertDeliverySettings()
        #endif
    }

    @MainActor @ViewBuilder private var uuRemoteRows: some View {
        #if os(macOS)
            UURemoteSettings()
        #endif
    }

    func matches(_ query: String) -> Bool {
        // The diagnostics' first row is named by the level it is set to.
        let levels = self == .diagnostics ? TelemetryLevel.allCases.map(\.title) : []
        let text = ([page.title, title, keywords] + names.map { String(localized: $0) } + levels).joined(separator: " ")
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { text.localizedStandardContains($0) }
    }

    @MainActor @ViewBuilder var rows: some View {
        switch self {
        case .appearance: AppearanceSettings()
        case .sidebar: sidebarRows
        case .panes: panesRows
        case .alerts: alertsRows
        case .alertDelivery: alertDeliveryRows
        case .language: LanguageSettings()
        case .sessions: SessionSettings()
        case .recent: RecentSettings()
        case .sync: CloudSyncSettings()
        case .data: DataSettings()
        case .ssh: SSHSettings()
        case .uuRemote: uuRemoteRows
        case .monitor: MonitorSettings()
        case .terminalAccess: TerminalAccessSettings()
        case .terminalClipboard: TerminalClipboardSettings()
        case .about: AboutSettings()
        case .diagnostics:
            DiagnosticsSettings()
            #if os(iOS)
                AppFilesSettings()
            #endif
        case .acknowledgements: AcknowledgementSettings()
        }
    }
}

/// A group as a form section; `prefix` names its page in search results.
struct SettingsGroupSection: View {
    let group: SettingsGroup
    var prefix: String?

    var body: some View {
        Section {
            group.rows
        } header: {
            Text(prefix.map { String(localized: "\($0) › \(group.title)") } ?? group.title)
        } footer: {
            if let footer = group.footer { Text(footer) }
        }
    }
}
