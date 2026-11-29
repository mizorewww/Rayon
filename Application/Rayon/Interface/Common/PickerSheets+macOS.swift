//
//  PickerSheets+macOS.swift
//  Rayon
//
//  The picker of a UU Remote device's detached terminal sessions, and the
//  terminal or server a split joins.
//

#if os(macOS)
    import RayonDesign
    import RayonModule
    import SwiftUI

    /// A UU Remote device keeps its terminal sessions after their tab is gone
    /// (closed, Rayon quit, or the connection dropped): one of them, or a new
    /// one. Ending a session is done here and nowhere else.
    struct UURemoteSessionPickerSheet: View {
        typealias Choice = UURemoteSessionChoice

        let machine: RDMachine
        /// nil when cancelled.
        let onComplete: (Choice?) -> Void

        @StateObject private var list: UURemoteSessionList
        @State private var ending: UUTerminalSession?

        init(machine: RDMachine, onComplete: @escaping (Choice?) -> Void) {
            self.machine = machine
            self.onComplete = onComplete
            _list = StateObject(wrappedValue: UURemoteSessionList(machine: machine))
        }

        var body: some View {
            content
                .clipShape(RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                        .strokeBorder(Color.rxHairline, lineWidth: 1)
                )
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { onComplete(nil) }
                    }
                    ToolbarItemGroup(placement: .automatic) {
                        Button("End Session…", role: .destructive) {
                            ending = list.sessions.first { $0.id == list.selection }
                        }
                        .disabled(list.selection == nil)
                        Button("New Session") { onComplete(.new) }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Resume") {
                            if let selection = list.selection { onComplete(.resume(selection)) }
                        }
                        .disabled(list.selection == nil)
                    }
                }
                .modalSheet(
                    "Terminal on \(machine.name)",
                    subtitle: String(localized: "A session keeps running on the device after its tab closes, until you end it here. Resume one, or start a new one."),
                    width: 520,
                    height: 380
                )
                .task { await load() }
                .alert(
                    "End \(ending?.name ?? "the session")?",
                    isPresented: Binding(get: { ending != nil }, set: { if !$0 { ending = nil } }),
                    presenting: ending
                ) { session in
                    Button("End Session", role: .destructive) { Task { await end(session) } }
                    Button("Cancel", role: .cancel) {}
                } message: { _ in
                    Text("Its shell, and whatever runs in it, stops on \(machine.name).")
                }
        }

        @ViewBuilder private var content: some View {
            switch list.phase {
            case .loading:
                VStack(spacing: RX.Space.s2) {
                    ProgressView().controlSize(.small)
                    Text(list.status.isEmpty ? "Connecting to \(machine.name)…" : "\(list.status)")
                        .font(.rxCaption)
                        .foregroundStyle(.rxInkSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case let .failed(reason):
                ContentUnavailableView {
                    Label("Sessions could not be listed", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(reason)
                } actions: {
                    Button("Try Again") { Task { await load() } }
                        .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .loaded:
                List(list.sessions, selection: $list.selection) { session in
                    HStack(spacing: RX.Space.s3) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(session.name)
                                .font(.rxBody)
                            Text("Last used \(UURemoteSessionList.relative(session.lastActive)) · started \(session.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.rxCaption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !session.isDetached {
                            RXTag("Attached")
                        }
                        if !session.shell.isEmpty {
                            RXTag("\(session.shell)")
                        }
                    }
                    .tag(UUTerminalSession.ID?.some(session.id))
                    .contextMenu {
                        Button("Resume") { onComplete(.resume(session.id)) }
                        Button("End Session…", role: .destructive) { ending = session }
                    }
                }
                .contextMenu(forSelectionType: UUTerminalSession.ID.self) { _ in
                } primaryAction: { chosen in
                    if let id = chosen.first { onComplete(.resume(id)) }
                }
            }
        }

        private func load() async {
            if await !list.load() { onComplete(.new) }
        }

        private func end(_ session: UUTerminalSession) async {
            if await !list.end(session) { onComplete(.new) }
        }
    }

    /// What joins the split in front, from "Split with Server…": a terminal
    /// already open, on any server, or a new one to a saved server or the
    /// local shell.
    struct SplitWithServerSheet: View {
        enum Choice: Hashable {
            case tab(TerminalContext.ID)
            case server(RDMachine.ID)
            case local
        }

        let current: TerminalContext
        /// nil when cancelled.
        let onComplete: (Choice?) -> Void

        @EnvironmentObject var store: RayonStore
        @AppSetting(AppSettings.serverRedaction) private var redaction
        @ObservedObject private var terminals = TerminalManager.shared
        @ObservedObject private var uuAccount = UURemoteAccount.shared
        @State private var selection: Choice?
        @State private var searchText = ""

        private var openTabs: [TerminalContext] {
            let all = terminals.splitCandidates(for: current)
            guard !searchText.isEmpty else { return all }
            let key = searchText.lowercased()
            return all.filter {
                $0.displayName.lowercased().contains(key) || $0.navigationSubtitle.lowercased().contains(key)
            }
        }

        private var machines: [RDMachine] {
            let all = store.machines.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            guard !searchText.isEmpty else { return all }
            return all.filter { $0.isQualifiedForSearch(text: searchText) }
        }

        private var showsLocal: Bool {
            searchText.isEmpty || "local terminal".contains(searchText.lowercased())
        }

        var body: some View {
            VStack(alignment: .leading, spacing: RX.Space.s3) {
                TextField("Search terminals and servers", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                List(selection: $selection) {
                    if !openTabs.isEmpty {
                        Section(LocalizedStringResource("Open Terminals (section)", defaultValue: "Open Terminals", comment: "Header over the terminal tabs already open")) {
                            ForEach(openTabs) { tab in
                                rowLabel(
                                    title: tab.displayName,
                                    detail: tab.navigationSubtitle,
                                    redactTitle: tab.remoteType == .machine && redaction == .all,
                                    systemImage: tab.closed ? "bolt.slash" : "terminal"
                                )
                                .tag(Choice.tab(tab.id))
                            }
                        }
                    }
                    Section("New Terminal") {
                        ForEach(machines) { machine in
                            serverRow(machine)
                        }
                        if showsLocal {
                            rowLabel(
                                title: String(localized: "Local Terminal"),
                                detail: ProcessInfo.processInfo.hostName,
                                systemImage: "laptopcomputer"
                            )
                            .tag(Choice.local)
                        }
                    }
                }
                .contextMenu(forSelectionType: Choice.self) { _ in
                } primaryAction: { chosen in
                    if let first = chosen.first { onComplete(first) }
                }
                .clipShape(RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                        .strokeBorder(Color.rxHairline, lineWidth: 1)
                )
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { onComplete(nil) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Split") { onComplete(selection) }
                        .disabled(selection == nil)
                }
            }
            .modalSheet(
                "Split with Server",
                subtitle: String(localized: "Show another terminal beside this one, from any server. Three panes or more are laid out as a grid."),
                width: 520,
                height: 440
            )
        }

        @ViewBuilder
        private func serverRow(_ machine: RDMachine) -> some View {
            let online: Bool? = machine.isUURemoteDevice
                ? uuAccount.devices.first { $0.deviceID == machine.uuDeviceID }?.isOnline ?? false
                : nil
            let detail = online.map { $0 ? String(localized: "UU Remote · Online") : String(localized: "UU Remote · Offline") }
                ?? "\(machine.remoteAddress):\(machine.remotePort)"
            let label = rowLabel(
                title: machine.name,
                detail: detail,
                redactTitle: redaction == .all,
                redactDetail: online == nil && redaction != .none,
                systemImage: "server.rack"
            )
            if online == false {
                label
                    .opacity(0.5)
                    .selectionDisabled()
            } else {
                label
                    .tag(Choice.server(machine.id))
            }
        }

        private func rowLabel(
            title: String,
            detail: String,
            redactTitle: Bool = false,
            redactDetail: Bool = false,
            systemImage: String
        ) -> some View {
            Label {
                VStack(alignment: .leading, spacing: 1) {
                    RedactableText(title, redacted: redactTitle)
                        .font(.rxBody)
                    if !detail.isEmpty {
                        RedactableText(detail, redacted: redactDetail)
                            .font(.rxCaption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            } icon: {
                Image(systemName: systemImage)
            }
        }
    }

#endif
