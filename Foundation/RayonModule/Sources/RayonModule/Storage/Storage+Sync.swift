//
//  Storage+Sync.swift
//  RayonModule
//
//  What iCloud sync asks of the database: the changes still to send, the
//  CloudKit system fields of each record, and records from other devices,
//  merged by the time they were changed (the later one wins).
//

import Foundation
@preconcurrency import WCDBSwift

extension RayonStorage {
    /// Posted after a change here was queued for iCloud.
    static let didQueueChanges = Notification.Name("me.mizorewww.rayon.storage.didQueueChanges")
    /// Posted after records from another device were written.
    public static let didMergeRemoteChanges = Notification.Name("me.mizorewww.rayon.storage.didMergeRemoteChanges")

    /// The CloudKit record name of a record: "<id>:<table>".
    static func recordName(table: String, id: UUID) -> String {
        "\(id.uuidString):\(table)"
    }

    static func parse(recordName: String) -> (table: String, id: UUID)? {
        let parts = recordName.split(separator: ":", maxSplits: 1).map(String.init)
        guard parts.count == 2, let id = UUID(uuidString: parts[0]) else { return nil }
        return (parts[1], id)
    }

    static func recordType(named table: String) -> (any StoredRecord.Type)? {
        recordTypes.first { $0.tableName == table }
    }

    // MARK: Upload queue

    func pendingUploads() -> [UploadQueueEntry] {
        (try? db.getObjects(fromTable: UploadQueueEntry.tableName)) ?? []
    }

    /// Takes a change off the queue once iCloud has it, unless the record
    /// changed again since what was sent.
    func dequeue(table: String, id: UUID, sentModified: Date, handle: Handle? = nil) {
        let condition = UploadQueueEntry.Properties.tableName == table && UploadQueueEntry.Properties.objectId == id.uuidString
        let entries: [UploadQueueEntry] = if let handle {
            (try? handle.getObjects(fromTable: UploadQueueEntry.tableName, where: condition)) ?? []
        } else {
            (try? db.getObjects(fromTable: UploadQueueEntry.tableName, where: condition)) ?? []
        }
        for entry in entries where entry.modified.millisecondsSince1970 <= sentModified.millisecondsSince1970 {
            if let handle {
                try? handle.delete(fromTable: UploadQueueEntry.tableName, where: condition)
            } else {
                try? db.delete(fromTable: UploadQueueEntry.tableName, where: condition)
            }
        }
    }

    func recordSentRecords(_ saved: [(recordName: String, systemFields: Data, sentModified: Date?)]) {
        guard !saved.isEmpty else { return }
        try? db.run(transaction: { handle in
            for item in saved {
                self.setSystemFields(item.systemFields, for: item.recordName, handle: handle)
                if let (table, id) = Self.parse(recordName: item.recordName),
                   let sentModified = item.sentModified
                {
                    self.dequeue(table: table, id: id, sentModified: sentModified, handle: handle)
                }
            }
        })
    }

    /// Queues every record again, for an account that has none of them.
    func enqueueEverything() throws {
        try db.run(transaction: { handle in
            for type in Self.recordTypes {
                try self.enqueueAll(type, handle: handle)
            }
        })
        NotificationCenter.default.post(name: Self.didQueueChanges, object: self)
    }

    private func enqueueAll<T: StoredRecord>(_: T.Type, handle: Handle) throws {
        let rows: [T] = try handle.getObjects(fromTable: T.tableName)
        for row in rows {
            try enqueueUpload(T.self, id: row.id, modified: row.modified, handle: handle)
        }
    }

    /// The record to send for `recordName`, with its secrets; deleted ones
    /// too, so the deletion travels.
    func recordToSend(named recordName: String) -> (any StoredRecord)? {
        guard let (table, id) = Self.parse(recordName: recordName),
              let type = Self.recordType(named: table)
        else { return nil }
        func read<T: StoredRecord>(_: T.Type) -> (any StoredRecord)? {
            row(T.self, id: id).map { withSecrets($0) }
        }
        return read(type)
    }

    // MARK: System fields

    func systemFields(for recordName: String) -> Data? {
        let row: SyncMetadata? = try? db.getObject(
            fromTable: SyncMetadata.tableName,
            where: SyncMetadata.Properties.recordName == recordName
        )
        return row?.systemFields
    }

    func setSystemFields(_ data: Data?, for recordName: String, handle: Handle? = nil) {
        if let data {
            let entry = [SyncMetadata(recordName: recordName, systemFields: data)]
            if let handle {
                try? handle.insertOrReplace(entry, intoTable: SyncMetadata.tableName)
            } else {
                try? db.insertOrReplace(entry, intoTable: SyncMetadata.tableName)
            }
        } else if let handle {
            try? handle.delete(fromTable: SyncMetadata.tableName, where: SyncMetadata.Properties.recordName == recordName)
        } else {
            try? db.delete(fromTable: SyncMetadata.tableName, where: SyncMetadata.Properties.recordName == recordName)
        }
    }

    /// Forgets what iCloud has, for sync turned off. What is still to send
    /// stays queued: a deletion not yet sent keeps its tombstone, or the
    /// record would come back from iCloud when sync is turned on again.
    func removeAllSystemFields() {
        try? db.delete(fromTable: SyncMetadata.tableName)
    }

    // MARK: Changes from other devices

    enum MergeOutcome: Equatable {
        /// Nothing changed here.
        case unchanged
        /// The one here is newer: it goes out again.
        case keptLocal
        /// The other device's was written here.
        case tookRemote
    }

    final class RemoteSyncTransaction {
        fileprivate let storage: RayonStorage
        fileprivate let handle: Handle
        fileprivate var queuedChanges = false
        fileprivate var removedSecretAccounts: [String] = []

        fileprivate init(storage: RayonStorage, handle: Handle) {
            self.storage = storage
            self.handle = handle
        }

        @discardableResult
        func mergeRemote<T: StoredRecord>(_ remote: T) throws -> MergeOutcome {
            try storage.mergeRemoteInTransaction(remote, handle: handle, queuedChanges: &queuedChanges)
        }

        func setSystemFields(_ data: Data?, for recordName: String) {
            storage.setSystemFields(data, for: recordName, handle: handle)
        }

        func removeForSync(table: String, id: UUID) {
            guard let type = RayonStorage.recordType(named: table) else { return }
            storage.removeForSyncInTransaction(type, table: table, id: id, handle: handle, removedSecretAccounts: &removedSecretAccounts)
        }
    }

    /// Runs a batch of remote record merges and zone deletions inside a
    /// single write lock and a single SQLite transaction.
    func withSyncTransaction(_ body: (RemoteSyncTransaction) throws -> Void) throws {
        try requireOpen()
        var queuedChanges = false
        var removedAccounts: [String] = []
        try writes.withLock { _ in
            try withoutActuallyEscaping(body) { body in
                try db.run(transaction: { handle in
                    let tx = RemoteSyncTransaction(storage: self, handle: handle)
                    try body(tx)
                    queuedChanges = tx.queuedChanges
                    removedAccounts = tx.removedSecretAccounts
                })
            }
        }
        for account in removedAccounts {
            try? secrets.remove(account)
        }
        if queuedChanges {
            NotificationCenter.default.post(name: Self.didQueueChanges, object: self)
        }
    }

    /// Merges a record from another device: the later change wins, and a
    /// record taken from there keeps what belongs to this device.
    @discardableResult
    func mergeRemote<T: StoredRecord>(_ remote: T) throws -> MergeOutcome {
        // A save here in between would be overwritten, and its queued
        // upload taken off the queue.
        var outcome: MergeOutcome = .unchanged
        try withSyncTransaction { tx in outcome = try tx.mergeRemote(remote) }
        return outcome
    }

    fileprivate func mergeRemoteInTransaction<T: StoredRecord>(
        _ remote: T,
        handle: Handle,
        queuedChanges: inout Bool
    ) throws -> MergeOutcome {
        let local = row(T.self, id: remote.id, handle: handle).map { withSecrets($0, handle: handle) }
        switch RecordMerge.resolve(local: local, remote: remote) {
        case .same:
            // iCloud has it already: after a fresh start everything is
            // queued, and only what differs need go up.
            if let local, !local.secretsUnread {
                dequeue(table: T.tableName, id: local.id, sentModified: local.modified, handle: handle)
            }
            // The same change, whose secrets this device could not read
            // (the keychain items stayed on the device a backup came from):
            // the other device's fill them in.
            guard let local, local.secretsUnread, !remote.removed, remote.secrets != T.Secrets() else { return .unchanged }
            let present = try writeSecrets(of: remote)
            try notePresence(present, of: remote, handle: handle)
            return .tookRemote
        case .keepLocal:
            guard let local else { return .unchanged }
            try enqueueUpload(T.self, id: local.id, modified: local.modified, handle: handle)
            queuedChanges = true
            return .keptLocal
        case let .takeRemote(record):
            var record = record
            record.secretsUnread = false
            if record.removed { record.secrets = .init() }
            let present = try writeSecrets(of: record)
            try handle.insertOrReplace([record], intoTable: T.tableName)
            try notePresence(present, of: record, handle: handle)
            // What came from there need not go back.
            try handle.delete(
                fromTable: UploadQueueEntry.tableName,
                where: UploadQueueEntry.Properties.tableName == T.tableName
                    && UploadQueueEntry.Properties.objectId == record.id.uuidString
            )
            return .tookRemote
        }
    }

    /// A record gone from iCloud altogether (its zone reset, say): it goes
    /// here too, with its secrets and anything queued for it.
    func removeForSync(table: String, id: UUID) {
        try? withSyncTransaction { tx in tx.removeForSync(table: table, id: id) }
    }

    fileprivate func removeForSyncInTransaction(
        _ type: any StoredRecord.Type,
        table: String,
        id: UUID,
        handle: Handle,
        removedSecretAccounts: inout [String]
    ) {
        func remove<T: StoredRecord>(_: T.Type) {
            let account = "\(T.tableName).\(id.uuidString)"
            try? handle.delete(fromTable: T.tableName, where: Column(named: "id") == id.uuidString)
            try? handle.delete(
                fromTable: UploadQueueEntry.tableName,
                where: UploadQueueEntry.Properties.tableName == T.tableName
                    && UploadQueueEntry.Properties.objectId == id.uuidString
            )
            try? handle.delete(fromTable: SecretPresence.tableName, where: SecretPresence.Properties.account == account)
            if T.Secrets.self != NoSecrets.self {
                removedSecretAccounts.append(account)
            }
        }
        remove(type)
        setSystemFields(nil, for: Self.recordName(table: table, id: id), handle: handle)
    }
}
