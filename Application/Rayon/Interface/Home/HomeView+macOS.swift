//
//  HomeView+macOS.swift
//  Rayon
//
//  Start page, laid out as the first Rayon had it: the app icon, Quick Connect
//  (the typed command read back as user, host and port) and the version, over
//  a soft glow with drifting dots. The server tiles are on Dashboard.
//

#if os(macOS)
    import MachineStatusView
    import RayonModule
    import SwiftUI

    struct HomeView: View {
        @State private var viewportHeight: CGFloat = 0

        var body: some View {
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: RX.Space.s3)
                    QuickConnectHero()
                    TelemetryNoticeCard()
                        .padding(.top, RX.Space.s4)
                    Spacer(minLength: RX.Space.s3)
                    Text(RXAppVersion.text)
                        .font(.system(.callout, design: .rounded, weight: .semibold))
                        .foregroundStyle(.rxInkTertiary)
                        .textSelection(.enabled)
                }
                .padding(.horizontal, RX.Space.s6)
                .padding(.vertical, RX.Space.s4)
                .frame(maxWidth: .infinity, minHeight: viewportHeight)
            }
            .scrollContentBackground(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                max(0, geometry.containerSize.height - geometry.contentInsets.top - geometry.contentInsets.bottom)
            } action: { _, height in
                viewportHeight = height
            }
        }
    }

    // MARK: - Quick Connect

    /// The fast way in: type `user@host` or an ssh command and press Return.
    /// Focused on open. What was typed is read back as separate User, Host and
    /// Port tokens, so it is clear what Return will connect to before pressing
    /// it. A saved server's name, alone or after "ssh ", connects to that server,
    /// the way `ssh myserver` reads a Host from ~/.ssh/config.
    struct QuickConnectHero: View {
        private var store: RayonStore { .shared }
        @Environment(\.isPageVisible) private var isPageVisible
        @AppSetting(AppSettings.remembersRecentCommands) private var remembersCommands
        @AppSetting(AppSettings.remembersRecent) private var remembersRecent
        @State private var command = ""
        @State private var suggestion: String?
        @State private var snapshotBox = PageSnapshotBox<Snapshot>()
        @FocusState private var focused: Bool

        private struct Snapshot {
            let savedServer: RDMachine?
            let hasAutoAuthIdentity: Bool
            let recentCommands: [RayonStore.RecentConnection]
        }

        var parsed: SSHCommandReader? {
            SSHCommandReader(quickConnect: command)
        }

        /// The saved server the input names, when it is not a `user@host`.
        private func resolveSavedServer(for parsed: SSHCommandReader?) -> RDMachine? {
            guard !command.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return parsed == nil ? store.machine(matchingQuickConnect: command) : nil
        }

        var body: some View {
            let parsed = parsed
            let snapshot: Snapshot = {
                if isPageVisible || snapshotBox.value == nil {
                    let fresh = Snapshot(
                        savedServer: resolveSavedServer(for: parsed),
                        hasAutoAuthIdentity: !store.identitiesForAutoAuth.isEmpty,
                        recentCommands: store.recentRecord.filter(\.isCommand)
                    )
                    snapshotBox.value = fresh
                    return fresh
                }
                return snapshotBox.value!
            }()
            let savedServer = snapshot.savedServer
            let canConnect = parsed != nil || savedServer != nil
            VStack(spacing: RX.Space.s2) {
                RXAppIcon(size: 108)
                    .padding(.bottom, 2)

                Text("Quick Connect")
                    .font(.system(.headline, design: .rounded))
                    .foregroundStyle(.rxInk)

                VStack(spacing: RX.Space.s2) {
                    HStack(spacing: RX.Space.s3) {
                        Image(systemName: "terminal")
                            .font(.title2)
                            .foregroundStyle(.rxInkSecondary)
                            .accessibilityHidden(true)
                        TextField("user@host:22", text: $command)
                            .textFieldStyle(.plain)
                            .font(.title2.monospaced())
                            .disableAutocorrection(true)
                            .focused($focused)
                            .onSubmit(connect)
                            .onChange(of: command) { newValue in
                                if newValue.hasPrefix("ssh ssh ") { command.removeFirst("ssh ".count) }
                                refreshSuggestion()
                            }
                            .accessibilityLabel("Quick Connect")
                        Button(action: connect) {
                            Image(systemName: "arrow.right")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(canConnect ? Color.white : Color.rxInkTertiary)
                                .frame(width: 38, height: 38)
                                .background(Circle().fill(canConnect ? Color.rxAccent : Color.primary.opacity(0.08)))
                        }
                        .buttonStyle(.plain)
                        .disabled(!canConnect)
                        .scaleEffect(canConnect ? 1 : 0.94)
                        .animation(.rxQuick, value: canConnect)
                        .help("Connect (↩)")
                        .accessibilityLabel("Connect")
                    }
                    .padding(.leading, RX.Space.s5)
                    .padding(.trailing, RX.Space.s2)
                    .frame(height: 56)
                    .background {
                        ZStack {
                            Capsule()
                                .fill(Color.rxSurface)
                                .shadow(color: .black.opacity(focused ? 0.14 : 0.07), radius: focused ? 16 : 12, y: 4)
                            if focused {
                                Capsule()
                                    .strokeBorder(Color.rxAccent.opacity(0.55), lineWidth: 1.5)
                            } else {
                                Capsule()
                                    .strokeBorder(
                                        LinearGradient(
                                            colors: [Color.white.opacity(0.32), Color.rxHairline],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        ),
                                        lineWidth: 0.75
                                    )
                            }
                        }
                        .animation(.rxQuick, value: focused)
                    }

                    ZStack {
                        if let suggestion {
                            Button {
                                command = suggestion
                                connect()
                            } label: {
                                HStack(spacing: 6) {
                                    Text("Did you mean “\(suggestion)”?")
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    KeyHint("⌘↩")
                                }
                                .font(.system(.footnote, design: .rounded))
                                .foregroundStyle(.rxInkSecondary)
                                .padding(.leading, 8)
                                .padding(.trailing, 4)
                                .frame(height: 24)
                                .background(RoundedRectangle(cornerRadius: RX.Radius.md, style: .continuous).fill(Color.primary.opacity(0.06)))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .keyboardShortcut(.return, modifiers: .command)
                            .help("Connect with this recent command")
                            .transition(.opacity.combined(with: .scale(scale: 0.95)))
                        }
                    }
                    .animation(.rxQuick, value: suggestion)
                }
                .frame(maxWidth: 640)

                // Fixed-height readout slot so parsed SSH pills fade and scale in/out
                // without shifting the centered hero stack vertically while typing.
                ZStack {
                    if let parsed {
                        ParsedCommand(command: parsed)
                            .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    } else if let savedServer {
                        SavedServerTarget(machine: savedServer)
                            .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    } else if !"ssh ".hasPrefix(command.lowercased()) {
                        Text("Type user@host, user@host:port, a saved server's name or a full ssh command.")
                            .font(.rxHelp)
                            .foregroundStyle(.rxInkSecondary)
                            .transition(.opacity)
                    }
                }
                .frame(minHeight: 28)
                .animation(.rxQuick, value: parsed)
                .animation(.rxQuick, value: savedServer?.id)
                .animation(.rxQuick, value: "ssh ".hasPrefix(command.lowercased()))

                Toggle("Record Command", isOn: $remembersCommands)
                    .toggleStyle(.checkbox)
                    .font(.system(.body, design: .rounded))
                    .disabled(!remembersRecent)
                    .help(remembersRecent
                        ? "Keep the commands typed here under Recent"
                        : "Turn on “Remember recent servers” in Settings to keep commands")

                if !snapshot.hasAutoAuthIdentity {
                    HStack(spacing: RX.Space.s2) {
                        Image(systemName: "exclamationmark.triangle")
                        Text("Quick Connect signs in with identities set to “Authenticate automatically”. You have none yet.")
                        Button("Open Identities") { AppRouter.shared.route = .identities }
                            .rxLinkButton()
                    }
                    .font(.rxHelp)
                    .foregroundStyle(.rxWarning)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 560)
                }

                Button {
                    AppRouter.shared.openLocalTerminal()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "laptopcomputer")
                            .font(.callout)
                        Text("Open Local Terminal")
                            .font(.callout.weight(.medium))
                        KeyHint("⌥⌘T")
                    }
                    .foregroundStyle(.rxInk)
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Open a local shell on this Mac (⌥⌘T)")
                .padding(.top, RX.Space.s2)

                if remembersRecent, !snapshot.recentCommands.isEmpty {
                    VStack(spacing: RX.Space.s2) {
                        CapsLabel("Recent")
                        RXFlowLayout(spacing: RX.Space.s2, alignment: .center) {
                            // Saved servers are on Dashboard; Recent keeps the
                            // Quick Connect commands, which have nowhere else.
                            ForEach(snapshot.recentCommands) { record in
                                RecentChip(record: record)
                            }
                        }
                    }
                    .frame(maxWidth: 560)
                    .padding(.top, RX.Space.s2)
                }
            }
            .frame(maxWidth: .infinity)
            .task { if isPageVisible { focused = true } }
            .onChange(of: isPageVisible) { _, visible in
                focused = visible
            }
        }

        func connect() {
            if let parsed {
                AppRouter.shared.openTerminal(command: parsed)
            } else if let savedServer = resolveSavedServer(for: nil) {
                ServerTool.terminal.show(savedServer.id)
            } else {
                return
            }
            command = ""
        }

        func refreshSuggestion() {
            suggestion = SSHCommandReader.suggestion(
                for: command,
                in: store.recentRecord.lazy.map(\.equivalentSSHCommand)
            )
        }
    }

    /// The parsed command as distinct tokens: who, where, which port.
    private struct ParsedCommand: View {
        let command: SSHCommandReader

        var body: some View {
            HStack(spacing: RX.Space.s2) {
                QuickConnectToken(title: "User", value: command.username, systemImage: "person", tint: .rxAccent)
                QuickConnectToken(title: "Host", value: command.remoteAddress, systemImage: "network", tint: .rxSeries2)
                QuickConnectToken(title: "Port", value: command.remotePort, systemImage: "number", tint: .rxInkSecondary)
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// The saved server a typed alias names, read back like a parsed command.
    private struct SavedServerTarget: View {
        private var store: RayonStore { .shared }
        let machine: RDMachine

        var body: some View {
            HStack(spacing: RX.Space.s2) {
                QuickConnectToken(title: "Server", value: machine.name, systemImage: "server.rack", tint: .rxAccent)
                let username = machine.sshLoginUsername(identity: store.associatedIdentity(for: machine))
                if !username.isEmpty {
                    QuickConnectToken(title: "User", value: username, systemImage: "person", tint: .rxAccent)
                }
                QuickConnectToken(title: "Host", value: machine.remoteAddress, systemImage: "network", tint: .rxSeries2)
                QuickConnectToken(title: "Port", value: machine.remotePort, systemImage: "number", tint: .rxInkSecondary)
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// One part of what Return connects to: a caps title and its value.
    private struct QuickConnectToken: View {
        let title: LocalizedStringResource
        let value: String
        let systemImage: String
        let tint: Color

        var body: some View {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .textCase(.uppercase)
                    .font(.rxCaption)
                    .tracking(rxCapsTracking)
                    .foregroundStyle(.rxInkSecondary)
                Text(value)
                    .font(.rxCode.weight(.medium))
                    .foregroundStyle(.rxInk)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(Capsule().fill(tint.opacity(0.12)))
            .overlay(Capsule().strokeBorder(tint.opacity(0.25), lineWidth: 0.5))
        }
    }

    /// A recent server or command; one click connects.
    struct RecentChip: View {
        let record: RayonStore.RecentConnection
        private var store: RayonStore { .shared }
        @AppSetting(AppSettings.serverRedaction) private var redaction
        @State private var hovered = false

        var title: String {
            switch record {
            case let .command(command):
                // Only the leading "ssh " is decoration; one inside the
                // arguments is part of the command.
                var title = command.command
                if title.hasPrefix("ssh ") { title.removeFirst("ssh ".count) }
                return title
            case let .machine(id):
                return store.machineSummary(for: id)?.name ?? String(localized: "Deleted server")
            }
        }

        var body: some View {
            Button(action: connect) {
                HStack(spacing: 6) {
                    Image(systemName: isCommand ? "terminal" : "server.rack")
                        .font(.subheadline)
                    RedactableText(title, redacted: !isCommand && redaction == .all)
                        .font(isCommand ? .rxCode : .callout)
                        .lineLimit(1)
                }
                .foregroundStyle(.rxInk)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(
                    Capsule()
                        .fill(Color.primary.opacity(hovered ? 0.12 : 0.07))
                        .animation(.rxQuick, value: hovered)
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .offset(y: hovered ? -1 : 0)
            .animation(.rxQuick, value: hovered)
            .onHover { hovered = $0 }
            .contextMenu {
                Button("Copy Command") { Pasteboard.copy(record.equivalentSSHCommand) }
                Divider()
                Button("Remove from Recent", role: .destructive) {
                    store.recentRecord.removeAll { $0.id == record.id }
                }
            }
        }

        var isCommand: Bool {
            if case .command = record { return true }
            return false
        }

        func connect() {
            switch record {
            case let .command(command): AppRouter.shared.openTerminal(command: command)
            case let .machine(machine): AppRouter.shared.openTerminal(machine: machine)
            }
        }
    }

    extension RayonStore.RecentConnection {
        /// A Quick Connect command rather than a saved server.
        var isCommand: Bool {
            if case .command = self { return true }
            return false
        }
    }

#endif
