//
//  PortForwardView+macOS.swift
//  Rayon
//
//  Forwards in a native Table: orientation, bind, through server, target,
//  status and an on/off switch. The first four sort; several forwards can be
//  chosen to start, stop or delete together.
//

#if os(macOS)
    import RayonModule
    import SwiftUI

    struct PortForwardView: View {
        private var store: RayonStore { .shared }
        @AppSetting(AppSettings.serverRedaction) private var redaction
        @ObservedObject var backend = PortForwardBackend.shared

        @State private var searchText = ""
        @State private var selection = Set<RDPortForward.ID>()
        /// Empty keeps the order the forwards were made in.
        @State private var sortOrder: [KeyPathComparator<RDPortForward>] = []
        @State private var editor: EditorTarget?

        struct EditorTarget: Identifiable {
            let id = UUID()
            let forward: RDPortForward.ID?
        }

        var filtered: [RDPortForward] {
            let summaries = store.machineSummaries
            let all = store.portForwards.sorted(using: sortOrder)
            guard !searchText.isEmpty else { return all }
            let key = searchText.lowercased()
            return all.filter {
                $0.targetHost.lowercased().contains(key)
                    || String($0.targetPort).contains(key)
                    || String($0.bindPort).contains(key)
                    || ($0.usingMachine.flatMap { summaries[$0]?.name } ?? "").lowercased().contains(key)
            }
        }

        var body: some View {
            PageScaffold(
                scrolls: false,
                search: $searchText,
                searchPrompt: "Search forwards",
                primary: ToolbarAction("New Port Forward", systemImage: "plus", primary: true) {
                    editor = EditorTarget(forward: nil)
                }
            ) {
            } trailing: {
                ToolbarAction("Stop All", systemImage: "stop.circle") {
                    for context in backend.container {
                        backend.endSession(withPortForwardID: context.info.id)
                    }
                }
                .disabled(backend.container.isEmpty)
            } header: {
                PageTitle("Port Forward")
            } content: {
                if store.portForwards.isEmpty {
                    ContentUnavailableView {
                        Label("No port forwards", systemImage: "arrow.right")
                    } actions: {
                        Button("New Port Forward") {
                            editor = EditorTarget(forward: nil)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity)
                    .rxCard()
                } else if filtered.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                        .frame(maxWidth: .infinity)
                        .rxCard()
                } else {
                    table
                }
            }
            .sheet(item: $editor) { target in
                PortForwardEditor(forward: target.forward) { editor = nil }
            }
            // Edit › Delete… (⌘⌫) deletes the chosen forwards.
            .focusedSceneValue(\.deleteSelection, selection.isEmpty ? nil : { [selection] in PortForwardActions.delete(Array(selection)) })
        }

        var table: some View {
            Table(filtered, selection: $selection, sortOrder: $sortOrder) {
                TableColumn("Orientation", value: \.forwardOrientation.label, comparator: .localizedStandard) { forward in
                    RXTag("\(forward.forwardOrientation.label)")
                }
                .width(min: 84, ideal: 104, max: 130)
                TableColumn("Bind", value: \.bindPort) { forward in
                    Text(verbatim: ":\(forward.bindPort)")
                        .font(.rxCode)
                        .lineLimit(1)
                }
                .width(min: 52, ideal: 64, max: 90)
                TableColumn("Through", value: \.machineName, comparator: .localizedStandard) { forward in
                    let name = forward.usingMachine.flatMap { store.machineSummary(for: $0)?.name }
                    RedactableText(name ?? String(localized: "No server"), redacted: redaction == .all)
                        .foregroundStyle(name == nil ? Color.rxInkSecondary : Color.rxInk)
                        .lineLimit(1)
                }
                .width(min: 84, ideal: 120)
                TableColumn("Target", value: \.targetLabel, comparator: .localizedStandard) { forward in
                    Text(verbatim: forward.targetLabel)
                        .font(.rxCode)
                        .foregroundStyle(forward.forwardOrientation == .dynamicSOCKS ? Color.rxInkSecondary : Color.rxInk)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .width(min: 100, ideal: 150)
                TableColumn("Status") { forward in
                    let status = presentation(forward)
                    Label {
                        Text(status.text)
                            .lineLimit(1)
                            .foregroundStyle(status.status == .danger ? Color.rxDanger : Color.rxInkSecondary)
                    } icon: {
                        StatusDot(status.status, size: .small)
                    }
                }
                .width(min: 80, ideal: 100, max: 140)
                TableColumn("Running") { forward in
                    runningToggle(forward)
                }
                .width(min: 68, ideal: 76, max: 96)
            }
            .rxTableCard()
            .contextMenu(forSelectionType: RDPortForward.ID.self) { chosen in
                let forwards = filtered.filter { chosen.contains($0.id) }
                if forwards.count == 1 { menu(for: forwards[0]) } else if !forwards.isEmpty { menu(for: forwards) }
            } primaryAction: { chosen in
                if chosen.count == 1, let id = chosen.first, !backend.sessionExists(withPortForwardID: id) {
                    editor = EditorTarget(forward: id)
                }
            }
        }

        func presentation(_ forward: RDPortForward) -> PortForwardPresentation {
            PortForwardPresentation(state: backend.lastStatus[forward.id], running: backend.sessionExists(withPortForwardID: forward.id))
        }

        func runningToggle(_ forward: RDPortForward) -> some View {
            let running = backend.sessionExists(withPortForwardID: forward.id)
            // Named for what it does: VoiceOver reads its state as on or off.
            return Toggle("Run", isOn: Binding(get: { running }, set: { on in
                if on {
                    backend.createSession(withPortForwardID: forward.id)
                } else {
                    backend.endSession(withPortForwardID: forward.id)
                }
            }))
            .labelsHidden()
            .rxSwitchToggle()
            .controlSize(.small)
            .tint(.rxAccent)
            .disabled(!forward.isValid())
            .help(forward.isValid() ? (running ? "Stop" : "Start") : "Incomplete")
        }

        /// Start and Stop for several forwards, each where it applies.
        @ViewBuilder func menu(for forwards: [RDPortForward]) -> some View {
            let stopped = forwards.filter { $0.isValid() && !backend.sessionExists(withPortForwardID: $0.id) }
            let running = forwards.filter { backend.sessionExists(withPortForwardID: $0.id) }
            Button("Start") {
                for forward in stopped { backend.createSession(withPortForwardID: forward.id) }
            }
            .disabled(stopped.isEmpty)
            Button("Stop") {
                for forward in running { backend.endSession(withPortForwardID: forward.id) }
            }
            .disabled(running.isEmpty)
            Divider()
            Button("Delete…", role: .destructive) { PortForwardActions.delete(forwards.map(\.id)) }
        }

        @ViewBuilder func menu(for forward: RDPortForward) -> some View {
            Button("Edit…") { editor = EditorTarget(forward: forward.id) }
                .disabled(backend.sessionExists(withPortForwardID: forward.id))
            Button("Duplicate") { PortForwardActions.duplicate(forward.id) }
            Button("Copy SSH Command") { Pasteboard.copy(forward.getCommand() ?? "") }
                .disabled(forward.getCommand() == nil)
            Divider()
            Button("Delete…", role: .destructive) { PortForwardActions.delete([forward.id]) }
        }
    }

    private extension RDPortForward {
        /// The server's name, for sorting by the Through column.
        var machineName: String { getMachineName() ?? "" }
    }

    @MainActor
    enum PortForwardActions {
        static func duplicate(_ id: RDPortForward.ID) {
            guard var copy = RayonStore.shared.portForward(id) else { return }
            copy.id = UUID()
            RayonStore.shared.save(copy)
        }

        static func delete(_ ids: [RDPortForward.ID]) {
            let forwards = ids.compactMap { RayonStore.shared.portForward($0) }
            guard let first = forwards.first else { return }
            Indicator.confirm(
                message: forwards.count == 1 ? "Delete the forward on port \(first.bindPort)?" : "Delete \(forwards.count) forwards?",
                confirmTitle: "Delete",
                destructive: true
            ) { confirmed in
                guard confirmed else { return }
                for forward in forwards { PortForwardBackend.shared.endSession(withPortForwardID: forward.id) }
                RayonStore.shared.deletePortForwards(forwards.map(\.id))
            }
        }
    }

#endif
