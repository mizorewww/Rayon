//
//  RDAppSettings.swift
//  RayonModule
//
//  The app settings that iCloud carries: one record holding the values of
//  the settings `AppSettings` declares `.synced`. What belongs to the
//  device, such as the terminal's font size, stays on it. The later change
//  wins, as for every record.
//

import Foundation
@preconcurrency import WCDBSwift

public struct RDAppSettings: StoredRecord {
    public static let tableName = "AppSettings"
    /// There is one: every device writes the same record.
    public static let recordID = UUID(uuidString: "3B6F0D2E-8C41-4A97-B5E3-71D9A2C4F058")!

    /// A setting's value. In the record a list is a string, `listTag` and
    /// its JSON, and a fraction one too, after `fractionTag`: Rayon 3.1 and
    /// earlier read a record with any other kind of value in it as empty,
    /// and reset every setting.
    public enum Value: Codable, Equatable, Sendable {
        case bool(Bool)
        case int(Int)
        case fraction(Double)
        case string(String)
        case strings([String])

        private static let listTag = "list:"
        private static let fractionTag = "fraction:"

        public init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let value = try? container.decode(Bool.self) {
                self = .bool(value)
            } else if let value = try? container.decode(Int.self) {
                self = .int(value)
            } else {
                let value = try container.decode(String.self)
                if value.hasPrefix(Self.listTag),
                   let list = try? JSONDecoder().decode([String].self, from: Data(value.dropFirst(Self.listTag.count).utf8))
                {
                    self = .strings(list)
                } else if value.hasPrefix(Self.fractionTag), let fraction = Double(value.dropFirst(Self.fractionTag.count)) {
                    self = .fraction(fraction)
                } else {
                    self = .string(value)
                }
            }
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case let .bool(value): try container.encode(value)
            case let .int(value): try container.encode(value)
            case let .fraction(value): try container.encode(Self.fractionTag + String(value))
            case let .string(value): try container.encode(value)
            case let .strings(value): try container.encode(Self.listTag + String(decoding: JSONEncoder().encode(value), as: UTF8.self))
            }
        }

        /// The value ConfigurableKit stores as `stored`, its plain JSON.
        init?(stored: Data) {
            let decoder = JSONDecoder()
            if let value = try? decoder.decode([String].self, from: stored) {
                self = .strings(value)
            } else if let value = try? decoder.decode(Bool.self, from: stored) {
                self = .bool(value)
            } else if let value = try? decoder.decode(Int.self, from: stored) {
                self = .int(value)
            } else if let value = try? decoder.decode(Double.self, from: stored) {
                self = .fraction(value)
            } else if let value = try? decoder.decode(String.self, from: stored) {
                self = .string(value)
            } else {
                return nil
            }
        }

        /// The value as ConfigurableKit stores it.
        var stored: Data? {
            switch self {
            case let .strings(value): try? JSONEncoder().encode(value)
            case let .fraction(value): try? JSONEncoder().encode(value)
            default: try? JSONEncoder().encode(self)
            }
        }

        var isList: Bool {
            if case .strings = self { true } else { false }
        }
    }

    public var id = RDAppSettings.recordID
    /// The keys and their values, as sorted JSON.
    var entries = "{}"

    public var modified = Date()
    public var removed = false
    public var secrets = NoSecrets()

    public init(entries: [String: Value] = [:]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        self.entries = (try? encoder.encode(entries)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    public var values: [String: Value] {
        (try? JSONDecoder().decode([String: Value].self, from: Data(entries.utf8))) ?? [:]
    }

    public enum CodingKeys: String, CodingTableKey {
        public typealias Root = RDAppSettings
        public static let objectRelationalMapping = TableBinding(CodingKeys.self) {
            BindColumnConstraint(id, isPrimary: true)
            BindColumnConstraint(modified, isNotNull: true)
            BindColumnConstraint(removed, isNotNull: true, defaultTo: false)
        }

        case id
        case entries
        case modified
        case removed
    }
}
