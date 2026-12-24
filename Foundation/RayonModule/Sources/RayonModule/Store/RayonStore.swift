//
//  RayonStore.swift
//  Rayon
//
//  Created by Lakr Aream on 2022/2/8.
//
//  What the interface shows of the user's data, and the way it changes it.
//  Every change is written to the database at once; there is nothing to
//  flush. Code off the main actor reads the database (`worker…`).
//

import Combine
import Foundation
import Logger
import Observation
import Synchronization
#if canImport(UIKit)
    import UIKit
#endif

@Observable
@MainActor
public final class RayonStore {
    /// Lightweight per-server projection so sidebars, tool switchers and forward
    /// lists only re-evaluate when a server's name or tool capability changes,
    /// not when session metadata (`lastBanner`, `lastConnection`, terminfo) updates.
    public struct MachineSummary: Equatable, Sendable {
        public let id: RDMachine.ID
        public let name: String
        public let isUURemoteDevice: Bool
        public let hasRemoteDesktop: Bool

        public init(_ machine: RDMachine) {
            id = machine.id
            name = machine.name
            isUURemoteDevice = machine.isUURemoteDevice
            hasRemoteDesktop = machine.hasRemoteDesktop
        }
    }

    public static let shared: RayonStore = {
        let storage = RayonStorage.shared
        if storage.openProblem == nil {
            storage.purgeTombstones()
        }
        let store = RayonStore(storage: storage)
        store.publishesWorkerSnapshot = true
        return store
    }()

    /// Whether this store is the one the worker lookups read: `shared`.
    @ObservationIgnored var publishesWorkerSnapshot = false {
        didSet {
            if publishesWorkerSnapshot { syncWorkerSnapshot() }
        }
    }

    /// Emits server IDs removed by `deleteMachines` or `reload` so menu-bar
    /// status items close in O(1) without observing every server mutation.
    @ObservationIgnored public let machinesDeleted = PassthroughSubject<Set<RDMachine.ID>, Never>()

    /// What the user must know at launch when the database is a newer
    /// version's or cannot be opened yet.
    public var launchProblem: String? {
        storage.openProblem
    }

    @ObservationIgnored public nonisolated let storage: RayonStorage

    public private(set) var machines: [RDMachine] = []
    public private(set) var identities: [RDIdentity] = []
    /// Sorted by name.
    public private(set) var folders: [RDFolder] = []
    public private(set) var snippets: [RDSnippet] = []
    public private(set) var portForwards: [RDPortForward] = []

    // Scalar and projected slices updated only on actual value change so
    // views reading badges, counts or server names never wake on unrelated edits.
    public private(set) var machineCount = 0
    public private(set) var hasMachines = false
    public private(set) var identityCount = 0
    public private(set) var snippetCount = 0
    public private(set) var portForwardCount = 0
    public private(set) var remoteDesktopCount = 0
    public private(set) var hasFolders = false
    public private(set) var identityUsage: [RDIdentity.ID: Int] = [:]
    public private(set) var identityUsernames: [RDIdentity.ID: String] = [:]
    public private(set) var machineSummaries: [RDMachine.ID: MachineSummary] = [:]

    /// Where each record is in its list, updated in O(1) on single-record saves and updates.
    private struct StoreIndex {
        var machines: [RDMachine.ID: Int] = [:]
        var identities: [RDIdentity.ID: Int] = [:]
        var folders: [RDFolder.ID: Int] = [:]
        var snippets: [RDSnippet.ID: Int] = [:]
        var portForwards: [RDPortForward.ID: Int] = [:]

        mutating func rebuild(
            machines: [RDMachine],
            identities: [RDIdentity],
            folders: [RDFolder],
            snippets: [RDSnippet],
            portForwards: [RDPortForward]
        ) {
            self.machines = RayonStore.positions(of: machines)
            self.identities = RayonStore.positions(of: identities)
            self.folders = RayonStore.positions(of: folders)
            self.snippets = RayonStore.positions(of: snippets)
            self.portForwards = RayonStore.positions(of: portForwards)
        }
    }

    @ObservationIgnored private var index = StoreIndex()

    public var recentRecord: [RecentConnection] {
        didSet { persistRecent() }
    }

    init(storage: RayonStorage, defaults: UserDefaults = .standard) {
        self.storage = storage
        // bool(forKey:) also reads "YES"/"1" from the argument domain
        // (`-licenseAgreed YES`), and is false when the key is missing.
        licenseAgreed = defaults.bool(forKey: Self.licenseAgreedKey)

        let loaded = storage.loadStoreRecords()
        machines = Self.listed(loaded.machines)
        identities = loaded.identities
        folders = Self.sorted(Self.listed(loaded.folders))
        snippets = loaded.snippets
        portForwards = loaded.portForwards
        recentRecord = loaded.recentConnections.compactMap(RecentConnection.init(record:))
        index.rebuild(
            machines: machines,
            identities: identities,
            folders: folders,
            snippets: snippets,
            portForwards: portForwards
        )
        rebuildProjections()
        // The recent list follows its settings, wherever they are changed.
        AppSettings.remembersRecent.publisher
            .sink { [weak self] remembers in
                MainActor.assumeIsolated {
                    if !remembers { self?.recentRecord = [] }
                }
            }
            .store(in: &settingSubscriptions)
        AppSettings.recentLimit.publisher
            .sink { [weak self] limit in
                MainActor.assumeIsolated {
                    guard let self, self.recentRecord.count > max(1, limit) else { return }
                    self.recentRecord = Array(self.recentRecord.prefix(max(1, limit)))
                }
            }
            .store(in: &settingSubscriptions)
        #if canImport(UIKit)
            // Launched in the background before the first unlock, the
            // keychain gave no secrets; once it does, they are read.
            protectedDataObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.reload() }
            }
        #endif
    }

    #if canImport(UIKit)
        @ObservationIgnored private var protectedDataObserver: (any NSObjectProtocol)?
    #endif
    @ObservationIgnored private var settingSubscriptions: Set<AnyCancellable> = []

    /// Reads everything from the database again, after it was changed from
    /// elsewhere (sync, a restored backup).
    public func reload() {
        let loaded = storage.loadStoreRecords()
        let loadedMachines = Self.listed(loaded.machines)
        let sortedFolders = Self.sorted(Self.listed(loaded.folders))
        let loadedRecent = loaded.recentConnections.compactMap(RecentConnection.init(record:))
        let removedMachines = Set(machines.map(\.id)).subtracting(loadedMachines.map(\.id))
        if machines != loadedMachines { machines = loadedMachines }
        if identities != loaded.identities { identities = loaded.identities }
        if folders != sortedFolders { folders = sortedFolders }
        if snippets != loaded.snippets { snippets = loaded.snippets }
        if portForwards != loaded.portForwards { portForwards = loaded.portForwards }
        if recentRecord != loadedRecent { recentRecord = loadedRecent }
        index.rebuild(
            machines: machines,
            identities: identities,
            folders: folders,
            snippets: snippets,
            portForwards: portForwards
        )
        rebuildProjections()
        syncWorkerSnapshot()
        if !removedMachines.isEmpty {
            machinesDeleted.send(removedMachines)
        }
    }

    // MARK: - State

    /// Not a setting: whether this device's user accepted the license.
    static let licenseAgreedKey = "licenseAgreed"

    public var licenseAgreed: Bool {
        didSet { UserDefaults.standard.set(licenseAgreed, forKey: Self.licenseAgreedKey) }
    }
}

// MARK: - Lookups

public extension RayonStore {
    func machine(_ id: RDMachine.ID) -> RDMachine? {
        index.machines[id].map { machines[$0] }
    }

    func machineSummary(for id: RDMachine.ID) -> MachineSummary? {
        machineSummaries[id]
    }

    func identity(_ id: RDIdentity.ID) -> RDIdentity? {
        index.identities[id].map { identities[$0] }
    }

    func snippet(_ id: RDSnippet.ID) -> RDSnippet? {
        index.snippets[id].map { snippets[$0] }
    }

    func portForward(_ id: RDPortForward.ID) -> RDPortForward? {
        index.portForwards[id].map { portForwards[$0] }
    }

    func folder(_ id: RDFolder.ID?) -> RDFolder? {
        guard let id else { return nil }
        return index.folders[id].map { folders[$0] }
    }

    /// How many servers sign in with the identity.
    func serverCount(using identity: RDIdentity.ID) -> Int {
        identityUsage[identity] ?? 0
    }

    /// The identity the server signs in with; nil when it has none or the
    /// identity is gone.
    func associatedIdentity(for machine: RDMachine) -> RDIdentity? {
        machine.associatedIdentity.flatMap(identity)
    }

    /// The identities tried on a server that names none.
    var identitiesForAutoAuth: [RDIdentity] {
        Self.autoAuth(identities)
    }

    nonisolated static func autoAuth(_ identities: [RDIdentity]) -> [RDIdentity] {
        identities
            .filter(\.authenticAutomatically)
            // make sure not to reopen too many times
            .sorted { $0.username < $1.username }
    }
}

// MARK: - Changes

public extension RayonStore {
    enum SaveError: LocalizedError {
        case proxyJump(RDMachine.ProxyJumpError)

        public var errorDescription: String? {
            switch self {
            case let .proxyJump(error): error.errorDescription
            }
        }
    }

    /// Why the server cannot be saved as it is; nil when it can.
    func problem(saving machine: RDMachine) -> SaveError? {
        do {
            _ = try machine.proxyJumpChain { id in id == machine.id ? machine : self.machine(id) }
            return nil
        } catch let error as RDMachine.ProxyJumpError {
            return .proxyJump(error)
        } catch {
            return nil
        }
    }

    /// Saves the server; a change of its proxy jump that would make the
    /// jumps loop is refused (`problem(saving:)` says why). A server whose
    /// jumps loop already, as another device or a backup made them, is
    /// still saved when its jump does not change, so what it records of its
    /// connections is kept.
    @discardableResult
    func save(_ machine: RDMachine) -> Bool {
        if let problem = problem(saving: machine) {
            let existing = self.machine(machine.id)
            if existing?.transport != machine.transport || existing?.proxyJumpMachineID != machine.proxyJumpMachineID {
                Logger.database.errorFile("refusing to save \(machine.id): \(problem)")
                return false
            }
        }
        return persist(machine, known: self.machine(machine.id), apply: applyMachine)
    }

    /// A server offered as a jump server, and why it cannot be chosen
    /// when it cannot.
    struct JumpServerChoice: Identifiable {
        public let machine: RDMachine
        public let unavailableReason: String?
        public var id: RDMachine.ID { machine.id }

        /// The server and its address, then why it cannot be chosen.
        public var title: String {
            let title = "\(machine.name) (\(machine.remoteAddress):\(machine.remotePort))"
            return unavailableReason.map { "\(title) — \($0)" } ?? title
        }
    }

    /// The servers the server `id` (nil: a new one) could jump through:
    /// every SSH server but itself. One whose own jumps lead back to it is
    /// listed with the reason it cannot be chosen; UU Remote devices and
    /// servers without an address are not SSH servers to jump through and
    /// are left out. A remote desktop stays choosable: a VNC box may run
    /// sshd too, and connecting through it says so if it does not.
    func jumpServerChoices(for id: RDMachine.ID?) -> [JumpServerChoice] {
        var probe = id.flatMap(machine) ?? RDMachine(id: id ?? UUID())
        probe.transport = .proxyJump
        return machines.compactMap { candidate in
            guard candidate.id != probe.id, !candidate.isUURemoteDevice, candidate.hasAddress else { return nil }
            probe.proxyJumpMachineID = candidate.id
            if problem(saving: probe) != nil {
                return JumpServerChoice(machine: candidate, unavailableReason: String(localized: "its jumps lead back here", bundle: .module))
            }
            return JumpServerChoice(machine: candidate, unavailableReason: nil)
        }
    }

    @discardableResult
    func save(_ identity: RDIdentity) -> Bool {
        persist(identity, known: self.identity(identity.id), apply: applyIdentity)
    }

    @discardableResult
    func save(_ snippet: RDSnippet) -> Bool {
        persist(snippet, known: self.snippet(snippet.id)) { saved in
            applySnippet(saved)
        }
    }

    @discardableResult
    func save(_ forward: RDPortForward) -> Bool {
        guard forward.isComplete else {
            Logger.database.errorFile("refusing to save the incomplete forward \(forward.id)")
            return false
        }
        return persist(forward, known: portForward(forward.id)) { saved in
            applyPortForward(saved)
        }
    }

    @discardableResult
    func save(_ folder: RDFolder) -> Bool {
        persist(folder, known: self.folder(folder.id), apply: applyFolder)
    }

    func deleteMachines(_ ids: [RDMachine.ID]) {
        let idSet = Set(ids)
        guard remove(RDMachine.self, ids: ids, idSet: idSet, from: &machines, positions: &index.machines) else { return }
        rebuildMachineProjections()
        if publishesWorkerSnapshot {
            Self.workerSnapshot.withLock { snapshot in
                for id in idSet { snapshot.machines.removeValue(forKey: id) }
            }
        }
        machinesDeleted.send(idSet)
        let filteredRecent = recentRecord.filter {
            if case let .machine(id) = $0 { return !idSet.contains(id) }
            return true
        }
        if filteredRecent != recentRecord {
            recentRecord = filteredRecent
        }
    }

    func deleteIdentities(_ ids: [RDIdentity.ID]) {
        let idSet = Set(ids)
        guard remove(RDIdentity.self, ids: ids, idSet: idSet, from: &identities, positions: &index.identities) else { return }
        if identities.count != identityCount { identityCount = identities.count }
        var updatedNames = identityUsernames
        for id in idSet { updatedNames.removeValue(forKey: id) }
        if updatedNames != identityUsernames { identityUsernames = updatedNames }
        if publishesWorkerSnapshot {
            Self.workerSnapshot.withLock { snapshot in
                for id in idSet { snapshot.identities.removeValue(forKey: id) }
            }
        }
    }

    func deleteSnippets(_ ids: [RDSnippet.ID]) {
        guard remove(RDSnippet.self, ids: ids, idSet: Set(ids), from: &snippets, positions: &index.snippets) else { return }
        if snippets.count != snippetCount { snippetCount = snippets.count }
    }

    func deletePortForwards(_ ids: [RDPortForward.ID]) {
        guard remove(RDPortForward.self, ids: ids, idSet: Set(ids), from: &portForwards, positions: &index.portForwards) else { return }
        if portForwards.count != portForwardCount { portForwardCount = portForwards.count }
    }

    func removeFolders(_ ids: [RDFolder.ID]) {
        guard remove(RDFolder.self, ids: ids, idSet: Set(ids), from: &folders, positions: &index.folders) else { return }
        let nonEmpty = !folders.isEmpty
        if nonEmpty != hasFolders { hasFolders = nonEmpty }
    }

    /// Records that the identity signed a session in, at most once a minute.
    func noteIdentityUsed(_ id: RDIdentity.ID, at date: Date = Date()) {
        updateIdentity(id) { identity in
            guard abs(identity.lastRecentUsed.timeIntervalSince(date)) > 60 else { return }
            identity.lastRecentUsed = date
        }
    }

    /// Records that a session of any kind reached the server, with what it
    /// greeted with, if it did. Call it once per connection: each write
    /// tells everything that lists servers.
    func noteConnected(_ id: RDMachine.ID, banner: String = "") {
        updateMachine(id) { machine in
            machine.lastConnection = Date()
            if !banner.isEmpty { machine.lastBanner = banner }
        }
    }

    /// Changes some fields of the server as it is saved now: the copy here
    /// may be older than a change another device made, which saving it
    /// would undo. The change must not touch its jumps, which `save`
    /// checks. Returns the server as saved.
    @discardableResult
    func updateMachine(_ id: RDMachine.ID, _ change: (inout RDMachine) -> Void) -> RDMachine? {
        update(RDMachine.self, id: id, known: machine(id), apply: applyMachine, change)
    }

    /// `updateMachine`, for an identity.
    @discardableResult
    func updateIdentity(_ id: RDIdentity.ID, _ change: (inout RDIdentity) -> Void) -> RDIdentity? {
        update(RDIdentity.self, id: id, known: identity(id), apply: applyIdentity, change)
    }

    /// `updateMachine`, for a folder.
    @discardableResult
    func updateFolder(_ id: RDFolder.ID, _ change: (inout RDFolder) -> Void) -> RDFolder? {
        update(RDFolder.self, id: id, known: folder(id), apply: applyFolder, change)
    }
}

extension RayonStore {
    private func rebuildProjections() {
        rebuildMachineProjections()
        if identities.count != identityCount { identityCount = identities.count }
        let nextUsernames = Dictionary(identities.map { ($0.id, $0.username) }, uniquingKeysWith: { first, _ in first })
        if nextUsernames != identityUsernames { identityUsernames = nextUsernames }
        if snippets.count != snippetCount { snippetCount = snippets.count }
        if portForwards.count != portForwardCount { portForwardCount = portForwards.count }
        let foldersNonEmpty = !folders.isEmpty
        if foldersNonEmpty != hasFolders { hasFolders = foldersNonEmpty }
    }

    private func rebuildMachineProjections() {
        if machines.count != machineCount { machineCount = machines.count }
        let machinesNonEmpty = !machines.isEmpty
        if machinesNonEmpty != hasMachines { hasMachines = machinesNonEmpty }
        let desktopCount = machines.reduce(into: 0) { if $1.hasRemoteDesktop { $0 += 1 } }
        if desktopCount != remoteDesktopCount { remoteDesktopCount = desktopCount }
        let nextUsage = Self.usage(of: machines)
        if nextUsage != identityUsage { identityUsage = nextUsage }
        let nextSummaries = Dictionary(machines.map { ($0.id, MachineSummary($0)) }, uniquingKeysWith: { first, _ in first })
        if nextSummaries != machineSummaries { machineSummaries = nextSummaries }
    }

    private func applyMachine(_ saved: RDMachine) {
        // A record of another platform's, restored from a backup, is not listed.
        guard !Self.listed([saved]).isEmpty else { return }
        let previous: RDMachine?
        if let position = index.machines[saved.id] {
            let current = machines[position]
            if current == saved { return }
            machines[position] = saved
            previous = current
        } else {
            index.machines[saved.id] = machines.count
            machines.append(saved)
            previous = nil
        }
        if machines.count != machineCount { machineCount = machines.count }
        let nonEmpty = !machines.isEmpty
        if nonEmpty != hasMachines { hasMachines = nonEmpty }
        let prevDesktop = previous?.hasRemoteDesktop == true
        let nextDesktop = saved.hasRemoteDesktop
        if prevDesktop != nextDesktop {
            remoteDesktopCount += nextDesktop ? 1 : -1
        }
        let nextSummary = MachineSummary(saved)
        if machineSummaries[saved.id] != nextSummary {
            machineSummaries[saved.id] = nextSummary
        }
        if previous?.associatedIdentity != saved.associatedIdentity {
            var updatedUsage = identityUsage
            if let old = previous?.associatedIdentity {
                let remaining = (updatedUsage[old] ?? 1) - 1
                updatedUsage[old] = remaining > 0 ? remaining : nil
            }
            if let current = saved.associatedIdentity {
                updatedUsage[current, default: 0] += 1
            }
            identityUsage = updatedUsage
        }
        if publishesWorkerSnapshot {
            Self.workerSnapshot.withLock { $0.machines[saved.id] = saved }
        }
    }

    private func applyIdentity(_ saved: RDIdentity) {
        let previous: RDIdentity?
        if let position = index.identities[saved.id] {
            let current = identities[position]
            if current == saved { return }
            identities[position] = saved
            previous = current
        } else {
            index.identities[saved.id] = identities.count
            identities.append(saved)
            previous = nil
        }
        if identities.count != identityCount { identityCount = identities.count }
        if previous?.username != saved.username || previous == nil {
            identityUsernames[saved.id] = saved.username
        }
        if publishesWorkerSnapshot {
            Self.workerSnapshot.withLock { $0.identities[saved.id] = saved }
        }
    }

    private func applySnippet(_ saved: RDSnippet) {
        if let position = index.snippets[saved.id] {
            guard snippets[position] != saved else { return }
            snippets[position] = saved
        } else {
            index.snippets[saved.id] = snippets.count
            snippets.append(saved)
            snippetCount = snippets.count
        }
    }

    private func applyPortForward(_ saved: RDPortForward) {
        if let position = index.portForwards[saved.id] {
            guard portForwards[position] != saved else { return }
            portForwards[position] = saved
        } else {
            index.portForwards[saved.id] = portForwards.count
            portForwards.append(saved)
            portForwardCount = portForwards.count
        }
    }

    private func applyFolder(_ saved: RDFolder) {
        // A record of another platform's, restored from a backup, is not listed.
        guard !Self.listed([saved]).isEmpty else { return }
        var updated = folders
        if let position = index.folders[saved.id] {
            guard updated[position] != saved else { return }
            updated[position] = saved
        } else {
            updated.append(saved)
        }
        folders = Self.sorted(updated)
        index.folders = Self.positions(of: folders)
        let nonEmpty = !folders.isEmpty
        if nonEmpty != hasFolders { hasFolders = nonEmpty }
    }

    private func persist<T: StoredRecord>(_ record: T, known: T?, apply: (T) -> Void) -> Bool {
        do {
            let saved = try storage.save(record, known: known)
            apply(saved)
            return true
        } catch {
            Logger.database.errorFile("saving \(public: T.tableName) \(record.id) failed: \(error)")
            return false
        }
    }

    private func update<T: StoredRecord>(
        _: T.Type,
        id: UUID,
        known: T?,
        apply: (T) -> Void,
        _ change: (inout T) -> Void
    ) -> T? {
        do {
            guard let saved = try storage.update(T.self, id: id, known: known, change) else { return nil }
            apply(saved)
            return saved
        } catch {
            Logger.database.errorFile("updating \(public: T.tableName) \(id) failed: \(error)")
            return nil
        }
    }

    @discardableResult
    private func remove<T: StoredRecord>(
        _: T.Type,
        ids: [UUID],
        idSet: Set<UUID>,
        from list: inout [T],
        positions: inout [UUID: Int]
    ) -> Bool {
        guard !idSet.isEmpty else { return false }
        do {
            try storage.delete(T.self, ids: ids)
            list.removeAll { idSet.contains($0.id) }
            positions = Self.positions(of: list)
            return true
        } catch {
            Logger.database.errorFile("deleting from \(public: T.tableName) failed: \(error)")
            return false
        }
    }

    /// The first position of each id, as `first(where:)` would find it.
    nonisolated static func positions<T: Identifiable>(of records: [T]) -> [T.ID: Int] {
        var positions = [T.ID: Int](minimumCapacity: records.count)
        for (index, record) in records.enumerated() where positions[record.id] == nil {
            positions[record.id] = index
        }
        return positions
    }

    nonisolated static func usage(of machines: [RDMachine]) -> [RDIdentity.ID: Int] {
        var usage: [RDIdentity.ID: Int] = [:]
        for case let identity? in machines.lazy.map(\.associatedIdentity) {
            usage[identity, default: 0] += 1
        }
        return usage
    }

    /// The servers this platform lists. iOS has no UU Remote: UU devices
    /// (and servers reached only through it) stay in the database and in
    /// sync for the Mac, but are not listed.
    nonisolated static func listed(_ machines: [RDMachine]) -> [RDMachine] {
        #if os(macOS)
            machines
        #else
            machines.filter { !$0.isUURemoteDevice && $0.transport != .uuRemote }
        #endif
    }

    /// The folders this platform lists: on iOS, not a UU Remote account's.
    nonisolated static func listed(_ folders: [RDFolder]) -> [RDFolder] {
        #if os(macOS)
            folders
        #else
            folders.filter { !$0.isLinked }
        #endif
    }

    nonisolated static func sorted(_ folders: [RDFolder]) -> [RDFolder] {
        folders.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

// MARK: - Off the main actor

/// What code off the main actor reads of the shared store's servers and
/// identities: a copy kept in step with them, so a lookup (made from a
/// view's body too) costs no database read and no keychain query.
struct WorkerSnapshot: Sendable {
    var machines: [RDMachine.ID: RDMachine] = [:]
    var identities: [RDIdentity.ID: RDIdentity] = [:]
}

extension RayonStore {
    nonisolated static let workerSnapshot = Mutex(WorkerSnapshot())

    private func syncWorkerSnapshot() {
        guard publishesWorkerSnapshot else { return }
        let snapshot = WorkerSnapshot(
            machines: Dictionary(machines.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }),
            identities: Dictionary(identities.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        )
        Self.workerSnapshot.withLock { $0 = snapshot }
    }
}

/// Code off the main actor cannot reach `shared`; it reads its snapshot.
public extension RayonStore {
    nonisolated static func workerMachine(for id: RDMachine.ID) -> RDMachine? {
        workerSnapshot.withLock { $0.machines[id] }
    }

    /// The identity the server signs in with.
    nonisolated static func workerAssociatedIdentity(for machine: RDMachine) -> RDIdentity? {
        guard let id = machine.associatedIdentity else { return nil }
        return workerSnapshot.withLock { $0.identities[id] }
    }

    /// `identitiesForAutoAuth`.
    nonisolated static var workerIdentitiesForAutoAuth: [RDIdentity] {
        Self.autoAuth(workerSnapshot.withLock { Array($0.identities.values) })
    }
}
