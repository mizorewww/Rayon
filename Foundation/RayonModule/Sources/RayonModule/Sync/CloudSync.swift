//
//  CloudSync.swift
//  RayonModule
//
//  iCloud sync with CKSyncEngine, after FlowDown's: records go to a zone of
//  the user's private CloudKit database one by one, as they change; the
//  upload queue in the database says what is still to send, and records
//  from other devices are merged by the time they were changed. Nothing is
//  sent or taken for kinds of records the user leaves out.
//

import CloudKit
import Foundation
import Logger

public actor CloudSync {
    public static let containerIdentifier = "iCloud.me.mizorewww.rayon"
    public static let shared = CloudSync(storage: .shared)


    public enum Status: Equatable, Sendable {
        case off
        /// The build is not signed for iCloud.
        case unavailable
        /// No iCloud account is signed in, or it cannot be used now.
        case noAccount
        /// The iCloud account was signed out or changed: nothing is sent
        /// until the user agrees to sync this device's data with the one
        /// signed in now.
        case accountChanged
        case syncing
        case idle(lastSync: Date?)
        case failed(String)
    }

    /// Posted on the main thread with the new `Status` as the object.
    public static let statusDidChange = Notification.Name("me.mizorewww.rayon.sync.statusDidChange")

    private let storage: RayonStorage
    private var engine: CKSyncEngine?
    private var preferences = CloudSyncPreferences()
    private var lastSync: Date?
    /// Set while `syncNow` runs, which reports the outcome of its whole
    /// round itself.
    private var isSyncingNow = false
    /// Why iCloud refused a record in the last batch sent, until one goes
    /// through whole.
    private var refusal: String?
    private var observer: (any NSObjectProtocol)?
    /// Records fetched from iCloud that could not be merged here (the
    /// keychain locked, say), by record name; fetched and merged again
    /// after each fetch. The engine's change token is past them already.
    private(set) var failedMerges: Set<String>
    private let retryURL: URL

    init(storage: RayonStorage) {
        self.storage = storage
        retryURL = storage.databaseURL.deletingLastPathComponent().appendingPathComponent("sync-retry.json")
        failedMerges = (try? JSONDecoder().decode(Set<String>.self, from: Data(contentsOf: retryURL))) ?? []
    }

    private var stateURL: URL {
        storage.databaseURL.deletingLastPathComponent().appendingPathComponent("sync-state.json")
    }

    /// The tables the engine state was built with: records of any other
    /// table it fetched were dropped.
    private var scopesURL: URL {
        storage.databaseURL.deletingLastPathComponent().appendingPathComponent("sync-scopes.json")
    }

    /// Present while sync waits for the user after an account change; it
    /// outlives a relaunch, so the new account never gets the data unasked.
    private var accountChangeURL: URL {
        storage.databaseURL.deletingLastPathComponent().appendingPathComponent("sync-account-changed")
    }

    var isPausedForAccountChange: Bool {
        FileManager.default.fileExists(atPath: accountChangeURL.path)
    }

    /// Whether this build may use CloudKit: without the entitlement,
    /// touching a container ends the app.
    public nonisolated static var isAvailable: Bool {
        #if os(macOS)
            guard let task = SecTaskCreateFromSelf(nil),
                  let services = SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-services" as CFString, nil) as? [String]
            else { return false }
            return services.contains("CloudKit")
        #else
            // A build installed with a provisioning profile (development,
            // ad hoc) has iCloud only when the profile grants the container;
            // one from the App Store carries no profile and always has.
            guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
                  let data = try? Data(contentsOf: url)
            else { return true }
            return data.range(of: Data(containerIdentifier.utf8)) != nil
        #endif
    }

    // MARK: - Turning it on and off

    /// Follows the preferences: starts, stops or changes what is synced.
    public func apply(_ new: CloudSyncPreferences) async {
        let old = preferences
        preferences = new
        guard new.isOn else {
            stop()
            // What iCloud has is forgotten; what is queued stays, so a
            // deletion made while off still reaches iCloud. With no engine
            // state, turning sync on starts as a sign-in, which queues
            // everything again.
            storage.removeAllSystemFields()
            saveState(nil)
            // Turning sync on again is the user's choice of this account.
            try? FileManager.default.removeItem(at: accountChangeURL)
            publish(.off)
            return
        }
        guard !isPausedForAccountChange else {
            publish(.accountChanged)
            return
        }
        guard Self.isAvailable else {
            publish(.unavailable)
            return
        }
        // Its engine state lies beside the database: until that opens, the
        // engine would start over without it. `CloudSyncModel` applies the
        // preferences again once it does.
        guard storage.openIfNeeded() else {
            publish(.failed(storage.openProblem ?? String(localized: "The database cannot be opened.", bundle: .module)))
            return
        }
        let tables = new.syncedTables
        if Self.needsRefetch(covered: loadScopes(), syncing: tables) {
            // A kind let in again: what other devices changed while it was
            // left out came and was dropped, and the engine's change token
            // is past it. Everything is fetched again, and what is here
            // goes out on top of it.
            Logger.syncEngine.infoFile("sync scopes widened; fetching everything again")
            stop()
            saveState(nil)
            storage.removeAllSystemFields()
        }
        saveScopes(tables)
        if engine == nil {
            start()
        } else if new != old {
            scheduleUploads()
        }
        await syncNow()
    }

    /// Whether the engine state, built while only `covered` synced (nil:
    /// unknown, or none yet), lacks changes of a table that syncs now.
    static func needsRefetch(covered: Set<String>?, syncing: Set<String>) -> Bool {
        guard let covered else { return false }
        return !syncing.isSubset(of: covered)
    }

    private func start() {
        var configuration = CKSyncEngine.Configuration(
            database: CKContainer(identifier: Self.containerIdentifier).privateCloudDatabase,
            stateSerialization: loadState(),
            delegate: self
        )
        configuration.automaticallySync = true
        let engine = CKSyncEngine(configuration)
        self.engine = engine
        engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: CloudRecordCoding.zoneID))])
        observer = NotificationCenter.default.addObserver(
            forName: RayonStorage.didQueueChanges,
            object: storage,
            queue: nil
        ) { [weak self] _ in
            Task { await self?.scheduleUploads() }
        }
        scheduleUploads()
        Logger.syncEngine.infoFile("sync started")
    }

    private func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine = nil
        refusal = nil
    }

    /// Deletes what Rayon keeps in iCloud and stops syncing here; what is
    /// on this device stays. A device still syncing puts its own back.
    public func deleteCloudData() async throws {
        guard Self.isAvailable else { throw CKError(.notAuthenticated) }
        stop()
        publish(.syncing)
        do {
            try await CKContainer(identifier: Self.containerIdentifier).privateCloudDatabase
                .deleteRecordZone(withID: CloudRecordCoding.zoneID)
        } catch let error as CKError where error.code == .zoneNotFound {
            // Nothing there.
        } catch {
            // Sync stays on: without its engine back, Sync Now and every
            // change would do nothing until the next launch.
            if preferences.isOn { start() }
            publish(.failed(error.localizedDescription))
            throw error
        }
        preferences.isOn = false
        storage.removeAllSystemFields()
        saveState(nil)
        publish(.off)
    }

    /// After an account change, the user's go-ahead: this device's data is
    /// merged with what the account signed in now has, and sent to it.
    public func resumeWithCurrentAccount() async {
        try? FileManager.default.removeItem(at: accountChangeURL)
        // Without engine state the engine starts as a sign-in, which
        // queues everything.
        await apply(preferences)
    }

    /// Another account, or none, is signed in: what the last one had seen
    /// is forgotten, and sync stops until the user says to go on, rather
    /// than sending every server, password and key to whoever signed in.
    func pauseForAccountChange() {
        Logger.syncEngine.infoFile("iCloud account changed; sync paused until the user resumes it")
        stop()
        storage.removeAllSystemFields()
        saveState(nil)
        FileManager.default.createFile(atPath: accountChangeURL.path, contents: nil)
        publish(.accountChanged)
    }

    /// Fetches and sends now, instead of when the system gets to it.
    public func syncNow() async {
        guard let engine else { return }
        // Signed out, the engine waits for a sign-in, which it reports as
        // an account change; fetching now would only fail.
        let available = await (try? CKContainer(identifier: Self.containerIdentifier).accountStatus()) == .available
        // Sync may have been turned off, or started afresh, while this
        // waited: that engine's outcome is no longer the status.
        guard engine === self.engine else { return }
        guard available else {
            publish(.noAccount)
            return
        }
        publish(.syncing)
        isSyncingNow = true
        defer { isSyncingNow = false }
        do {
            try await engine.fetchChanges()
            // The engine lets go of what iCloud refused (its storage full,
            // say); it is still queued, and may go through now.
            scheduleUploads()
            try await engine.sendChanges()
            guard engine === self.engine else { return }
            publishOutcome()
        } catch {
            Logger.syncEngine.errorFile("sync failed: \(error)")
            guard engine === self.engine else { return }
            let refused = (error as? CKError)?.code == .partialFailure ? refusal : nil
            publish(.failed(refused ?? error.localizedDescription))
        }
    }

    /// Something was exchanged with iCloud: when, or what it refused.
    private func publishOutcome() {
        if let refusal {
            publish(.failed(refusal))
        } else {
            lastSync = Date()
            publish(.idle(lastSync: lastSync))
        }
    }

    // MARK: - State

    private func readJSON<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private func writeJSON(_ value: some Encodable, to url: URL) {
        do {
            try JSONEncoder().encode(value).write(to: url, options: .atomic)
        } catch {
            Logger.syncEngine.errorFile("cloud sync state write failed (\(public: url.lastPathComponent)): \(error)")
        }
    }

    private func loadState() -> CKSyncEngine.State.Serialization? {
        readJSON(CKSyncEngine.State.Serialization.self, from: stateURL)
    }

    private func loadScopes() -> Set<String>? {
        guard FileManager.default.fileExists(atPath: stateURL.path) else { return nil }
        return readJSON(Set<String>.self, from: scopesURL)
    }

    private func saveScopes(_ tables: Set<String>) {
        writeJSON(tables, to: scopesURL)
    }

    private func saveState(_ state: CKSyncEngine.State.Serialization?) {
        guard let state else {
            // Without a change token everything is fetched again, the
            // records that failed to merge among it.
            try? FileManager.default.removeItem(at: stateURL)
            try? FileManager.default.removeItem(at: scopesURL)
            setFailedMerges([])
            return
        }
        writeJSON(state, to: stateURL)
    }

    private func setFailedMerges(_ names: Set<String>) {
        guard names != failedMerges else { return }
        failedMerges = names
        if names.isEmpty {
            try? FileManager.default.removeItem(at: retryURL)
        } else {
            writeJSON(names, to: retryURL)
        }
    }

    private func publish(_ status: Status) {
        Task { @MainActor in
            NotificationCenter.default.post(name: Self.statusDidChange, object: status)
        }
    }

    // MARK: - Sending

    /// Tells the engine about every queued change of a kind that syncs,
    /// and takes back what it holds of kinds that no longer do: their
    /// changes stay queued here, for when they sync again.
    private func scheduleUploads() {
        guard let engine else { return }
        let excluded = engine.state.pendingRecordZoneChanges.filter { !syncs($0) }
        if !excluded.isEmpty { engine.state.remove(pendingRecordZoneChanges: excluded) }
        let pending = Set(engine.state.pendingRecordZoneChanges)
        let changes = storage.pendingUploads()
            .filter { preferences.syncs(table: $0.tableName) }
            .map { CKSyncEngine.PendingRecordZoneChange.saveRecord(CloudRecordCoding.recordID(table: $0.tableName, id: $0.objectId)) }
            .filter { !pending.contains($0) }
        guard !changes.isEmpty else { return }
        engine.state.add(pendingRecordZoneChanges: changes)
    }

    private func syncs(_ change: CKSyncEngine.PendingRecordZoneChange) -> Bool {
        switch change {
        case let .saveRecord(id), let .deleteRecord(id): syncs(id)
        @unknown default: false
        }
    }

    private func syncs(_ id: CKRecord.ID) -> Bool {
        RayonStorage.parse(recordName: id.recordName).map { preferences.syncs(table: $0.table) } ?? false
    }

    /// Of the changes the engine holds, those no longer in the upload queue:
    /// a fetch since they were handed over showed that iCloud has them.
    func settled(_ changes: [CKSyncEngine.PendingRecordZoneChange]) -> [CKSyncEngine.PendingRecordZoneChange] {
        let queued = Set(storage.pendingUploads().map { RayonStorage.recordName(table: $0.tableName, id: $0.objectId) })
        return changes.filter { change in
            guard case let .saveRecord(id) = change else { return false }
            return !queued.contains(id.recordName)
        }
    }

    func ckRecord(for id: CKRecord.ID) -> CKRecord? {
        // A kind left out after its change was handed to the engine.
        guard syncs(id), let record = storage.recordToSend(named: id.recordName)
        else { return nil }
        // Sending it would send its secrets as empty, and every device
        // would clear its own. It stays queued until they can be read.
        guard !record.secretsUnread else {
            Logger.syncEngine.errorFile("not sending \(public: id.recordName): its secrets cannot be read now")
            return nil
        }
        func encode<T: StoredRecord>(_ record: T) -> CKRecord? {
            do {
                return try CloudRecordCoding.ckRecord(for: record, systemFields: storage.systemFields(for: id.recordName))
            } catch {
                Logger.syncEngine.errorFile("not sending \(public: id.recordName): \(error)")
                return nil
            }
        }
        return encode(record)
    }

    // MARK: - Receiving

    /// Writes a record from iCloud here, when its kind syncs; whether
    /// that changed what is here. Its system fields are kept only once it
    /// is merged: with them, the version here would be sent over the one it
    /// failed to take. One that fails is merged again later.
    func receive(_ ck: CKRecord) -> Bool {
        receiveBatch(modifications: [ck], deletions: [])
    }

    @discardableResult
    func receiveBatch(modifications: [CKRecord], deletions: [CKRecord.ID]) -> Bool {
        guard !modifications.isEmpty || !deletions.isEmpty else { return false }
        var cleared: Set<String> = []
        var failed: Set<String> = []
        var changed = false
        do {
            try storage.withSyncTransaction { tx in
                for ck in modifications {
                    let name = ck.recordID.recordName
                    guard let (table, _) = RayonStorage.parse(recordName: name),
                          preferences.syncs(table: table)
                    else {
                        cleared.insert(name)
                        continue
                    }
                    do {
                        let record = try CloudRecordCoding.decode(ck)
                        func merge<T: StoredRecord>(_ record: T) throws -> Bool {
                            try tx.mergeRemote(record) == .tookRemote
                        }
                        let took = try merge(record)
                        tx.setSystemFields(CloudRecordCoding.encode(systemFields: ck), for: name)
                        cleared.insert(name)
                        changed = took || changed
                    } catch {
                        Logger.syncEngine.errorFile("could not take \(public: name), retrying after the next fetch: \(error)")
                        failed.insert(name)
                    }
                }
                for recordID in deletions {
                    let name = recordID.recordName
                    guard let (table, id) = RayonStorage.parse(recordName: name),
                          preferences.syncs(table: table)
                    else { continue }
                    tx.removeForSync(table: table, id: id)
                    cleared.insert(name)
                    changed = true
                }
            }
        } catch {
            for ck in modifications {
                let name = ck.recordID.recordName
                if let (table, _) = RayonStorage.parse(recordName: name), preferences.syncs(table: table) {
                    Logger.syncEngine.errorFile("could not take \(public: name), retrying after the next fetch: \(error)")
                    failed.insert(name)
                }
            }
            changed = false
        }
        setFailedMerges(failedMerges.subtracting(cleared).union(failed))
        return changed
    }

    /// Fetches the records that failed to merge and merges them again, in
    /// requests of at most 400 records, as many as CloudKit takes at once.
    func retryFailedMerges(
        fetch: @Sendable ([CKRecord.ID]) async throws -> [CKRecord.ID: Result<CKRecord, any Error>]
    ) async {
        let names = Array(failedMerges)
        var changed = false
        for start in stride(from: 0, to: names.count, by: 400) {
            let ids = names[start ..< min(start + 400, names.count)].map { CKRecord.ID(recordName: $0, zoneID: CloudRecordCoding.zoneID) }
            let results: [CKRecord.ID: Result<CKRecord, any Error>]
            do {
                results = try await fetch(ids)
            } catch {
                Logger.syncEngine.errorFile("fetching records to merge again failed: \(error)")
                break
            }
            var fetched: [CKRecord] = []
            var missing: Set<String> = []
            for (id, result) in results {
                switch result {
                case let .success(record):
                    fetched.append(record)
                case let .failure(error as CKError) where error.code == .unknownItem:
                    // Deleted there since: the deletion comes with a fetch.
                    missing.insert(id.recordName)
                case .failure:
                    break
                }
            }
            if !missing.isEmpty {
                setFailedMerges(failedMerges.subtracting(missing))
            }
            changed = receiveBatch(modifications: fetched, deletions: []) || changed
        }
        if changed { notifyMerged() }
    }

    private func notifyMerged() {
        Task { @MainActor in
            NotificationCenter.default.post(name: RayonStorage.didMergeRemoteChanges, object: nil)
        }
    }

    // MARK: - Events

    func handle(_ event: CKSyncEngine.Event, engine: CKSyncEngine) {
        switch event {
        case let .stateUpdate(update):
            saveState(update.stateSerialization)

        case let .accountChange(change):
            switch change.changeType {
            case .signIn:
                try? storage.enqueueEverything()
                // Detached: a task started here inherits the engine's marker
                // of this callback, and fetchChanges awaited under it traps
                // ("Cannot await a call into CKSyncEngine from within a
                // delegate callback"). An engine without saved state, as on
                // the first launch after 2.8, starts with this event.
                Task.detached { await self.syncNow() }
            case .signOut, .switchAccounts:
                pauseForAccountChange()
            @unknown default:
                break
            }

        case let .fetchedDatabaseChanges(changes):
            for deletion in changes.deletions where deletion.zoneID == CloudRecordCoding.zoneID {
                // The zone was deleted (iCloud data removed in Settings):
                // what is here goes up again into a new one.
                storage.removeAllSystemFields()
                engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: CloudRecordCoding.zoneID))])
                try? storage.enqueueEverything()
            }

        case .didFetchChanges:
            let database = engine.database
            Task { await retryFailedMerges { try await database.records(for: $0) } }

        case let .fetchedRecordZoneChanges(changes):
            let changed = receiveBatch(
                modifications: changes.modifications.map(\.record),
                deletions: changes.deletions.map(\.recordID)
            )
            if changed { notifyMerged() }

        // The engine syncs by itself too, as changes come and go: the
        // status follows it. A round that found nothing says nothing.
        case let .didFetchRecordZoneChanges(fetched):
            if fetched.error == nil, !isSyncingNow { publishOutcome() }

        case let .sentRecordZoneChanges(sent):
            storage.recordSentRecords(sent.savedRecords.map { record in
                let sentModified = (record[CloudRecordCoding.Field.modified] as? Int64)
                    .map { Date(timeIntervalSince1970: TimeInterval($0) / 1000) }
                return (
                    recordName: record.recordID.recordName,
                    systemFields: CloudRecordCoding.encode(systemFields: record),
                    sentModified: sentModified
                )
            })
            var retry: [CKSyncEngine.PendingRecordZoneChange] = []
            refusal = nil
            var zoneMissing = false
            var changed = false
            for failure in sent.failedRecordSaves {
                let id = failure.record.recordID
                switch failure.error.code {
                case .serverRecordChanged:
                    // Another device saved it first: merge theirs, and send
                    // ours again on top of it if ours is newer. Theirs not
                    // merged, ours waits, or it would replace theirs.
                    if let server = failure.error.serverRecord {
                        changed = receive(server) || changed
                        if !failedMerges.contains(id.recordName) { retry.append(.saveRecord(id)) }
                    }
                case .zoneNotFound:
                    zoneMissing = true
                    retry.append(.saveRecord(id))
                case .unknownItem:
                    storage.setSystemFields(nil, for: id.recordName)
                    retry.append(.saveRecord(id))
                case .networkFailure, .networkUnavailable, .zoneBusy, .serviceUnavailable,
                     .notAuthenticated, .operationCancelled, .requestRateLimited:
                    break
                default:
                    Logger.syncEngine.errorFile("iCloud refused \(public: id.recordName): \(failure.error)")
                    refusal = failure.error.localizedDescription
                }
            }
            if zoneMissing {
                engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: CloudRecordCoding.zoneID))])
            }
            // Only these: a record left out above waits for its merge, and
            // the engine keeps and retries transient failures itself.
            if !retry.isEmpty {
                engine.state.add(pendingRecordZoneChanges: retry)
            }
            if changed { notifyMerged() }
            if !isSyncingNow, refusal != nil || !sent.savedRecords.isEmpty { publishOutcome() }

        default:
            break
        }
    }

    func nextBatch(_ context: CKSyncEngine.SendChangesContext, engine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        let settled = settled(engine.state.pendingRecordZoneChanges)
        if !settled.isEmpty { engine.state.remove(pendingRecordZoneChanges: settled) }
        let changes = engine.state.pendingRecordZoneChanges.filter { context.options.scope.contains($0) && syncs($0) }
        guard !changes.isEmpty else { return nil }
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: changes) { id in
            await self.ckRecord(for: id)
        }
    }
}

extension CloudSync: CKSyncEngineDelegate {
    public func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        // An engine stopped (sync turned off, or started afresh) may still
        // deliver; its state must not be saved over the current one.
        guard syncEngine === engine else { return }
        handle(event, engine: syncEngine)
    }

    public func nextRecordZoneChangeBatch(
        _ context: CKSyncEngine.SendChangesContext,
        syncEngine: CKSyncEngine
    ) async -> CKSyncEngine.RecordZoneChangeBatch? {
        guard syncEngine === engine else { return nil }
        return await nextBatch(context, engine: syncEngine)
    }
}
