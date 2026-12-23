//
//  UURemoteSessionList.swift
//  Rayon
//
//  Detached terminal session list and unified cross-platform picker sheet
//  for NetEase UU Remote devices.
//

import Combine
import Foundation
import RayonDesign
import RayonModule
import SwiftUI

/// What a terminal to a UU Remote device starts on: a new session, or one
/// the device kept running.
enum UURemoteSessionChoice {
    case new
    case resume(UInt32)
}

/// The sessions a UU Remote device keeps for its terminals, listed for the
/// picker sheet on macOS and iOS.
@MainActor
final class UURemoteSessionList: ObservableObject {
    enum Phase { case loading, failed(String), loaded }

    let machine: RDMachine
    @Published private(set) var phase = Phase.loading
    @Published private(set) var sessions: [UUTerminalSession] = []
    @Published var selection: UInt32?
    /// How the connection to the device is getting on, while it loads.
    @Published private(set) var status = ""

    init(machine: RDMachine) {
        self.machine = machine
    }

    /// Lists the device's sessions. False when there is none to resume.
    func load() async -> Bool {
        phase = .loading
        let watch = Task { @MainActor in
            for await hint in UURemoteConnections.shared.statusHints(for: machine).values {
                status = hint
            }
        }
        defer { watch.cancel() }
        do {
            let available = try await TerminalManager.shared.resumableUUSessions(for: machine)
            if available.isEmpty { return false }
            sessions = available
            if selection.map({ id in !available.contains { $0.id == id } }) ?? true {
                selection = (available.first(where: \.isDetached) ?? available.first)?.id
            }
            phase = .loaded
        } catch {
            phase = .failed(error.localizedDescription)
        }
        return true
    }

    /// Ends a session on the device. False once none is left.
    func end(_ session: UUTerminalSession) async -> Bool {
        do {
            try await UURemoteConnections.shared.endSession(session.id, on: machine)
        } catch {
            phase = .failed(error.localizedDescription)
            return true
        }
        sessions.removeAll { $0.id == session.id }
        if selection == session.id { selection = sessions.first?.id }
        return !sessions.isEmpty
    }

    static func relative(_ date: Date) -> String {
        date.formatted(.relative(presentation: .named, unitsStyle: .wide))
    }
}

/// Unified UU Remote detached terminal session picker across macOS and iOS.
struct UURemoteSessionPickerSheet: View {
    typealias Choice = UURemoteSessionChoice

    let machine: RDMachine
    /// nil when cancelled.
    let onComplete: (Choice?) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var list: UURemoteSessionList
    @State private var ending: UUTerminalSession?

    init(machine: RDMachine, onComplete: @escaping (Choice?) -> Void) {
        self.machine = machine
        self.onComplete = onComplete
        _list = StateObject(wrappedValue: UURemoteSessionList(machine: machine))
    }

    @MainActor
    static func present(machine: RDMachine, onComplete: @escaping (Choice?) -> Void) {
        #if os(macOS)
            AppRouter.shared.present { dismiss in
                UURemoteSessionPickerSheet(machine: machine) { choice in
                    dismiss()
                    onComplete(choice)
                }
            }
        #else
            RayonUtil.presentModalSheet(
                rootView: UURemoteSessionPickerSheet(machine: machine, onComplete: onComplete)
                    .tint(.rxAccent)
            )
        #endif
    }

    var body: some View {
        content
            #if os(macOS)
            .rxCardChrome(radius: RX.Radius.lg)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { finish(nil) }
                }
                #if os(macOS)
                    ToolbarItemGroup(placement: .automatic) {
                        Button("End Session…", role: .destructive) {
                            ending = list.sessions.first { $0.id == list.selection }
                        }
                        .disabled(list.selection == nil)
                        Button("New Session") { finish(.new) }
                    }
                #else
                    ToolbarItem(placement: .automatic) {
                        Button("New Session") { finish(.new) }
                            .keyboardShortcut("n", modifiers: .command)
                    }
                #endif
                ToolbarItem(placement: .confirmationAction) {
                    Button("Resume") {
                        if let selection = list.selection { finish(.resume(selection)) }
                    }
                    .disabled(list.selection == nil)
                }
            }
            .modalSheet(
                "Terminal on \(machine.nameInSentences)",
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
                Text("Its shell, and whatever runs in it, stops on \(machine.nameInSentences).")
            }
    }

    @ViewBuilder private var content: some View {
        switch list.phase {
        case .loading:
            VStack(spacing: RX.Space.s2) {
                ProgressView().controlSize(.small)
                Text(list.status.isEmpty ? "Connecting to \(machine.nameInSentences)…" : "\(list.status)")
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
            #if os(macOS)
                List(list.sessions, selection: $list.selection) { session in
                    sessionRow(session)
                        .tag(UUTerminalSession.ID?.some(session.id))
                        .contextMenu {
                            Button("Resume") { finish(.resume(session.id)) }
                            Button("End Session…", role: .destructive) { ending = session }
                        }
                }
                .scrollContentBackground(.hidden)
                .contextMenu(forSelectionType: UUTerminalSession.ID.self) { _ in
                } primaryAction: { chosen in
                    if let id = chosen.first { finish(.resume(id)) }
                }
            #else
                List {
                    Section {
                        ForEach(list.sessions) { session in
                            Button {
                                list.selection = session.id
                            } label: {
                                HStack(spacing: RX.Space.s3) {
                                    Image(systemName: list.selection == session.id ? "largecircle.fill.circle" : "circle")
                                        .foregroundStyle(list.selection == session.id ? Color.rxAccent : Color.rxInkTertiary)
                                    sessionRow(session)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .rxListRow()
                            // Not a destructive role: that removes the row before it is confirmed.
                            .swipeActions {
                                Button("End Session") { ending = session }
                                    .tint(.rxDanger)
                            }
                            .contextMenu {
                                Button("Resume", systemImage: "play") { finish(.resume(session.id)) }
                                Button("End Session…", systemImage: "xmark.octagon", role: .destructive) { ending = session }
                                    .destructiveIcon()
                            }
                        }
                    } footer: {
                        Text("A session keeps running on the device after its tab closes, until you end it here. Resume one, or start a new one.")
                    }
                }
                .rxGroupedList()
            #endif
        }
    }

    private func sessionRow(_ session: UUTerminalSession) -> some View {
        HStack(spacing: RX.Space.s3) {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.name)
                    .font(.rxBody)
                    .foregroundStyle(.rxInk)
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
    }

    private func finish(_ choice: Choice?) {
        #if os(iOS)
            dismiss()
        #endif
        onComplete(choice)
    }

    private func load() async {
        if await !list.load() { finish(.new) }
    }

    private func end(_ session: UUTerminalSession) async {
        if await !list.end(session) { finish(.new) }
    }
}
