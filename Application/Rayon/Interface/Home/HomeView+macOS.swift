//
//  HomeView+macOS.swift
//  Rayon
//
//  The start page: the app icon and Quick Connect (the typed command read back
//  as user, host and port) over a soft glow with drifting dots, the terminals
//  that need attention, the saved servers, and the version.
//

#if os(macOS)
    import MachineStatusView
    import RayonModule
    import SwiftUI

    struct HomeView: View {
        var body: some View {
            GeometryReader { proxy in
                if proxy.size.width > 0 {
                    ScrollView {
                        VStack(spacing: RX.Space.s6) {
                            VStack(spacing: RX.Space.s3) {
                                QuickConnectHero()
                                TelemetryNoticeCard()
                            }
                            AttentionSection()
                                .frame(maxWidth: .infinity, alignment: .leading)
                            HomeServers(width: proxy.size.width - RX.Space.s6 * 2)
                            Spacer(minLength: 0)
                            Text(RXAppVersion.text)
                                .font(.rxHelp)
                                .foregroundStyle(.rxInkTertiary)
                                .textSelection(.enabled)
                        }
                        .padding(.horizontal, RX.Space.s6)
                        .padding(.vertical, RX.Space.s4)
                        .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                    }
                    .scrollContentBackground(.hidden)
                    .scrollBounceBehavior(.basedOnSize)
                }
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
        @AppSetting(AppSettings.shortcuts) private var shortcuts
        @State private var command = ""
        @State private var suggestion: String?
        @AppSetting(AppSettings.serverRedaction) private var redaction
        @State private var snapshotBox = PageSnapshotBox<Snapshot>()
        @FocusState private var focused: Bool

        private struct Snapshot {
            let savedServer: RDMachine?
            let hasAutoAuthIdentity: Bool
            let recentCommands: [SSHCommandReader]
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
            let snapshot = snapshotBox.snapshot(isVisible: isPageVisible) {
                Snapshot(
                    savedServer: resolveSavedServer(for: parsed),
                    hasAutoAuthIdentity: !store.identitiesForAutoAuth.isEmpty,
                    recentCommands: store.recentRecord.compactMap { record in
                        if case let .command(command) = record { command } else { nil }
                    }
                )
            }
            let savedServer = snapshot.savedServer
            let canConnect = parsed != nil || savedServer != nil
            VStack(spacing: RX.Space.s2) {
                RXAppIcon(size: 72)
                    .padding(.bottom, RX.Space.s1)

                field(canConnect: canConnect)
                    .frame(maxWidth: 560)

                // One row of a fixed height, so that nothing below moves while
                // typing: the controls at rest, what was typed read back after.
                ZStack {
                    if let parsed {
                        HStack(spacing: RX.Space.s4) {
                            ParsedCommand(command: parsed)
                            recordToggle
                        }
                    } else if let savedServer {
                        SavedServerTarget(machine: savedServer)
                    } else if !"ssh ".hasPrefix(command.lowercased()) {
                        Text("Type user@host, user@host:port, a saved server's name or a full ssh command.")
                            .font(.rxHelp)
                            .foregroundStyle(.rxInkSecondary)
                    } else {
                        HStack(spacing: RX.Space.s4) {
                            recordToggle
                            localTerminalButton
                        }
                    }
                }
                .transition(.opacity)
                .frame(height: 28)
                .animation(.rxQuick, value: parsed)
                .animation(.rxQuick, value: savedServer?.id)
                .animation(.rxQuick, value: "ssh ".hasPrefix(command.lowercased()))

                if !snapshot.hasAutoAuthIdentity {
                    HStack(spacing: RX.Space.s2) {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(.rxWarning)
                        Text("Quick Connect signs in with identities set to “Authenticate automatically”. You have none yet.")
                            .foregroundStyle(.rxInkSecondary)
                        Button("Open Identities") { AppRouter.shared.route = .identities }
                            .controlSize(.small)
                    }
                    .font(.rxHelp)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 560)
                }

                if remembersRecent, !snapshot.recentCommands.isEmpty {
                    RXFlowLayout(spacing: RX.Space.s2, alignment: .center) {
                        ForEach(snapshot.recentCommands, id: \.command) { command in
                            RecentChip(command: command)
                        }
                    }
                    .frame(maxWidth: 640)
                    .padding(.top, RX.Space.s1)
                }
            }
            .frame(maxWidth: .infinity)
            .task(id: isPageVisible) {
                // The deck uncovers the page after the update this starts in;
                // until then nothing in it can have the keyboard.
                await Task.yield()
                focused = isPageVisible
            }
        }

        private func field(canConnect: Bool) -> some View {
            HStack(spacing: RX.Space.s3) {
                Image(systemName: "terminal")
                    .font(.title3)
                    .foregroundStyle(.rxInkSecondary)
                    .accessibilityHidden(true)
                TextField("user@host:22", text: $command)
                    .textFieldStyle(.plain)
                    .font(.title3.monospaced())
                    .disableAutocorrection(true)
                    .focused($focused)
                    .onSubmit(connect)
                    .onChange(of: command) { newValue in
                        if newValue.hasPrefix("ssh ssh ") { command.removeFirst("ssh ".count) }
                        refreshSuggestion()
                    }
                    .accessibilityLabel("Quick Connect")
                    // What is typed stays in sight beside the suggestion, a
                    // whole command too: each letter is nine points wide.
                    .frame(minWidth: min(270, CGFloat(command.count + 2) * 9))
                if let suggestion {
                    suggestionButton(suggestion)
                        .layoutPriority(1)
                        .transition(.opacity)
                }
                Button(action: connect) {
                    Image(systemName: "arrow.right")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(canConnect ? Color.white : Color.rxInkTertiary)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(canConnect ? Color.rxAccent : Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .disabled(!canConnect)
                .animation(.rxQuick, value: canConnect)
                .help("Connect (↩)")
                .accessibilityLabel("Connect")
            }
            .animation(.rxQuick, value: suggestion)
            .padding(.leading, RX.Space.s4)
            .padding(.trailing, RX.Space.s2)
            .frame(height: 48)
            .background {
                Capsule()
                    .fill(Color.rxSurface)
                    .shadow(color: .black.opacity(focused ? 0.14 : 0.07), radius: focused ? 16 : 12, y: 4)
                    .overlay(Capsule().strokeBorder(focused ? Color.rxAccent.opacity(0.55) : Color.rxHairline, lineWidth: focused ? 1.5 : 0.75))
                    .animation(.rxQuick, value: focused)
            }
        }

        private func suggestionButton(_ suggestion: String) -> some View {
            let shown = redaction == .none ? suggestion : command + RDMachine.hiddenName
            return Button {
                command = suggestion
                connect()
            } label: {
                HStack(spacing: 6) {
                    ViewThatFits(in: .horizontal) {
                        Text("Did you mean “\(shown)”?")
                        Text(shown)
                            .truncationMode(.middle)
                    }
                    .lineLimit(1)
                    KeyHint("⌘↩")
                }
                .font(.rxHelp)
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
        }

        private var recordToggle: some View {
            Toggle("Record Command", isOn: $remembersCommands)
                .toggleStyle(.checkbox)
                .disabled(!remembersRecent)
                .help(remembersRecent
                    ? "Keep the commands typed here under Recent"
                    : "Turn on “Remember recent servers” in Settings to keep commands")
                .fixedSize()
        }

        private var localTerminalButton: some View {
            Button {
                AppRouter.shared.openLocalTerminal()
            } label: {
                HStack(spacing: 6) {
                    Text("Open Local Terminal")
                    if let keys = shortcuts[.newLocalTerminal] { KeyHint(keys.text) }
                }
                .foregroundStyle(.rxInk)
                .padding(.leading, 12)
                .padding(.trailing, 6)
                .frame(height: 28)
                .background(Capsule().fill(Color.primary.opacity(0.08)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(.newLocalTerminal)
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
        @AppSetting(AppSettings.serverRedaction) private var redaction

        var body: some View {
            let hidesAddress = redaction != .none
            HStack(spacing: RX.Space.s2) {
                QuickConnectToken(title: "Server", value: machine.name, isHidden: redaction == .all, systemImage: "server.rack", tint: .rxAccent)
                let username = machine.sshLoginUsername(identity: store.associatedIdentity(for: machine))
                if !username.isEmpty {
                    QuickConnectToken(title: "User", value: username, isHidden: hidesAddress, systemImage: "person", tint: .rxAccent)
                }
                QuickConnectToken(title: "Host", value: machine.remoteAddress, isHidden: hidesAddress, systemImage: "network", tint: .rxSeries2)
                QuickConnectToken(title: "Port", value: machine.remotePort, systemImage: "number", tint: .rxInkSecondary)
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// One part of what Return connects to: a caps title and its value.
    private struct QuickConnectToken: View {
        let title: LocalizedStringResource
        let value: String
        /// Not while it is being typed, only for what Rayon knows of it.
        var isHidden = false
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
                RedactableText(value, redacted: isHidden)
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

    /// A command typed before; one click connects.
    private struct RecentChip: View {
        let command: SSHCommandReader
        @State private var isHovered = false
        @AppSetting(AppSettings.serverRedaction) private var redaction

        var body: some View {
            Button { AppRouter.shared.openTerminal(command: command) } label: {
                RedactableText(command.title, redacted: redaction != .none)
                    .font(.rxCode)
                    .foregroundStyle(.rxInk)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 12)
                    .frame(height: 24)
                    .background(
                        Capsule()
                            .fill(Color.primary.opacity(isHovered ? 0.12 : 0.07))
                            .animation(.rxQuick, value: isHovered)
                    )
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
            .help("Connect again")
            .contextMenu {
                Button("Copy Command") { Pasteboard.copy(command.command) }
                Divider()
                Button("Remove from Recent", role: .destructive) {
                    RayonStore.shared.recentRecord.removeAll { $0 == .command(command: command) }
                }
            }
        }
    }
#endif
