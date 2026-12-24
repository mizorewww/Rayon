//
//  HomeView+iOS.swift
//  Rayon
//
//  Home, laid out as the first Rayon had it: the app icon, Quick Connect,
//  recent connections and the version, over a soft glow with drifting dots.
//  The server tiles are on Dashboard.
//

#if os(iOS)
    import MachineStatusView
    import RayonModule
    import SwiftUI

    struct HomeView: View {
        private var store: RayonStore { .shared }
        @AppSetting(AppSettings.animatesHome) private var animatesHome
        @AppSetting(AppSettings.remembersRecent) private var remembersRecent

        var body: some View {
            GeometryReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        Spacer(minLength: RX.Space.s4)
                        QuickConnectCard()
                        if remembersRecent, !store.recentRecord.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: RX.Space.s2) {
                                    ForEach(store.recentRecord) { record in
                                        RecentRow(record: record)
                                    }
                                }
                                .padding(.horizontal, RX.Space.s4)
                            }
                            .defaultScrollAnchor(.center, for: .alignment)
                            .padding(.horizontal, -RX.Space.s4)
                            .padding(.top, RX.Space.s5)
                        }
                        TelemetryNoticeCard()
                            .padding(.top, RX.Space.s5)
                        Spacer(minLength: RX.Space.s6)
                        Text(RXAppVersion.text)
                            .font(.system(.caption, design: .rounded, weight: .semibold))
                            .foregroundStyle(.rxInkTertiary)
                    }
                    .padding(RX.Space.s4)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }
                .scrollContentBackground(.hidden)
            }
            .background {
                ZStack {
                    RXBackdrop()
                    if animatesHome {
                        HomeBackdrop()
                    }
                }
                .ignoresSafeArea()
            }
            .navigationTitle("Home")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    /// Type `user@host:port` or a full ssh command and connect. Uses identities that authenticate automatically.
    /// A saved server's name, alone or after "ssh ", connects to that server.
    struct QuickConnectCard: View {
        private var store: RayonStore { .shared }
        @AppSetting(AppSettings.remembersRecentCommands) private var remembersCommands
        @AppSetting(AppSettings.remembersRecent) private var remembersRecent
        @AppSetting(AppSettings.serverRedaction) private var redaction
        @State private var command = ""
        @State private var suggestion: String?

        var parsed: SSHCommandReader? {
            SSHCommandReader(quickConnect: command)
        }

        /// The saved server the input names, when it is not a `user@host`.
        var savedServer: RDMachine? {
            parsed == nil ? store.machine(matchingQuickConnect: command) : nil
        }

        var body: some View {
            let parsed = parsed
            let savedServer = savedServer
            let canConnect = parsed != nil || savedServer != nil
            VStack(spacing: RX.Space.s3) {
                RXAppIcon(size: 112)
                    .padding(.bottom, RX.Space.s1)
                Text("Quick Connect")
                    .font(.system(.headline, design: .rounded))
                    .foregroundStyle(.rxInk)
                VStack(spacing: RX.Space.s2) {
                    HStack(spacing: RX.Space.s2) {
                        Image(systemName: "terminal")
                            .font(.body)
                            .foregroundStyle(.rxInkSecondary)
                        TextField("ssh user@host -p 22", text: $command)
                            .font(.title3.monospaced())
                            .textInputAutocapitalization(.never)
                            .disableAutocorrection(true)
                            // The one for addresses has no space bar.
                            .keyboardType(.emailAddress)
                            .submitLabel(.go)
                            .onSubmit(connect)
                            .onChange(of: command) { newValue in
                                if newValue.hasPrefix("ssh ssh ") { command.removeFirst("ssh ".count) }
                                refreshSuggestion()
                            }
                        Button(action: connect) {
                            Image(systemName: "arrow.right")
                                .font(.callout.weight(.semibold))
                                // Larger, it leaves the circle.
                                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                                .foregroundStyle(.rxOnAccent)
                                .frame(width: 40, height: 40)
                                .background(Circle().fill(Color.rxAccent))
                        }
                        .disabled(!canConnect)
                        .opacity(canConnect ? 1 : 0.35)
                        .scaleEffect(canConnect ? 1 : 0.94)
                        .animation(.rxQuick, value: canConnect)
                        .accessibilityLabel("Connect")
                    }
                    .padding(.leading, RX.Space.s4)
                    .padding(.trailing, 6)
                    .frame(height: 56)
                    .background(
                        Capsule()
                            .fill(.ultraThinMaterial)
                            .overlay(Capsule().fill(Color.rxSurface))
                            .overlay(Capsule().strokeBorder(Color.rxHairline, lineWidth: 0.75))
                            .shadow(color: .black.opacity(0.10), radius: 14, y: 6)
                    )
                    ZStack {
                        if let suggestion {
                            Button {
                                command = suggestion
                                connect()
                            } label: {
                                Text("Did you mean “\(redaction == .none ? suggestion : command + RDMachine.hiddenName)”?")
                                    .font(.system(.footnote, design: .rounded))
                                    .foregroundStyle(.rxInkSecondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .padding(.horizontal, 10)
                                    .frame(height: 28)
                                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.regularMaterial))
                            }
                            .buttonStyle(.plain)
                            .transition(.opacity.combined(with: .scale(scale: 0.95)))
                        }
                    }
                    .animation(.rxQuick, value: suggestion)
                }
                .frame(maxWidth: 480)
                ZStack {
                    if let parsed {
                        HStack(spacing: 6) {
                            QuickConnectPill(systemImage: "person", value: parsed.username, tint: .rxAccent)
                            QuickConnectPill(systemImage: "network", value: parsed.remoteAddress, tint: .rxSeries2)
                            QuickConnectPill(systemImage: "number", value: parsed.remotePort, tint: .rxInkSecondary)
                        }
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    } else if let savedServer {
                        Label {
                            RedactableText("\(savedServer.name) · \(savedServerTarget(savedServer))", redacted: redaction != .none)
                        } icon: {
                            Image(systemName: "server.rack")
                        }
                        .font(.rxCode)
                        .foregroundStyle(.rxInkSecondary)
                        .lineLimit(1)
                        .accessibilityLabel("Connects to the saved server \(savedServer.nameInSentences)")
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    }
                }
                .frame(minHeight: 28)
                .animation(.rxQuick, value: parsed)
                .animation(.rxQuick, value: savedServer?.id)
                Button {
                    remembersCommands.toggle()
                } label: {
                    Label("Record Command", systemImage: remembersCommands ? "checkmark.square.fill" : "square")
                        .font(.system(.subheadline, design: .rounded))
                        .foregroundStyle(remembersCommands ? Color.rxAccent : Color.rxInkSecondary)
                }
                .buttonStyle(.plain)
                .disabled(!remembersRecent)
                .opacity(remembersRecent ? 1 : 0.5)
                .accessibilityValue(remembersCommands ? "On" : "Off")
                // Said once a command is typed: before, it read as an error
                // on a page with nothing wrong yet.
                if store.identitiesForAutoAuth.isEmpty, !command.isEmpty {
                    Text("Quick Connect needs an identity that authenticates automatically.")
                        .font(.footnote)
                        .foregroundStyle(.rxWarning)
                        .multilineTextAlignment(.center)
                }
            }
        }

        /// Where a saved server connects: `user@host` and the port when not 22.
        func savedServerTarget(_ machine: RDMachine) -> String {
            let username = machine.sshLoginUsername(identity: store.associatedIdentity(for: machine))
            var target = username.isEmpty ? machine.remoteAddress : "\(username)@\(machine.remoteAddress)"
            if machine.remotePort != "22" { target += ":\(machine.remotePort)" }
            return target
        }

        func connect() {
            if let parsed {
                TerminalManager.shared.begin(for: parsed)
            } else if let savedServer {
                ServerActions.openTerminal(savedServer.id)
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

    private struct QuickConnectPill: View {
        let systemImage: String
        let value: String
        let tint: Color

        var body: some View {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(tint)
                Text(value)
                    .font(.rxCode.weight(.medium))
                    .foregroundStyle(.rxInk)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(Capsule().fill(tint.opacity(0.12)))
            .overlay(Capsule().strokeBorder(tint.opacity(0.25), lineWidth: 0.5))
        }
    }

    /// A recent server or command as a chip; a tap connects.
    struct RecentRow: View {
        let record: RayonStore.RecentConnection
        private var store: RayonStore { .shared }
        @AppSetting(AppSettings.serverRedaction) private var redaction

        var body: some View {
            Button(action: connect) {
                HStack(spacing: 6) {
                    switch record {
                    case let .command(command):
                        Image(systemName: "terminal")
                        RedactableText(command.title, redacted: redaction != .none)
                            .font(.rxCode)
                    case let .machine(id):
                        Image(systemName: "server.rack")
                        RedactableText(store.machineSummary(for: id)?.name ?? String(localized: "Deleted server"), redacted: redaction == .all)
                            .font(.footnote)
                    }
                }
                .lineLimit(1)
                .foregroundStyle(.rxInk)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .frame(minHeight: 32)
                .background(
                    Capsule()
                        .fill(.ultraThinMaterial)
                        .overlay(Capsule().fill(Color.rxSurface))
                        .overlay(Capsule().strokeBorder(Color.rxHairline, lineWidth: 0.5))
                )
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button("Copy Command") { Pasteboard.copy(record.equivalentSSHCommand) }
                Button("Remove from Recent", role: .destructive) {
                    store.recentRecord.removeAll { $0.id == record.id }
                }
            }
        }

        func connect() {
            switch record {
            case let .command(command): TerminalManager.shared.begin(for: command)
            case let .machine(machine): ServerActions.openTerminal(machine)
            }
        }
    }

#endif
