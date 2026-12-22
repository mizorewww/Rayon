//
//  RDMachine+Redacted.swift
//  Rayon (macOS)
//
//  Created by Lakr Aream on 2022/3/1.
//

import Foundation

public extension RDMachine {
    enum RedactedLevel: Int, Codable, Sendable {
        case none = 0
        case sensitive = 1
        case all = 2
    }

    /// What stands in a sentence for a name that is hidden, where a bar
    /// cannot: it needs no article or case in any language.
    static let hiddenName = "••••"

    /// What a question or a message calls it.
    @MainActor var nameInSentences: String {
        AppSettings.serverRedaction.value == .all ? Self.hiddenName : name
    }

    /// A message about it, without its address while addresses are hidden.
    @MainActor func hidingAddress(in message: String) -> String {
        AppSettings.serverRedaction.value == .none || remoteAddress.isEmpty
            ? message
            : message.replacingOccurrences(of: remoteAddress, with: Self.hiddenName)
    }
}

public extension RDMachine.RedactedLevel {
    /// Hover tooltip describing the current redaction state.
    var tooltip: String {
        switch self {
        case .none:
            return String(localized: "Show Everything", bundle: .module)
        case .sensitive:
            return String(localized: "Hide Addresses", bundle: .module)
        case .all:
            return String(localized: "Hide Names and Addresses", bundle: .module)
        }
    }
}
