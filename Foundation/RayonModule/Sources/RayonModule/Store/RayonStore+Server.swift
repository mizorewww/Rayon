//
//  RayonStore+Server.swift
//  Rayon
//
//  Created by Lakr Aream on 2022/3/1.
//

import Foundation

public extension RayonStore {
    /// The saved server an alias names, as `ssh myserver` names a Host in
    /// ~/.ssh/config: the first whose name matches, ignoring case, else the
    /// first whose address does. Nil when none does.
    func machine(matchingAlias alias: String) -> RDMachine? {
        let alias = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !alias.isEmpty else { return nil }
        let saved = machines.filter(\.hasAddress)
        func matches(_ value: String) -> Bool {
            value.caseInsensitiveCompare(alias) == .orderedSame
        }
        return saved.first { matches($0.name) } ?? saved.first { matches($0.remoteAddress) }
    }

    /// The saved server Quick Connect input names: `myserver` or
    /// `ssh myserver`. Nil when the input is not a lone alias or no saved
    /// server matches it.
    func machine(matchingQuickConnect input: String) -> RDMachine? {
        SSHCommandReader.quickConnectAlias(input).flatMap { machine(matchingAlias: $0) }
    }
}
