//
//  AppSettingsSyncTests.swift
//  RayonModuleTests
//

import ConfigurableKit
import Foundation
@testable import RayonModule
import Testing

@Suite @MainActor
struct SettingsRecordSyncTests {
    @Test
    func pushAndPullReconcileLocalAndRemoteChanges() throws {
        let test = try TestStorage()
        var local: [String: RDAppSettings.Value] = [:]
        var appliedCount = 0
        let sync = SettingsRecordSync<RDAppSettings>(
            storage: test.storage,
            syncs: { $0 != "unknown" },
            read: { local },
            apply: {
                appliedCount += 1
                local = $0
            }
        )

        // Empty state writes nothing.
        sync.push()
        #expect(sync.record == nil)

        // First local values write at the requested timestamp.
        local = ["a": .int(1), "b": .bool(true)]
        sync.push(changed: Date(timeIntervalSince1970: 0))
        #expect(sync.record?.values == ["a": .int(1), "b": .bool(true)])
        #expect(sync.record?.modified == Date(timeIntervalSince1970: 0))

        // Unapplied remote merge + crossing local change to another key keeps both.
        var remote = RDAppSettings(entries: ["a": .int(2), "b": .bool(true), "unknown": .int(99)])
        remote.modified = Date().addingTimeInterval(60).wholeMilliseconds
        #expect(try test.storage.mergeRemote(remote) == .tookRemote)
        local["b"] = .bool(false)
        sync.push()
        #expect(local == ["a": .int(2), "b": .bool(false)])
        // A key this device does not take is not applied, and stays in the record.
        #expect(sync.record?.values == ["a": .int(2), "b": .bool(false), "unknown": .int(99)])
        #expect(appliedCount == 1)

        // Subsequent pull with no diff neither re-applies nor bumps timestamp.
        let stamp = sync.record?.modified
        sync.pull()
        #expect(appliedCount == 1)
        #expect(sync.record?.modified == stamp)
    }
}

private extension AnySettingKey {
    func encodedDefault() throws -> Data {
        func encode<Value>(_ key: SettingKey<Value>) throws -> Data { try JSONEncoder().encode(key.defaultValue) }
        switch self {
        case let key as SettingKey<Bool>: return try encode(key)
        case let key as SettingKey<Int>: return try encode(key)
        case let key as SettingKey<[String]>: return try encode(key)
        case let key as SettingKey<Appearance>: return try encode(key)
        case let key as SettingKey<RDMachine.RedactedLevel>: return try encode(key)
        default: throw CocoaError(.coderInvalidValue, userInfo: [NSDebugDescriptionErrorKey: "no case for \(self.key)"])
        }
    }
}

@Suite @MainActor
struct AppSettingsSyncTests {
    @Test
    func syncedKeysExcludeDeviceLocalSettingsAndAreUnique() {
        #expect(AppSettings.syncedKeys.contains(AppSettings.connectionTimeout.key))
        #expect(!AppSettings.syncedKeys.contains(AppSettings.terminalFontSize.key))
        #expect(!AppSettings.syncedKeys.contains(AppSettings.syncEnabled.key))
        #expect(!AppSettings.syncedKeys.contains(AppSettings.menuBarServers.key))
        #expect(Set(AppSettings.all.map(\.key)).count == AppSettings.all.count)
        #expect(CloudSyncPreferences(isOn: true).syncs(table: RDAppSettings.tableName))
        #expect(!CloudSyncPreferences(isOn: true, appSettings: false).syncs(table: RDAppSettings.tableName))
    }

    @Test
    func adapterFiltersDeviceLocalKeysAndPrefersExistingRecordAtLaunch() throws {
        let test = try TestStorage()
        let settings = UserDefaultKeyValueStorage(suite: UserDefaults(suiteName: "rayon-tests-\(UUID().uuidString)")!)
        let timeout = AppSettings.connectionTimeout.key
        ConfigurableKit.set(value: 12, forKey: timeout, storage: settings)
        ConfigurableKit.set(value: 20, forKey: AppSettings.terminalFontSize.key, storage: settings)
        AppSettingsSync(storage: test.storage, settings: settings).start()
        let written = test.storage.record(RDAppSettings.self, id: RDAppSettings.recordID)
        #expect(written?.values == [timeout: .int(12)])
        #expect(written?.modified == Date(timeIntervalSince1970: 0))

        let second = try TestStorage()
        try second.storage.save(RDAppSettings(entries: [timeout: .int(9)]))
        let secondSettings = UserDefaultKeyValueStorage(suite: UserDefaults(suiteName: "rayon-tests-\(UUID().uuidString)")!)
        ConfigurableKit.set(value: 30, forKey: timeout, storage: secondSettings)
        AppSettingsSync(storage: second.storage, settings: secondSettings).start()
        #expect(ConfigurableKit.value(forKey: timeout, storage: secondSettings) as Int? == 9)
    }

    /// A type the record cannot hold would not sync, and would be reset by
    /// the next change from another device.
    @Test
    func everySyncedDefaultFitsTheRecord() throws {
        for setting in AppSettings.all where setting.scope == .synced {
            let stored = try setting.encodedDefault()
            let value = try #require(RDAppSettings.Value(stored: stored), "\(setting.key)")
            #expect(value.stored == stored)
            #expect(RDAppSettings(entries: [setting.key: value]).values == [setting.key: value])
        }
    }

    @Test
    func listsSyncAndOutliveARecordWithoutThem() throws {
        let removed = AppSettings.uuRemoteRemovedDevices.key
        let timeout = AppSettings.connectionTimeout.key
        func settings() -> KeyValueStorage {
            UserDefaultKeyValueStorage(suite: UserDefaults(suiteName: "rayon-tests-\(UUID().uuidString)")!)
        }

        let here = try TestStorage()
        let hereSettings = settings()
        ConfigurableKit.set(value: ["a", "b"], forKey: removed, storage: hereSettings)
        let sync = AppSettingsSync(storage: here.storage, settings: hereSettings)
        sync.push()

        // Rayon 3.1 leaves the list out of the record it writes.
        var older = RDAppSettings(entries: [timeout: .int(9)])
        older.modified = Date().addingTimeInterval(60).wholeMilliseconds
        #expect(try here.storage.mergeRemote(older) == .tookRemote)
        sync.pull()
        #expect(ConfigurableKit.value(forKey: timeout, storage: hereSettings) as Int? == 9)
        #expect(ConfigurableKit.value(forKey: removed, storage: hereSettings) as [String]? == ["a", "b"])

        let record = try #require(here.storage.record(RDAppSettings.self, id: RDAppSettings.recordID))
        let there = try TestStorage()
        let thereSettings = settings()
        #expect(try there.storage.mergeRemote(record) == .tookRemote)
        let other = AppSettingsSync(storage: there.storage, settings: thereSettings)
        other.pull()
        #expect(ConfigurableKit.value(forKey: removed, storage: thereSettings) as [String]? == ["a", "b"])

        // Listing the removed devices again empties the list everywhere.
        ConfigurableKit.set(value: [String](), forKey: removed, storage: thereSettings)
        other.push()
        #expect(there.storage.record(RDAppSettings.self, id: RDAppSettings.recordID)?.values[removed] == .strings([]))
    }
}
