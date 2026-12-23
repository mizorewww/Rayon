//
//  ServerGroup.swift
//  Rayon
//

import RayonModule
import SwiftUI

/// A folder of servers as the Servers page lists it; "" names Default (`folder == nil`).
struct ServerGroup: Identifiable {
    let name: String
    let folder: RDFolder?
    let machines: [RDMachine]
    var id: String { folder?.id.uuidString ?? "__default__" }
}

extension RayonStore {
    /// The servers matching `search`, or in a folder whose name does, in
    /// their folders, in folder order with Default last; while searching,
    /// an empty folder only when it is what matches.
    func serverGroups(
        matching search: String,
        sortedBy order: [KeyPathComparator<RDMachine>] = [KeyPathComparator(\.name, comparator: .localizedStandard)]
    ) -> [ServerGroup] {
        let matching = search.isEmpty ? machines : machines.filter {
            $0.isQualifiedForSearch(text: search) || folderName(of: $0).localizedStandardContains(search)
        }
        // One pass over the servers, not one per folder.
        var inside: [String: [RDMachine]] = [:]
        for machine in matching {
            inside[folderName(of: machine), default: []].append(machine)
        }
        // One group per name: folders of the same name from two devices
        // would list their servers twice.
        var entries: [(name: String, folder: RDFolder?)] = []
        var seen = Set<String>()
        for folder in folders where seen.insert(folder.name).inserted {
            entries.append((folder.name, folder))
        }
        // A server whose folder is gone is with the default ones.
        if inside[""] != nil, seen.insert("").inserted {
            entries.append(("", nil))
        }
        return entries.compactMap { entry in
            let machines = inside[entry.name]?.sorted(using: order) ?? []
            if machines.isEmpty, !search.isEmpty, !entry.name.localizedStandardContains(search) { return nil }
            return ServerGroup(name: entry.name, folder: entry.folder, machines: machines)
        }
    }
}

/// Memoizes grouped and sorted server lists across view evaluations when
/// unrelated state (`selection`, `redaction`, `MonitorCenter`, `UURemoteAccount`)
/// invalidates the parent view, and updates in O(N) without re-sorting when an
/// existing server's folder, search match, and sort keys are unchanged.
@MainActor
final class ServerGroupCache {
    static let shared = ServerGroupCache()

    private var lastMachines: [RDMachine] = []
    private var lastFolders: [RDFolder] = []
    private var lastSearch = ""
    private var lastOrder: [KeyPathComparator<RDMachine>] = []
    private var lastGroups: [ServerGroup] = []

    func groups(
        in store: RayonStore,
        matching search: String,
        sortedBy order: [KeyPathComparator<RDMachine>] = [KeyPathComparator(\.name, comparator: .localizedStandard)]
    ) -> [ServerGroup] {
        let machines = store.machines
        let folders = store.folders
        if machines == lastMachines, folders == lastFolders, search == lastSearch, order == lastOrder {
            return lastGroups
        }
        if machines.count == lastMachines.count,
           folders == lastFolders,
           search == lastSearch,
           order == lastOrder,
           let patched = patchInPlace(from: lastMachines, to: machines, search: search, order: order)
        {
            lastMachines = machines
            lastGroups = patched
            return patched
        }
        let computed = store.serverGroups(matching: search, sortedBy: order)
        lastMachines = machines
        lastFolders = folders
        lastSearch = search
        lastOrder = order
        lastGroups = computed
        return computed
    }

    private func patchInPlace(
        from previous: [RDMachine],
        to current: [RDMachine],
        search: String,
        order: [KeyPathComparator<RDMachine>]
    ) -> [ServerGroup]? {
        var replacements: [RDMachine.ID: RDMachine] = [:]
        for (old, updated) in zip(previous, current) {
            guard old.id == updated.id else { return nil }
            guard old != updated else { continue }
            guard old.folderId == updated.folderId else { return nil }
            if !search.isEmpty, old.isQualifiedForSearch(text: search) != updated.isQualifiedForSearch(text: search) {
                return nil
            }
            guard order.allSatisfy({ $0.compare(old, updated) == .orderedSame }) else { return nil }
            replacements[updated.id] = updated
        }
        guard !replacements.isEmpty else { return lastGroups }
        return lastGroups.map { group in
            guard group.machines.contains(where: { replacements[$0.id] != nil }) else { return group }
            return ServerGroup(
                name: group.name,
                folder: group.folder,
                machines: group.machines.map { replacements[$0.id] ?? $0 }
            )
        }
    }
}
