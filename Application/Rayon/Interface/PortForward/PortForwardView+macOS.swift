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

    @MainActor
    @Observable
    final class PortForwardPageModel {
        struct EditorTarget: Identifiable {
            let id = UUID()
            let forward: RDPortForward.ID?
        }

        /// What is no longer listed must not stay selected.
        var searchText = "" {
            didSet { if searchText != oldValue { selection.removeAll() } }
        }

        var selection = Set<RDPortForward.ID>()
        var editor: EditorTarget?
    }

    struct PortForwardTrailingToolbar: View {
        @Bindable var model: PortForwardPageModel
        @ObservedObject private var backend = PortForwardBackend.shared

        var body: some View {
            HStack(spacing: 6) {
                ToolbarSearchField(text: $model.searchText, prompt: "Search forwards")
                ToolbarAction("Stop All", systemImage: "stop.circle", isEnabled: !backend.container.isEmpty) {
                    for context in backend.container {
                        backend.endSession(withPortForwardID: context.info.id)
                    }
                }
                ToolbarAction("New Port Forward", systemImage: "plus", primary: true) {
                    model.editor = .init(forward: nil)
                }
            }
        }
    }

    struct PortForwardRouteChrome: View {
        @Bindable var model: PortForwardPageModel

        var body: some View {
            Color.clear
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .sheet(item: $model.editor) { target in
                    PortForwardEditor(forward: target.forward) { model.editor = nil }
                }
                // Edit › Delete… (⌘⌫) deletes the chosen forwards.
                .focusedSceneValue(\.deleteSelection, model.selection.isEmpty ? nil : { [selection = model.selection] in
                    PortForwardActions.delete(Array(selection))
                })
        }
    }

    struct PortForwardView: View {
        @Bindable var model: PortForwardPageModel
        private var store: RayonStore { .shared }
        @Environment(\.isPageVisible) private var isPageVisible
        @AppSetting(AppSettings.serverRedaction) private var redaction
        @ObservedObject var backend = PortForwardBackend.shared

        /// Empty keeps the order the forwards were made in.
        @State private var sortOrder: [KeyPathComparator<RDPortForward>] = []
        @State private var snapshotBox = PageSnapshotBox<Snapshot>()

        private struct Snapshot {
            let isEmpty: Bool
            let filtered: [RDPortForward]
            let machineNames: [RDMachine.ID: String]
        }

        var body: some View {
            let snapshot = snapshotBox.snapshot(isVisible: isPageVisible) {
                let summaries = store.machineSummaries
                let all = store.portForwards.sorted(using: sortOrder)
                let key = model.searchText.lowercased()
                let filtered = key.isEmpty ? all : all.filter {
                    $0.targetHost.lowercased().contains(key)
                        || String($0.targetPort).contains(key)
                        || String($0.bindPort).contains(key)
                        || ($0.usingMachine.flatMap { summaries[$0]?.name } ?? "").lowercased().contains(key)
                }
                let names = summaries.mapValues(\.name)
                return Snapshot(isEmpty: store.portForwards.isEmpty, filtered: filtered, machineNames: names)
            }

            PageCanvas(scrolls: false) {
                PageTitle("Port Forward")
            } content: {
                if snapshot.isEmpty {
                    ContentUnavailableView {
                        Label("No port forwards yet", systemImage: "arrow.left.arrow.right")
                    } description: {
                        Text("Reach a service behind a server from this Mac, or the other way round.")
                    } actions: {
                        Button("New Port Forward") {
                            model.editor = .init(forward: nil)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .rxEmptyPage()
                } else {
                    table(snapshot: snapshot)
                        .overlay {
                            if snapshot.filtered.isEmpty { ContentUnavailableView.search(text: model.searchText) }
                        }
                }
            }
        }

        private func table(snapshot: Snapshot) -> some View {
            Table(snapshot.filtered, selection: $model.selection, sortOrder: $sortOrder) {
                TableColumn("Orientation", value: \.forwardOrientation.label, comparator: .localizedStandard) { forward in
                    RXTag("\(forward.forwardOrientation.label)")
                }
                .width(min: 72, ideal: 108, max: 130)
                TableColumn("Bind", value: \.bindPort) { forward in
                    Text(verbatim: ":\(forward.bindPort)")
                        .font(.rxCode)
                        .lineLimit(1)
                }
                .width(min: 48, ideal: 56, max: 84)
                TableColumn("Through", value: \.machineName, comparator: .localizedStandard) { forward in
                    let name = forward.usingMachine.flatMap { snapshot.machineNames[$0] }
                    RedactableText(name ?? String(localized: "No server"), redacted: redaction == .all)
                        .foregroundStyle(name == nil ? .secondary : .primary)
                        .lineLimit(1)
                }
                .width(min: 72, ideal: 94)
                TableColumn("Target", value: \.targetLabel, comparator: .localizedStandard) { forward in
                    RedactableText(forward.targetLabel, redacted: redaction != .none && forward.forwardOrientation != .dynamicSOCKS)
                        .font(.rxCode)
                        .foregroundStyle(forward.forwardOrientation == .dynamicSOCKS ? .secondary : .primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .width(min: 96, ideal: 124)
                TableColumn("Status") { forward in
                    let status = presentation(forward)
                    Label {
                        Text(status.text)
                            .lineLimit(1)
                            .foregroundStyle(status.status == .danger ? AnyShapeStyle(Color.rxDanger) : AnyShapeStyle(.secondary))
                    } icon: {
                        StatusDot(status.status, size: .small)
                    }
                }
                .width(min: 70, ideal: 82, max: 130)
                TableColumn("Running") { forward in
                    runningToggle(forward)
                }
                .width(min: 62, ideal: 66, max: 78)
            }
            .rxTableCard()
            .contextMenu(forSelectionType: RDPortForward.ID.self) { chosen in
                let forwards = snapshot.filtered.filter { chosen.contains($0.id) }
                if forwards.count == 1 { menu(for: forwards[0]) } else if !forwards.isEmpty { menu(for: forwards) }
            } primaryAction: { chosen in
                if chosen.count == 1, let id = chosen.first, !backend.sessionExists(withPortForwardID: id) {
                    model.editor = .init(forward: id)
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
            Button("Edit…") { model.editor = .init(forward: forward.id) }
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
                message: forwards.count == 1 ? "Delete the forward on port \(String(first.bindPort))?" : "Delete \(forwards.count) forwards?",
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
