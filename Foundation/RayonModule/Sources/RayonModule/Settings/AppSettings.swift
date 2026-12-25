//
//  AppSettings.swift
//  RayonModule
//
//  Every setting Rayon has, by key. The terminal's own settings are not
//  here: RayonTerminal's TerminalSettings keeps them.
//

import Foundation
import RayonTerminal
import Telemetry

public enum AppSettings {
    // MARK: Appearance

    public static let appearance = SettingKey("appearance.mode", default: Appearance.system, scope: .synced)
    /// The moving background behind Quick Connect.
    public static let animatesHome = SettingKey("appearance.animatesHome", default: true, scope: .synced)

    // MARK: Interface

    /// Where the Mac lists the terminals of the host in front.
    public static let terminalTabPlacement = SettingKey("interface.terminalTabs", default: TerminalTabPlacement.sidebar, scope: .synced)
    /// The sidebar's Library as a row of icons.
    public static let libraryShowsIcons = SettingKey("interface.libraryShowsIcons", default: false, scope: .synced)
    /// How much of a split pane without the focus shows, from 0.3 to 1.
    public static let inactivePaneOpacity = SettingKey("interface.inactivePaneOpacity", default: 0.75, scope: .synced)

    // MARK: Shortcuts

    /// The menu bar's commands whose keys were changed.
    public static let shortcuts = SettingKey("shortcuts.commands", default: CommandShortcuts(), scope: .synced)

    // MARK: Notifications

    /// What the Mac does about each event in a terminal nobody is looking at.
    public static func alerts(for event: TerminalEvent) -> SettingKey<TerminalAlerts> {
        let usual: TerminalAlerts = switch event {
        case .bell, .commandFinished, .message: [.notification, .dockBadge]
        case .commandFailed, .connectionLost: [.notification, .dockBadge, .sound]
        }
        return SettingKey("alerts.\(event.rawValue)", default: usual, scope: .synced)
    }

    /// One of the system's sounds by name; empty is the Mac's own alert sound.
    public static let alertSound = SettingKey("alerts.sound", default: "", scope: .synced)

    // MARK: Sessions

    /// Switch to a session's page as soon as it connects.
    public static let showsSessionOnConnect = SettingKey("sessions.showOnConnect", default: true, scope: .synced)
    /// Ask before closing a connected session or quitting.
    public static let confirmsClosingSession = SettingKey("sessions.confirmClose", default: true, scope: .synced)

    // MARK: Recent

    public static let remembersRecent = SettingKey("recent.enabled", default: true, scope: .synced)
    public static let recentLimit = SettingKey("recent.limit", default: 8, scope: .synced)
    /// Quick Connect commands are remembered with the servers.
    public static let remembersRecentCommands = SettingKey("recent.includesCommands", default: true, scope: .synced)

    // MARK: Connection

    /// Seconds to wait for a server.
    public static let connectionTimeout = SettingKey("connection.timeout", default: 5, scope: .synced)
    /// Try a dropped connection again, and for how long.
    public static let reconnects = SettingKey("connection.reconnects", default: true, scope: .synced)
    public static let reconnectLimit = SettingKey("connection.reconnectLimit", default: ReconnectLimit.oneMinute, scope: .synced)
    public static let installsTerminfo = SettingKey("connection.installsTerminfo", default: true, scope: .synced)
    /// Seconds between two reads of an open monitor.
    public static let monitorInterval = SettingKey("monitor.interval", default: 5, scope: .synced)

    // MARK: Servers

    public static let serverRedaction = SettingKey("servers.redaction", default: RDMachine.RedactedLevel.none, scope: .synced)

    // MARK: Terminal

    /// The size a session starts at, and that ⌘+ and ⌘− change; it fits the
    /// screen, so it stays on the device.
    public static let terminalFontSize = SettingKey("terminal.fontSize", default: 14, scope: .device)
    public static let terminalCopiesOnSelect = SettingKey("terminal.copyOnSelect", default: true, scope: .synced)
    /// Whether programs on the server may read and replace the clipboard
    /// (OSC 52). It can hold passwords, so a read asks.
    public static let terminalClipboardRead = SettingKey("terminal.clipboardRead", default: TerminalAccess.ask, scope: .synced)
    public static let terminalClipboardWrite = SettingKey("terminal.clipboardWrite", default: TerminalAccess.allow, scope: .synced)
    /// Links ⌘-clicked in a terminal that no browser opens; web pages just open.
    public static let terminalOpensLinks = SettingKey("terminal.opensLinks", default: TerminalAccess.ask, scope: .synced)

    // MARK: Editor

    public static let editorWrapsLines = SettingKey("editor.wrapsLines", default: false, scope: .synced)

    // MARK: Remote desktop

    /// About the hand, not the server: one for every desktop on the device.
    public static let remoteDesktopTouchMode = SettingKey("remoteDesktop.touchMode", default: RemoteDesktopTouchMode.trackpad, scope: .device)
    /// How many times the touch gestures were explained.
    public static let remoteDesktopGestureHintsShown = SettingKey("remoteDesktop.gestureHintsShown", default: 0, scope: .deviceLocal)

    // MARK: UU Remote

    /// The UU device ids Rayon signed in as, from every device: the service
    /// lists each sign-in as a Windows host, which Rayon does not show.
    public static let uuRemoteSignIns = SettingKey("uuRemote.signIns", default: [String](), scope: .synced)
    /// UU devices whose server the person deleted. They stay on the account,
    /// which Rayon cannot remove a device from, and Rayon no longer lists them.
    public static let uuRemoteRemovedDevices = SettingKey("uuRemote.removedDevices", default: [String](), scope: .synced)

    // MARK: Menu bar

    /// The servers shown in the Mac's menu bar.
    public static let menuBarServers = SettingKey("menuBar.servers", default: [RDMachine.ID](), scope: .deviceLocal)
    public static let menuBarIcon = SettingKey("menuBar.icon", default: MenuBarIcon.cat, scope: .deviceLocal)
    /// The server's upload and download rates beside its icon.
    public static let menuBarShowsTraffic = SettingKey("menuBar.showsTraffic", default: true, scope: .deviceLocal)

    // MARK: iCloud sync

    /// Each device chooses for itself whether, and what, it syncs.
    public static let syncEnabled = SettingKey("sync.enabled", default: false, scope: .deviceLocal)
    public static let syncsServers = SettingKey("sync.servers", default: true, scope: .deviceLocal)
    public static let syncsIdentities = SettingKey("sync.identities", default: true, scope: .deviceLocal)
    public static let syncsSnippets = SettingKey("sync.snippets", default: true, scope: .deviceLocal)
    public static let syncsPortForwards = SettingKey("sync.portForwards", default: true, scope: .deviceLocal)
    public static let syncsTerminalSettings = SettingKey("sync.terminalSettings", default: true, scope: .deviceLocal)
    public static let syncsAppSettings = SettingKey("sync.appSettings", default: true, scope: .deviceLocal)

    // MARK: Diagnostics & usage

    /// The telemetry level this device chose; nil until a choice. Consent
    /// belongs to the device and the storefront it was given in.
    public static let telemetryLevel = SettingKey("telemetry.level", default: TelemetryLevel?.none, scope: .deviceLocal)
    /// The one-time notice on Home was answered.
    public static let telemetryNoticeShown = SettingKey("telemetry.noticeShown", default: false, scope: .deviceLocal)

    public static let all: [any AnySettingKey] = [
        appearance, animatesHome,
        terminalTabPlacement, libraryShowsIcons, inactivePaneOpacity,
        shortcuts,
        alertSound,
        showsSessionOnConnect, confirmsClosingSession,
        remembersRecent, recentLimit, remembersRecentCommands,
        connectionTimeout, reconnects, reconnectLimit, installsTerminfo, monitorInterval,
        serverRedaction,
        terminalFontSize, terminalCopiesOnSelect, terminalClipboardRead, terminalClipboardWrite, terminalOpensLinks,
        editorWrapsLines,
        remoteDesktopTouchMode, remoteDesktopGestureHintsShown,
        uuRemoteSignIns, uuRemoteRemovedDevices,
        menuBarServers, menuBarIcon, menuBarShowsTraffic,
        syncEnabled, syncsServers, syncsIdentities, syncsSnippets, syncsPortForwards, syncsTerminalSettings, syncsAppSettings,
        telemetryLevel, telemetryNoticeShown,
    ] + TerminalEvent.allCases.map(alerts(for:))

    /// Through 3.2 one switch allowed both. Off meant never, and stays so.
    public static func carryOverClipboardSharing() {
        let old = SettingKey("terminal.clipboardSharing", default: true, scope: .synced)
        guard !old.value else { return }
        terminalClipboardRead.set(.deny)
        terminalClipboardWrite.set(.deny)
        old.set(true)
    }

    /// The keys iCloud carries.
    public static let syncedKeys: Set<String> = Set(all.filter { $0.scope == .synced }.map(\.key))
}

/// Where the Mac lists the terminals of the host in front. The sidebar lists
/// every host's either way.
public enum TerminalTabPlacement: String, Codable, CaseIterable, Sendable {
    /// The sidebar alone; a strip takes over while it is hidden.
    case sidebar
    /// A strip above the terminal as well.
    case aboveTerminal

    public var title: String {
        switch self {
        case .sidebar: String(localized: "Sidebar", bundle: .module)
        case .aboveTerminal: String(localized: "Above Terminal", bundle: .module)
        }
    }
}

/// What shows a server's CPU use in the Mac's menu bar.
public enum MenuBarIcon: String, Codable, CaseIterable, Sendable {
    /// Runs faster the busier the server is.
    case cat
    /// Stands still, and fills up.
    case cpuBar

    public var title: String {
        switch self {
        case .cat: String(localized: "Running Cat", bundle: .module)
        case .cpuBar: String(localized: "CPU Bar", bundle: .module)
        }
    }
}

/// Light or dark, or as the system is.
public enum Appearance: String, Codable, CaseIterable, Sendable {
    case system
    case light
    case dark

    public var title: String {
        switch self {
        case .system: String(localized: "System", bundle: .module)
        case .light: String(localized: "Light", bundle: .module)
        case .dark: String(localized: "Dark", bundle: .module)
        }
    }
}
