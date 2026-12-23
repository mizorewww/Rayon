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

    /// What a sentence on a page calls it.
    func name(shownBy level: RedactedLevel) -> String {
        level == .all ? Self.hiddenName : name
    }

    /// What a question or a message calls it, asked once.
    @MainActor var nameInSentences: String {
        name(shownBy: AppSettings.serverRedaction.value)
    }

    /// A message about it, without what is hidden of it and of the servers
    /// it is reached through.
    func message(_ message: String, shownBy level: RedactedLevel) -> String {
        guard level != .none else { return message }
        let jumps = (try? proxyJumpChain(lookup: RayonStore.workerMachine)) ?? []
        return ([self] + jumps)
            .flatMap { [$0.remoteAddress, Self.cloudflareHostname($0.remoteAddress)] + (level == .all ? [$0.name] : []) }
            .filter { !$0.isEmpty }
            // The longest first: a name may have the address in it.
            .sorted { $0.count > $1.count }
            .reduce(message) { $0.replacingOccurrences(of: $1, with: Self.hiddenName) }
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
