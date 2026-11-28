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
            syncs: { $0 != "deviceOnly" },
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
        var remote = RDAppSettings(entries: ["a": .int(2), "b": .bool(true), "deviceOnly": .int(99)])
        remote.modified = Date().addingTimeInterval(60).wholeMilliseconds
        #expect(try test.storage.mergeRemote(remote) == .tookRemote)
        local["b"] = .bool(false)
        sync.push()
        #expect(local == ["a": .int(2), "b": .bool(false)])
        #expect(sync.record?.values == ["a": .int(2), "b": .bool(false)])
        #expect(appliedCount == 1)

        // Subsequent pull with no diff neither re-applies nor bumps timestamp.
        let stamp = sync.record?.modified
        sync.pull()
        #expect(appliedCount == 1)
        #expect(sync.record?.modified == stamp)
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
}
