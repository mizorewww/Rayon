//
//  TerminalSettingsSyncTests.swift
//  RayonModuleTests
//

import CloudKit
import Foundation
@testable import RayonModule
import RayonTerminal
import Testing

@Suite @MainActor
struct TerminalSettingsSyncTests {
    private func makeSettings(in directory: URL, _ values: [String: [String]] = [:]) throws -> TerminalSettings {
        let folder = directory.appending(path: "terminal-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "terminal-settings.json")
        if !values.isEmpty {
            struct Stored: Encodable {
                var values: [String: [String]]
                var modified: Date
            }
            try JSONEncoder().encode(Stored(values: values, modified: Date())).write(to: url)
        }
        return TerminalSettings(fileURL: url)
    }

    @Test
    func adapterWritesOnlySyncedKeysAndRoundTripsThroughCloudKitKeepingLocalFontSize() throws {
        defer { try? TerminalSettings.shared.load(TerminalSettings.shared.applied) }
        let source = try TestStorage()
        let mine = try makeSettings(in: source.directory, [
            "font-size": ["18"], "window-padding-y": ["6"], "background": ["#101010"], "not-a-ghostty-key": ["1"],
        ])
        let mySync = TerminalSettingsSync(storage: source.storage, settings: mine)
        mySync.start()
        let initial = try #require(source.storage.record(RDTerminalSettings.self, id: RDTerminalSettings.recordID))
        #expect(initial.values == ["background": ["#101010"]])
        #expect(initial.modified == Date(timeIntervalSince1970: 0))

        try mine.load(["font-size": ["18"], "background": ["#101010"], "keybind": ["clear", "ctrl+k=ignore"]])
        let sent = try #require(source.storage.record(RDTerminalSettings.self, id: RDTerminalSettings.recordID))

        let other = try TestStorage()
        let theirs = try makeSettings(in: other.directory, ["font-size": ["30"]])
        let theirSync = TerminalSettingsSync(storage: other.storage, settings: theirs)
        theirSync.start()
        #expect(other.storage.record(RDTerminalSettings.self, id: RDTerminalSettings.recordID) == nil)

        var arrived = try #require(CloudRecordCoding.decode(CloudRecordCoding.ckRecord(for: sent, systemFields: nil)) as? RDTerminalSettings)
        arrived.modified = Date().addingTimeInterval(60).wholeMilliseconds
        #expect(try other.storage.mergeRemote(arrived) == .tookRemote)
        NotificationCenter.default.post(name: RayonStorage.didMergeRemoteChanges, object: nil)
        #expect(theirs.applied == ["font-size": ["30"], "background": ["#101010"], "keybind": ["clear", "ctrl+k=ignore"]])
        #expect(TerminalSettings(fileURL: theirs.fileURL).applied == theirs.applied)
        #expect(CloudSyncPreferences(isOn: true).syncs(table: RDTerminalSettings.tableName))
        #expect(!CloudSyncPreferences(isOn: true, terminalSettings: false).syncs(table: RDTerminalSettings.tableName))
        withExtendedLifetime((mySync, theirSync)) {}
    }
}
