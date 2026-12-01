//
//  TelemetryReport+Usage.swift
//  Telemetry
//
//  Level 2: one day's feature counts, how the connections the person opened
//  ended, the state of a few settings, and MetricKit's figures for a day.
//

import Foundation

public extension TelemetryReport {
    struct Usage: Codable, Equatable, Sendable {
        public var counts: [Feature: CountBucket]
        public var portForwardsStarted: [PortForwardKind: CountBucket]
        /// Connections the person opened, by transport and how they ended.
        /// Reconnects nobody asked for and the menu bar's monitor are left out.
        public var connections: [Transport: [ConnectionOutcome: CountBucket]]
        public var authMethodUsed: [AuthMethod: Bool]
        public var keyTypes: [KeyType: Bool]
        public var savedHosts: [Transport: CountBucket]
        /// Servers shown in the Mac menu bar.
        public var menuBarServers: CountBucket
        public var identities: CountBucket
        public var iCloudSyncEnabled: Bool
        public var customTheme: Bool
        public var redactionMode: RedactionMode
        /// Days the app was used in the last 28, from a set that stays on the device.
        public var activeDaysLast28: CountBucket
        /// Whether today is the device's first engaged day (a feature used or a
        /// port forward started) of the week, of the month, or ever. The server
        /// adds them up into weekly, monthly and new devices without linking days.
        public var firstDayOfWeek: Bool
        public var firstDayOfMonth: Bool
        public var firstDayEver: Bool
        /// How long sign-ins took.
        public var connectLatency: [LatencyBucket: CountBucket]
        /// The last day's MetricKit metrics, when one arrived that day.
        public var metrics: Metrics?
    }

    enum Feature: String, Codable, CaseIterable, CodingKeyRepresentable, Sendable {
        case terminalSessionsOpened, sftpBrowsed, fileTransfers, editorOpened
        case monitorOpened, vncSessions, uuRemoteSessions, snippetsRun
    }

    enum PortForwardKind: String, Codable, CaseIterable, CodingKeyRepresentable, Sendable {
        case local, remote, dynamic
    }

    /// How a server is reached.
    enum Transport: String, Codable, CaseIterable, CodingKeyRepresentable, Sendable {
        case direct, proxyJump, cloudflareAccess, uuRemote
    }

    enum ConnectionOutcome: String, Codable, CaseIterable, CodingKeyRepresentable, Sendable {
        case success
        case authFailed, noCredentials
        case timeout, refused, dnsFailed, closed
        case hostKeyMismatch, hostKeyDeclined
        case negotiationFailed, tunnelFailed
        case other
    }

    enum AuthMethod: String, Codable, CaseIterable, CodingKeyRepresentable, Sendable {
        case password, publicKey, agent, keyboardInteractive
    }

    enum KeyType: String, Codable, CaseIterable, CodingKeyRepresentable, Sendable {
        case ed25519, ecdsa, rsa
    }

    enum RedactionMode: String, Codable, CaseIterable, Sendable {
        case none, address, all
    }
}

/// What the app knows about its own state when a day's report is made.
public struct TelemetrySnapshot: Sendable {
    public var savedHosts: [TelemetryReport.Transport: Int]
    public var menuBarServers: Int
    public var identities: Int
    public var keyTypes: Set<TelemetryReport.KeyType>
    public var iCloudSyncEnabled: Bool
    public var customTheme: Bool
    public var redactionMode: TelemetryReport.RedactionMode

    public init(
        savedHosts: [TelemetryReport.Transport: Int],
        menuBarServers: Int,
        identities: Int,
        keyTypes: Set<TelemetryReport.KeyType>,
        iCloudSyncEnabled: Bool,
        customTheme: Bool,
        redactionMode: TelemetryReport.RedactionMode
    ) {
        self.savedHosts = savedHosts
        self.menuBarServers = menuBarServers
        self.identities = identities
        self.keyTypes = keyTypes
        self.iCloudSyncEnabled = iCloudSyncEnabled
        self.customTheme = customTheme
        self.redactionMode = redactionMode
    }

    public static let empty = TelemetrySnapshot(savedHosts: [:], menuBarServers: 0, identities: 0, keyTypes: [], iCloudSyncEnabled: false, customTheme: false, redactionMode: .none)
}

extension Dictionary where Value == CountBucket, Key: CaseIterable {
    /// Every case, bucketed, so the report always has the same shape.
    static func bucketed(_ counts: [Key: Int]) -> Self {
        Dictionary(uniqueKeysWithValues: Key.allCases.map { ($0, CountBucket(counts[$0] ?? 0)) })
    }
}

extension Dictionary where Value == Bool, Key: CaseIterable {
    static func flags(_ set: Set<Key>) -> Self {
        Dictionary(uniqueKeysWithValues: Key.allCases.map { ($0, set.contains($0)) })
    }
}
