//
//  ServerGroup.swift
//  Rayon
//

import RayonModule
import SwiftUI

/// A folder of servers as the Servers page lists it; "" names Default.
struct ServerGroup: Identifiable {
    let name: String
    let machines: [RDMachine]
    var id: String { name }
}

extension RayonStore {
    /// The servers matching `search` in their folders, in folder order with
    /// Default last; empty folders only while not searching.
    func serverGroups(
        matching search: String,
        sortedBy order: [KeyPathComparator<RDMachine>] = [KeyPathComparator(\.name, comparator: .localizedStandard)]
    ) -> [ServerGroup] {
        let matching = search.isEmpty ? machines : machines.filter { $0.isQualifiedForSearch(text: search) }
        // One pass over the servers, not one per folder.
        var inside: [String: [RDMachine]] = [:]
        for machine in matching {
            inside[folderName(of: machine), default: []].append(machine)
        }
        // One group per name: folders of the same name from two devices
        // would list their servers twice.
        var names: [String] = []
        var seen = Set<String>()
        for folder in folders where seen.insert(folder.name).inserted { names.append(folder.name) }
        // A server whose folder is gone is with the default ones.
        if inside[""] != nil, seen.insert("").inserted { names.append("") }
        return names.compactMap { name in
            let machines = inside[name]?.sorted(using: order) ?? []
            if machines.isEmpty, !search.isEmpty { return nil }
            return ServerGroup(name: name, machines: machines)
        }
    }
}

/// Memoizes grouped and sorted server lists across view evaluations when
/// unrelated state (`selection`, `redaction`, `MonitorCenter`, `UURemoteAccount`)
/// invalidates the parent view.
@MainActor
final class ServerGroupCache {
    private struct Key: Equatable {
        let machines: [RDMachine]
        let folders: [RDFolder]
        let search: String
        let order: [KeyPathComparator<RDMachine>]
    }

    private var lastKey: Key?
    private var lastGroups: [ServerGroup] = []

    func groups(
        in store: RayonStore,
        matching search: String,
        sortedBy order: [KeyPathComparator<RDMachine>] = [KeyPathComparator(\.name, comparator: .localizedStandard)]
    ) -> [ServerGroup] {
        let key = Key(machines: store.machines, folders: store.folders, search: search, order: order)
        if key == lastKey {
            return lastGroups
        }
        let computed = store.serverGroups(matching: search, sortedBy: order)
        lastKey = key
        lastGroups = computed
        return computed
    }
}
