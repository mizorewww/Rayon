//
//  FolderActions.swift
//  Rayon
//
//  Folders of servers: making, renaming and deleting them, moving servers
//  between them (from menus or drag-and-drop), and the header and context menu
//  each folder has on the Servers page.
//

import RayonDesign
import RayonModule
import SwiftUI

@MainActor
enum FolderActions {
    static func newFolder(moving servers: [RDMachine.ID] = []) {
        let store = RayonStore.shared
        Indicator.input(
            title: "New Folder",
            message: "Name the folder.",
            placeholder: "Folder name",
            text: store.availableFolderName(String(localized: "New Folder"))
        ) { text in
            let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return }
            let folder = store.createFolder(named: name)
            let movable = servers.filter { store.machine($0)?.uuManaged != true }
            store.moveServers(movable, toFolder: folder.id)
        }
    }

    static func rename(_ name: String) {
        Indicator.input(
            title: "Rename Folder",
            message: "The servers in it move with it.",
            placeholder: "Folder name",
            text: name
        ) { text in
            let newName = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !newName.isEmpty else { return }
            if let folder = RayonStore.shared.folder(named: name), !RayonStore.shared.renameFolder(folder.id, to: newName) {
                Indicator.error(String(localized: "There is already a folder named \"\(newName)\"."))
            }
        }
    }

    static func delete(_ name: String) {
        guard let folder = RayonStore.shared.folder(named: name) else { return }
        let plan = FolderDeletionPlan(folder: folder)
        Indicator.confirm(
            message: "\(plan.message)",
            informative: plan.informative.map { "\($0)" },
            confirmTitle: "\(plan.confirmTitle)",
            destructive: true
        ) { confirmed in
            guard confirmed else { return }
            plan.perform()
        }
    }

    #if os(macOS)
        /// Fetches the linked account's devices again; they fill its folder.
        static func refreshLinked() async {
            do {
                try await UURemoteAccount.shared.refreshDevices()
            } catch {
                Indicator.error(error.localizedDescription)
            }
        }

        /// Signs in to UU Remote; once signed in, the account's devices fill a
        /// folder of their own.
        static func linkUURemote() {
            AppRouter.shared.present { dismiss in
                UURemoteAccountSheet(onConnectDesktop: { machineID in
                    dismiss()
                    AppRouter.shared.openDesktop(machine: machineID)
                }, onOpenTerminal: { machineID in
                    dismiss()
                    ServerTool.terminal.show(machineID)
                }, close: dismiss)
            }
        }
    #endif

    // MARK: - Drag & Drop

    /// Linked folders are populated from UU Remote rather than manual moves.
    static func canAcceptDrop(folder: RDFolder?) -> Bool {
        folder?.isLinked != true
    }

    /// Encodes one dragged server or every selected server when dragging inside
    /// a multi-selection.
    static func dragPayload(
        for machine: RDMachine.ID,
        in selection: Set<RDMachine.ID>,
        ordered: [RDMachine.ID] = []
    ) -> String {
        guard selection.contains(machine), selection.count > 1 else {
            return machine.uuidString
        }
        let ids = ordered.isEmpty ? Array(selection) : ordered.filter(selection.contains)
        return (ids.isEmpty ? [machine] : ids).map(\.uuidString).joined(separator: "\n")
    }

    /// Parses one or more `RDMachine.ID` UUIDs from dropped string payloads.
    static func droppedMachineIDs(from payloads: [String]) -> [RDMachine.ID] {
        var seen = Set<RDMachine.ID>()
        var result: [RDMachine.ID] = []
        for payload in payloads {
            for token in payload.split(whereSeparator: \.isWhitespace) {
                if let id = UUID(uuidString: String(token)), seen.insert(id).inserted {
                    result.append(id)
                }
            }
        }
        return result
    }

    /// Moves dropped servers into `name` (`""` moves to Default / `nil`).
    @discardableResult
    static func moveDroppedServers(_ payloads: [String], toFolderNamed name: String) -> Bool {
        let store = RayonStore.shared
        let destination: RDFolder.ID?
        if name.isEmpty {
            destination = nil
        } else {
            guard let folder = store.folder(named: name), !folder.isLinked else { return false }
            destination = folder.id
        }
        let movable = droppedMachineIDs(from: payloads).filter { id in
            guard let machine = store.machine(id), !machine.uuManaged else { return false }
            return machine.folderId != destination
        }
        guard !movable.isEmpty else { return false }
        store.moveServers(movable, toFolder: destination)
        return true
    }
}

/// "Move to Folder" for the servers' menu; a checkmark on the folder they
/// are all in.
struct MoveToFolderMenu: View {
    let machines: [RDMachine.ID]
    // Not from the environment: a context menu may be built outside it.
    private var store: RayonStore { .shared }

    var body: some View {
        Menu {
            Toggle("Default", isOn: isIn(nil))
            // A linked folder is filled from its account, not by hand.
            Section {
                ForEach(store.folders.filter { !$0.isLinked }) { folder in
                    Toggle(folder.name, isOn: isIn(folder.id))
                }
            }
            Section {
                Button("New Folder…", systemImage: "folder.badge.plus") {
                    FolderActions.newFolder(moving: machines)
                }
            }
        } label: {
            Label("Move to Folder", systemImage: "folder")
        }
    }

    private func isIn(_ folder: RDFolder.ID?) -> Binding<Bool> {
        Binding(
            get: { machines.allSatisfy { store.machine($0)?.folderId == folder } },
            set: { _ in
                let movable = machines.filter { store.machine($0)?.uuManaged != true }
                store.moveServers(movable, toFolder: folder)
            }
        )
    }
}

/// A folder's header on the Servers page: Finder-tinted folder icon, name,
/// server count badge, UU Remote account status when linked, drag-and-drop
/// target, and full folder actions menu.
struct FolderHeader: View {
    let name: String
    let folder: RDFolder?
    let machines: [RDMachine.ID]
    var isExpanded: Binding<Bool>? = nil
    @State private var isDropTargeted = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var acceptsDrop: Bool {
        FolderActions.canAcceptDrop(folder: folder)
    }

    private var iconColor: Color {
        folder?.isLinked == true ? .rxInkSecondary : .rxAccent
    }

    var body: some View {
        HStack(spacing: RX.Space.s2) {
            #if os(iOS)
                if let isExpanded {
                    Button {
                        withAnimation(.rxQuick) { isExpanded.wrappedValue.toggle() }
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.rxInkSecondary)
                            .rotationEffect(.degrees(isExpanded.wrappedValue ? 90 : 0))
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isExpanded.wrappedValue ? "Collapse Folder" : "Expand Folder")
                }
            #endif
            Image(systemName: folder?.isLinked == true ? "link" : "folder.fill")
                .foregroundStyle(iconColor)
                .accessibilityHidden(true)
            // Beside the name, the rest would leave the largest text sizes a
            // few letters of either.
            let isLarge = dynamicTypeSize.isAccessibilitySize
            let layout = isLarge
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                : AnyLayout(HStackLayout(spacing: RX.Space.s2))
            layout {
                HStack(spacing: RX.Space.s2) {
                    Group {
                        if name.isEmpty {
                            Text("Default")
                        } else {
                            Text(verbatim: name)
                        }
                    }
                    .foregroundStyle(.rxInk)
                    .lineLimit(1)
                    .textCase(nil)

                    Text("\(machines.count)")
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(.rxInkSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.rxSurfaceSunken))
                }

                #if os(macOS)
                    if let folder, case .uuRemote = folder.source {
                        UUFolderAccountBadge(folder: folder)
                    }
                #endif
                if machines.isEmpty {
                    Text(folder?.isLinked == true ? "No desktop devices on the account" : "Empty — move servers here from their menu")
                        .foregroundStyle(.rxInkSecondary)
                        .lineLimit(isLarge ? nil : 1)
                        .textCase(nil)
                    #if os(macOS)
                        .fontWeight(.regular)
                    #endif
                }
            }
            Spacer(minLength: RX.Space.s1)
            #if os(macOS)
                if folder?.isLinked == true { UUAccountButton() }
            #endif
            if !name.isEmpty || !machines.isEmpty {
                Menu {
                    FolderMenuItems(
                        name: name,
                        folder: folder,
                        machines: machines,
                        isExpanded: isExpanded
                    )
                } label: {
                    Label("Folder Actions", systemImage: "ellipsis.circle")
                        .labelStyle(.iconOnly)
                }
                #if os(macOS)
                .moreMenu()
                #endif
            }
        }
        .padding(.vertical, 2)
        .padding(.horizontal, 4)
        .background(
            RoundedRectangle(cornerRadius: RX.Radius.sm, style: .continuous)
                .fill(isDropTargeted && acceptsDrop ? Color.rxAccentFill : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: RX.Radius.sm, style: .continuous)
                .strokeBorder(Color.rxAccent.opacity(isDropTargeted && acceptsDrop ? 0.85 : 0), lineWidth: 1.5)
                .allowsHitTesting(false)
        )
        #if os(iOS)
        .font(.footnote.weight(.semibold))
        #endif
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { items, _ in
            FolderActions.moveDroppedServers(items, toFolderNamed: name)
        } isTargeted: { targeted in
            isDropTargeted = targeted && acceptsDrop
        }
        .contextMenu {
            FolderMenuItems(
                name: name,
                folder: folder,
                machines: machines,
                isExpanded: isExpanded
            )
        }
    }
}

#if os(macOS)
    /// Mounted only for UU Remote linked folders so local folders never subscribe to `UURemoteAccount`.
    struct UUFolderAccountBadge: View {
        let folder: RDFolder
        private var store: RayonStore { .shared }
        @ObservedObject private var account = UURemoteAccount.shared

        var body: some View {
            let signedIn = account.isLoggedIn && folder == account.folder(store: store)
            if signedIn, let failure = account.refreshError {
                Text(failure)
                    .foregroundStyle(.rxDanger)
                    .lineLimit(1)
                    .help(failure)
            }
            Text(signedIn ? (account.nickname.isEmpty ? String(localized: "Signed in") : account.nickname) : String(localized: "Signed out"))
                .foregroundStyle(signedIn ? Color.rxInkSecondary : Color.rxWarning)
                .lineLimit(1)
                .textCase(nil)
                .fontWeight(.regular)
        }
    }
#endif

/// Finder-style folder context menu shared across List headers, Icon View tiles,
/// the Icon View path bar, and iOS folder sections.
struct FolderMenuItems: View {
    let name: String
    var folder: RDFolder? = nil
    var machines: [RDMachine.ID]? = nil
    var openFolder: (() -> Void)? = nil
    var isExpanded: Binding<Bool>? = nil
    private var store: RayonStore { .shared }

    var body: some View {
        let resolvedFolder = folder ?? (name.isEmpty ? nil : store.folder(named: name))
        let machinesInFolder = machines ?? store.machines(inFolder: resolvedFolder?.id).map(\.id)

        if let openFolder {
            Button("Open Folder", systemImage: "folder", action: openFolder)
        }
        if resolvedFolder?.isLinked != true {
            if name.isEmpty {
                Button("New Server…", systemImage: "plus.circle") {
                    ServerActions.create()
                }
            } else {
                Button("New Server in \"\(name)\"…", systemImage: "plus.circle") {
                    ServerActions.create(inFolder: name)
                }
            }
        }
        if !machinesInFolder.isEmpty {
            Button("Open All Terminals (\(machinesInFolder.count))", systemImage: "terminal") {
                ServerActions.openTerminals(machinesInFolder)
            }
        }
        if let isExpanded {
            Button(
                isExpanded.wrappedValue ? "Collapse Folder" : "Expand Folder",
                systemImage: isExpanded.wrappedValue ? "chevron.down" : "chevron.right"
            ) {
                withAnimation(.rxQuick) {
                    isExpanded.wrappedValue.toggle()
                }
            }
        }
        #if os(macOS)
            if let resolvedFolder, case .uuRemote = resolvedFolder.source {
                Divider()
                UUFolderMenuItems(folder: resolvedFolder)
            }
        #endif
        if !name.isEmpty {
            Divider()
            Button("Rename Folder…", systemImage: "pencil") {
                FolderActions.rename(name)
            }
            // A linked folder goes with its account: deleting it signs out.
            Button(
                resolvedFolder?.isLinked == true ? "Delete Folder and Sign Out…" : "Delete Folder…",
                systemImage: "trash",
                role: .destructive
            ) {
                FolderActions.delete(name)
            }
            .destructiveIcon()
        }
    }
}

#if os(macOS)
    private struct UUFolderMenuItems: View {
        let folder: RDFolder
        private var store: RayonStore { .shared }
        @ObservedObject private var account = UURemoteAccount.shared

        var body: some View {
            Button(account.isLoggedIn ? "UU Remote Account…" : "Sign In…", systemImage: "person.crop.circle") {
                FolderActions.linkUURemote()
            }
            if account.isLoggedIn, folder == account.folder(store: store) {
                Button("Refresh Devices", systemImage: "arrow.clockwise") {
                    Task { await FolderActions.refreshLinked() }
                }
            }
        }
    }
#endif
