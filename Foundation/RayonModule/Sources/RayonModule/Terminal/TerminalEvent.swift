//
//  TerminalEvent.swift
//  RayonModule
//
//  What a terminal nobody is looking at can have to say, and how the Mac
//  passes it on.
//

import Foundation

public enum TerminalEvent: String, CaseIterable, Sendable {
    /// A program rang the terminal's bell.
    case bell
    /// A command that ran for a while ended, well or with an error; known
    /// only where the shell has Ghostty's integration.
    case commandFinished
    case commandFailed
    /// A program sent a message with OSC 9 or OSC 777.
    case message
    /// Reconnecting was given up.
    case connectionLost

    /// Shorter commands end before anyone looks away.
    public static let longCommand: Duration = .seconds(10)
}

public struct TerminalAlerts: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let notification = TerminalAlerts(rawValue: 1)
    public static let dockBadge = TerminalAlerts(rawValue: 2)
    public static let sound = TerminalAlerts(rawValue: 4)
}

/// How long to keep trying to reach a server whose connection dropped.
public enum ReconnectLimit: String, Codable, CaseIterable, Sendable {
    case oneMinute
    case fiveMinutes
    case never

    public var duration: Duration? {
        switch self {
        case .oneMinute: .seconds(60)
        case .fiveMinutes: .seconds(300)
        case .never: nil
        }
    }

    public var title: String {
        switch self {
        case .oneMinute: String(localized: "1 minute", bundle: .module)
        case .fiveMinutes: String(localized: "5 minutes", bundle: .module)
        case .never: String(localized: "Never", bundle: .module)
        }
    }
}
