//
//  Storage.swift
//  RayonModule
//
//  The database: one WCDB (SQLite) file with a table per kind of record,
//  migrated one schema version at a time (`PRAGMA user_version`), after
//  FlowDown's Storage. Thread-safe; the main-actor `RayonStore` publishes
//  what it holds to the interface.
//

import Foundation
import Synchronization
import Logger
@preconcurrency import WCDBSwift

public final class RayonStorage: Sendable {
    /// How long a deleted record is remembered, so that a device that has
    /// not synced for a while learns of the deletion instead of bringing the
    /// record back.
    static let tombstoneLifetime: TimeInterval = 60 * 60 * 24 * 30


    public static let shared: RayonStorage = open(at: defaultDatabaseURL)

    let db: Database
    let secrets: SecretStore
    /// Saves, deletions and merges from iCloud one at a time: each reads the
    /// record, decides, then writes it and its secrets, and must not do so
    /// on a version another one is replacing.
    let writes = Mutex(())
    public let databaseURL: URL
    /// Why the app's own database is not the one open (a newer version's).
    private let replacedProblem: String?
    /// Whether the database is still to open: it could not be at launch.
    private let isClosed: Mutex<Bool>

    /// Posted when a database that could not be opened at launch opened.
    public static let didOpen = Notification.Name("me.mizorewww.rayon.storage.didOpen")

    public convenience init(databaseURL: URL, secrets: SecretStore = .shared) throws {
        try self.init(databaseURL: databaseURL, secrets: secrets, openProblem: nil)
    }

    convenience init(databaseURL: URL, secrets: SecretStore = .shared, openProblem: String?) throws {
        self.init(unopenedAt: databaseURL, secrets: secrets, replacedProblem: openProblem, closed: false)
        try prepare()
    }

    private init(unopenedAt url: URL, secrets: SecretStore, replacedProblem: String?, closed: Bool) {
        databaseURL = url
        self.replacedProblem = replacedProblem
        isClosed = Mutex(closed)
        self.secrets = secrets
        db = Database(at: url.path)
        db.setAutoBackup(enable: true)
    }

    private func prepare() throws {
        try FileManager.default.createDirectory(
            at: databaseURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try DBMigration.migrate(db)
    }

    /// Why the app's own database is not open, when it is not; the apps
    /// tell the user.
    public var openProblem: String? {
        if let replacedProblem { return replacedProblem }
        guard isClosed.withLock({ $0 }) else { return nil }
        return String(localized: "Rayon cannot open its database right now, so your servers are not shown. Nothing was changed: they appear once it opens.", bundle: .module)
    }

    /// Opens the database `open(at:)` could not, if it can now; whether it
    /// is open. Reading the records tries it, so the store reading them
    /// again (once the device is unlocked) is all it takes.
    @discardableResult
    public func openIfNeeded() -> Bool {
        let opened: Bool? = isClosed.withLock { closed in
            guard closed else { return nil }
            guard (try? prepare()) != nil else { return false }
            closed = false
            return true
        }
        guard let opened else { return true }
        if opened {
            Logger.database.infoFile("opened the database at \(private: databaseURL.path)")
            NotificationCenter.default.post(name: Self.didOpen, object: self)
        }
        return opened
    }

    struct Closed: LocalizedError {
        let errorDescription: String?
    }

    /// Writes wait for the database to open: one not migrated yet must not
    /// take rows.
    func requireOpen() throws {
        guard openIfNeeded() else { throw Closed(errorDescription: openProblem) }
    }

    /// Where the app keeps its database: its own Application Support folder,
    /// apart for the Debug and Release builds of the Mac app.
    public static var defaultDatabaseURL: URL {
        URL.applicationSupportDirectory
            .appending(path: Bundle.main.bundleIdentifier ?? "me.mizorewww.rayon", directoryHint: .isDirectory)
            .appending(path: "Storage", directoryHint: .isDirectory)
            .appending(path: "database.db")
    }

    /// Whether the error says the file is damaged (SQLite's CORRUPT and
    /// NOTADB): only then is it moved aside.
    static func isDamage(_ error: any Error) -> Bool {
        guard let error = error as? WCDBError else { return false }
        return error.code == .Corrupt || error.code == .NotADatabase
    }

    /// A damaged database is moved aside, kept for recovery, and a new one
    /// is made in its place. One a newer Rayon wrote is left as it is, for
    /// that version, and this one runs on an empty database that is not
    /// kept. One that cannot be opened for any other reason (protected
    /// data unavailable, when iOS launches the app in the background before
    /// the first unlock; permissions; a full disk) is left as it is too,
    /// and opened once it can be (`openIfNeeded`).
    static func open(at url: URL, secrets: SecretStore = .shared) -> RayonStorage {
        do {
            return try RayonStorage(databaseURL: url, secrets: secrets)
        } catch let error as DBMigration.NewerSchema {
            Logger.database.errorFile("the database at \(private: url.path) is newer: \(error)")
            let scratch = FileManager.default.temporaryDirectory
                .appending(path: "rayon-\(UUID().uuidString)", directoryHint: .isDirectory)
                .appending(path: "database.db")
            do {
                return try RayonStorage(
                    databaseURL: scratch,
                    secrets: secrets,
                    openProblem: String(localized: "Your servers were last saved by a newer version of Rayon, so this one cannot open them. Update Rayon to see them; nothing changed until then is kept.", bundle: .module)
                )
            } catch {
                fatalError("unable to create a database at \(scratch.path): \(error)")
            }
        } catch where isDamage(error) {
            Logger.database.errorFile("the database at \(private: url.path) is damaged: \(error)")
            let aside = url.deletingPathExtension()
                .appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970)).db")
            try? FileManager.default.moveItem(at: url, to: aside)
            do {
                return try RayonStorage(databaseURL: url, secrets: secrets)
            } catch {
                fatalError("unable to create a database at \(url.path): \(error)")
            }
        } catch {
            Logger.database.errorFile("unable to open the database at \(private: url.path) for now: \(error)")
            return RayonStorage(unopenedAt: url, secrets: secrets, replacedProblem: nil, closed: true)
        }
    }

    /// Closes the database; nothing is read or written after.
    func close() {
        db.close()
    }
}

// MARK: - Records

private let idColumn = Column(named: "id")
private let removedColumn = Column(named: "removed")
private let modifiedColumn = Column(named: "modified")

public extension RayonStorage {
    /// Every record of the kind that is not deleted.
    func records<T: StoredRecord>(_: T.Type) -> [T] {
        guard openIfNeeded() else { return [] }
        let batch = T.Secrets.self == NoSecrets.self ? nil : loadSecretBatch()
        return records(T.self, secretBatch: batch)
    }

    func record<T: StoredRecord>(_: T.Type, id: UUID) -> T? {
        guard let row = row(T.self, id: id), !row.removed else { return nil }
        return withSecrets(row)
    }

    /// Writes the record. A change to what syncs marks it changed (now,
    /// unless `changed` says when) and queues it for iCloud; a change to this
    /// device's own fields alone does neither. Returns the record as written.
    @discardableResult
    func save<T: StoredRecord>(_ record: T, changed: Date? = nil) throws -> T {
        try save(record, known: nil, changed: changed)
    }

    @discardableResult
    internal func save<T: StoredRecord>(_ record: T, known: T?, changed: Date? = nil) throws -> T {
        try requireOpen()
        return try writes.withLock { _ in
            let existing = resolvedExisting(T.self, id: record.id, known: known)
            return try saveLocked(record, existing: existing, changed: changed)
        }
    }

    private func saveLocked<T: StoredRecord>(_ record: T, existing: T?, changed: Date?) throws -> T {
        var record = record
        if record.secretsUnread {
            if record.secrets != T.Secrets() {
                // New ones typed in: they are written.
                record.secretsUnread = false
            } else if let existing, !existing.removed {
                // Nothing typed in their place: the keychain's stay, read
                // now if it gives them.
                record.secrets = existing.secrets
                record.secretsUnread = existing.secretsUnread
            } else {
                return try insertWithoutSecrets(record, after: existing)
            }
        }
        if let existing, !existing.removed, !record.differsInSyncedContent(from: existing) {
            record.modified = existing.modified
            record.removed = false
            try db.insertOrReplace([record], intoTable: T.tableName)
            return record
        }
        record.modified = Self.stamp(changed ?? Date(), after: existing)
        record.removed = false
        let secretsUnchanged = if let existing, !existing.removed, !existing.secretsUnread, !record.secretsUnread {
            record.secrets == existing.secrets
        } else {
            false
        }
        let present = secretsUnchanged ? nil : try writeSecrets(of: record)
        try db.run(transaction: { handle in
            try handle.insertOrReplace([record], intoTable: T.tableName)
            try self.notePresence(present, of: record, handle: handle)
            try self.enqueueUpload(T.self, id: record.id, modified: record.modified, handle: handle)
        })
        NotificationCenter.default.post(name: Self.didQueueChanges, object: self)
        return record
    }

    /// Changes the record as the database has it now, not as a copy read
    /// earlier has it: a change merged from another device in between is
    /// kept, where saving the copy would undo it. Returns the record as
    /// written; nil when there is none.
    @discardableResult
    func update<T: StoredRecord>(_: T.Type, id: UUID, _ change: (inout T) throws -> Void) throws -> T? {
        try update(T.self, id: id, known: nil, change)
    }

    @discardableResult
    internal func update<T: StoredRecord>(_: T.Type, id: UUID, known: T?, _ change: (inout T) throws -> Void) throws -> T? {
        try requireOpen()
        return try writes.withLock { _ in
            guard let current = resolvedExisting(T.self, id: id, known: known), !current.removed else { return nil }
            var record = current
            try change(&record)
            guard record != current else { return current }
            return try saveLocked(record, existing: current, changed: nil)
        }
    }

    /// A copy of a record from elsewhere whose secrets did not come with it
    /// (a backup made without them), new here: they are missing, not empty.
    /// The keychain is left alone and the record reads as unread, so it is
    /// not sent until they are known. It keeps the time of the version it
    /// copies: that version, coming from a device that has the secrets, is
    /// then the same change and fills them in, instead of an older one this
    /// copy would win over everywhere with its secrets empty.
    private func insertWithoutSecrets<T: StoredRecord>(_ record: T, after existing: T?) throws -> T {
        var record = record
        record.modified = Self.stamp(record.modified, after: existing)
        record.removed = false
        try db.run(transaction: { handle in
            try handle.insertOrReplace([record], intoTable: T.tableName)
            try self.notePresence(true, of: record, handle: handle)
            try self.enqueueUpload(T.self, id: record.id, modified: record.modified, handle: handle)
        })
        NotificationCenter.default.post(name: Self.didQueueChanges, object: self)
        return record
    }

    /// Marks the records deleted, forgets their secrets and queues the
    /// deletions for iCloud.
    func delete<T: StoredRecord>(_: T.Type, ids: [UUID]) throws {
        try requireOpen()
        try writes.withLock { _ in try deleteLocked(T.self, ids: ids) }
    }

    private func deleteLocked<T: StoredRecord>(_: T.Type, ids: [UUID]) throws {
        let now = Date()
        var deleted: [T] = []
        for id in ids {
            guard var row = row(T.self, id: id), !row.removed else { continue }
            row.modified = Self.stamp(now, after: row)
            row.removed = true
            row.secrets = .init()
            deleted.append(row)
        }
        guard !deleted.isEmpty else { return }
        try db.run(transaction: { handle in
            try handle.insertOrReplace(deleted, intoTable: T.tableName)
            for row in deleted {
                try self.notePresence(false, of: row, handle: handle)
                try self.enqueueUpload(T.self, id: row.id, modified: row.modified, handle: handle)
            }
        })
        for row in deleted {
            try? secrets.remove(row.secretAccount)
        }
        NotificationCenter.default.post(name: Self.didQueueChanges, object: self)
    }

    /// Forgets the deletions older than the tombstone lifetime that have
    /// nothing left to send.
    func purgeTombstones(now: Date = Date()) {
        let cutoff = now.addingTimeInterval(-Self.tombstoneLifetime)
        for type in Self.recordTypes {
            purgeTombstones(type, before: cutoff)
        }
    }

    private func purgeTombstones<T: StoredRecord>(_: T.Type, before cutoff: Date) {
        let queued = Set(((try? db.getObjects(
            fromTable: UploadQueueEntry.tableName,
            where: UploadQueueEntry.Properties.tableName == T.tableName
        )) as [UploadQueueEntry]?)?.map(\.objectId) ?? [])
        let stale: [T] = (try? db.getObjects(
            fromTable: T.tableName,
            where: removedColumn == true && modifiedColumn < cutoff
        )) ?? []
        let ids = stale.map(\.id).filter { !queued.contains($0) }
        guard !ids.isEmpty else { return }
        try? db.delete(fromTable: T.tableName, where: idColumn.in(ids.map(\.uuidString)))
    }
}

/// Writes for `RayonStorage.insertMissing`, inside its transaction.
final class RecordInserter {
    private let storage: RayonStorage
    let handle: Handle
    /// The keychain items written, to remove if the transaction fails.
    private(set) var secretAccounts: [String] = []

    fileprivate init(storage: RayonStorage, handle: Handle) {
        self.storage = storage
        self.handle = handle
    }

    func insert<T: StoredRecord>(_ record: T, modified: Date) throws {
        let existing: T? = try handle.getObject(fromTable: T.tableName, where: idColumn == record.id.uuidString)
        guard existing == nil else { return }
        var record = record
        record.modified = modified.wholeMilliseconds
        record.removed = false
        if T.Secrets.self != NoSecrets.self, record.secrets != T.Secrets() {
            secretAccounts.append(record.secretAccount)
            try storage.secrets.setValue(record.secrets, for: record.secretAccount)
            try storage.notePresence(true, of: record, handle: handle)
        }
        try handle.insert([record], intoTable: T.tableName)
        try storage.enqueueUpload(T.self, id: record.id, modified: record.modified, handle: handle)
    }
}

extension RayonStorage {
    /// Every kind of record, in the order a backup or a full upload writes
    /// them (folders before the servers in them).
    static let recordTypes: [any StoredRecord.Type] = [
        RDFolder.self, RDIdentity.self, RDMachine.self, RDSnippet.self, RDPortForward.self, RDTerminalSettings.self, RDAppSettings.self,
    ]

    /// Adds records that are not here yet (a deleted one counts as here)
    /// and queues them for iCloud, all in one transaction: when anything
    /// fails, nothing is kept, the secrets written to the keychain included.
    func insertMissing(_ write: (RecordInserter) throws -> Void) throws {
        try requireOpen()
        try writes.withLock { _ in try insertMissingLocked(write) }
    }

    private func insertMissingLocked(_ write: (RecordInserter) throws -> Void) throws {
        var inserter: RecordInserter?
        do {
            try withoutActuallyEscaping(write) { write in
                try db.run(transaction: { handle in
                    let current = RecordInserter(storage: self, handle: handle)
                    inserter = current
                    try write(current)
                })
            }
        } catch {
            for account in inserter?.secretAccounts ?? [] {
                try? secrets.remove(account)
            }
            throw error
        }
        NotificationCenter.default.post(name: Self.didQueueChanges, object: self)
    }

    /// When a change made at `date` counts as made: after the version it
    /// changes, even when that one came from a device whose clock is ahead,
    /// so that the change wins over it everywhere.
    static func stamp<T: StoredRecord>(_ date: Date, after existing: T?) -> Date {
        let date = date.wholeMilliseconds
        guard let existing, existing.modified >= date else { return date }
        return Date(timeIntervalSince1970: TimeInterval(existing.modified.millisecondsSince1970 + 1) / 1000)
    }

    /// The row, deleted or not, without its secrets.
    func row<T: StoredRecord>(_: T.Type, id: UUID, handle: Handle? = nil) -> T? {
        if let handle {
            return try? handle.getObject(fromTable: T.tableName, where: idColumn == id.uuidString)
        }
        return try? db.getObject(fromTable: T.tableName, where: idColumn == id.uuidString)
    }

    /// Reads the current database row and reuses `known`'s in-memory secrets
    /// when the row has not changed since `known` was loaded, avoiding a
    /// keychain round-trip on local-state updates (`lastBanner`, `lastConnection`).
    fileprivate func resolvedExisting<T: StoredRecord>(_: T.Type, id: UUID, known: T?) -> T? {
        guard var current = row(T.self, id: id) else { return nil }
        guard T.Secrets.self != NoSecrets.self, !current.removed else { return current }
        if let known, !known.removed, !known.secretsUnread, known.id == current.id, known.modified == current.modified {
            current.secrets = known.secrets
            return current
        }
        return withSecrets(current)
    }

    struct SecretBatch {
        let items: Result<[String: Data], any Error>
        let presentAccounts: Set<String>
    }

    struct StoreRecordsSnapshot {
        let machines: [RDMachine]
        let identities: [RDIdentity]
        let folders: [RDFolder]
        let snippets: [RDSnippet]
        let portForwards: [RDPortForward]
        let recentConnections: [RecentConnectionRecord]
    }

    /// Loads every table `RayonStore` publishes while sharing one batch
    /// keychain query and one `SecretPresence` query across all secret-bearing tables.
    func loadStoreRecords() -> StoreRecordsSnapshot {
        guard openIfNeeded() else {
            return StoreRecordsSnapshot(
                machines: [], identities: [], folders: [], snippets: [], portForwards: [], recentConnections: []
            )
        }
        let batch = loadSecretBatch()
        return StoreRecordsSnapshot(
            machines: records(RDMachine.self, secretBatch: batch),
            identities: records(RDIdentity.self, secretBatch: batch),
            folders: records(RDFolder.self, secretBatch: nil),
            snippets: records(RDSnippet.self, secretBatch: nil),
            portForwards: records(RDPortForward.self, secretBatch: nil),
            recentConnections: recentConnections()
        )
    }

    func loadSecretBatch() -> SecretBatch {
        let present = Set(((try? db.getObjects(fromTable: SecretPresence.tableName)) as [SecretPresence]?)?.map(\.account) ?? [])
        let items = Result { try secrets.allData() }
        if case let .failure(error) = items {
            Logger.database.errorFile("reading keychain secrets batch failed: \(error)")
        }
        return SecretBatch(items: items, presentAccounts: present)
    }

    func records<T: StoredRecord>(_: T.Type, secretBatch: SecretBatch?) -> [T] {
        let rows: [T]
        do {
            rows = try db.getObjects(fromTable: T.tableName, where: removedColumn == false)
        } catch {
            Logger.database.errorFile("reading \(public: T.tableName) failed: \(error)")
            return []
        }
        guard T.Secrets.self != NoSecrets.self, let secretBatch else { return rows }
        let decoder = JSONDecoder()
        var missingPresence: [SecretPresence] = []
        let hydrated: [T] = rows.map { row in
            guard !row.removed else { return row }
            var row = row
            let account = row.secretAccount
            switch secretBatch.items {
            case let .success(items):
                if let data = items[account] {
                    do {
                        row.secrets = try decoder.decode(T.Secrets.self, from: data)
                        if !secretBatch.presentAccounts.contains(account) {
                            missingPresence.append(SecretPresence(account: account))
                        }
                    } catch {
                        Logger.database.errorFile("reading the secrets of \(public: account) failed: \(error)")
                        row.secretsUnread = true
                    }
                } else if secretBatch.presentAccounts.contains(account) {
                    Logger.database.errorFile("the secrets of \(public: account) are missing from the keychain")
                    row.secretsUnread = true
                }
            case .failure:
                if secretBatch.presentAccounts.contains(account) || secrets.refusedAccounts.contains(account) {
                    row.secretsUnread = true
                }
            }
            return row
        }
        if !missingPresence.isEmpty {
            try? db.insertOrReplace(missingPresence, intoTable: SecretPresence.tableName)
        }
        return hydrated
    }

    /// The row with its secrets from the keychain, or marked unread when
    /// the keychain does not give them.
    func withSecrets<T: StoredRecord>(_ row: T, handle: Handle? = nil) -> T {
        guard T.Secrets.self != NoSecrets.self, !row.removed else { return row }
        var row = row
        do {
            if let value = try secrets.value(T.Secrets.self, for: row.secretAccount) {
                row.secrets = value
                // Rows saved before the database noted this learn it here.
                if !hasSecrets(row, handle: handle) {
                    let entry = [SecretPresence(account: row.secretAccount)]
                    if let handle {
                        try? handle.insertOrReplace(entry, intoTable: SecretPresence.tableName)
                    } else {
                        try? db.insertOrReplace(entry, intoTable: SecretPresence.tableName)
                    }
                }
            } else if hasSecrets(row, handle: handle) {
                Logger.database.errorFile("the secrets of \(public: row.secretAccount) are missing from the keychain")
                row.secretsUnread = true
            }
        } catch {
            Logger.database.errorFile("reading the secrets of \(public: row.secretAccount) failed: \(error)")
            row.secretsUnread = true
        }
        return row
    }

    private func hasSecrets<T: StoredRecord>(_ row: T, handle: Handle? = nil) -> Bool {
        let condition = SecretPresence.Properties.account == row.secretAccount
        if let handle {
            return ((try? handle.getObject(fromTable: SecretPresence.tableName, where: condition)) as SecretPresence?) != nil
        }
        return ((try? db.getObject(fromTable: SecretPresence.tableName, where: condition)) as SecretPresence?) != nil
    }

    /// Writes the record's secrets to the keychain, unless they were never
    /// read. Returns whether the record has secrets now, for
    /// `notePresence`; nil when nothing was written.
    func writeSecrets<T: StoredRecord>(of record: T) throws -> Bool? {
        guard T.Secrets.self != NoSecrets.self, !record.secretsUnread else { return nil }
        if record.secrets == T.Secrets() {
            try secrets.remove(record.secretAccount)
            return false
        }
        try secrets.setValue(record.secrets, for: record.secretAccount)
        return true
    }

    /// Notes in the database whether the record's secrets are in the
    /// keychain; nil leaves it as it is.
    func notePresence<T: StoredRecord>(_ present: Bool?, of record: T, handle: Handle) throws {
        guard T.Secrets.self != NoSecrets.self, let present else { return }
        if present {
            try handle.insertOrReplace([SecretPresence(account: record.secretAccount)], intoTable: SecretPresence.tableName)
        } else {
            try handle.delete(fromTable: SecretPresence.tableName, where: SecretPresence.Properties.account == record.secretAccount)
        }
    }
}
