//
//  RayonStore+Server.swift
//  Rayon
//
//  Created by Lakr Aream on 2022/3/1.
//

import Darwin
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

    /// Parses an OpenSSH `~/.ssh/config` text (expanding `Include` globs with
    /// cycle protection and applying `Host *` defaults) and imports non-wildcard
    /// `Host` entries along with referenced `IdentityFile` keys and `ProxyJump` links.
    @MainActor
    @discardableResult
    func importOpenSSHConfig(_ text: String, baseDirectory: URL? = nil, keyDirectory: URL? = nil) -> (importedServers: Int, importedIdentities: Int) {
        struct RawHostBlock {
            var aliases: [String] = []
            var matchesAll = false
            var hostName: String?
            var user: String?
            var port: String?
            var identityFile: String?
            var proxyJump: String?
            var directory: URL?
        }

        let defaultSSHDir = baseDirectory ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".ssh")
        var blocks: [RawHostBlock] = []
        var visitedFiles = Set<String>()

        func splitTokens(_ raw: String) -> [String] {
            var tokens: [String] = []
            var current = ""
            var inQuotes = false
            for ch in raw {
                if ch == "\"" {
                    inQuotes.toggle()
                } else if !inQuotes, ch.isWhitespace {
                    if !current.isEmpty {
                        tokens.append(current)
                        current = ""
                    }
                } else {
                    current.append(ch)
                }
            }
            if !current.isEmpty { tokens.append(current) }
            return tokens
        }

        func expandIncludePattern(_ pattern: String, relativeTo dir: URL) -> [URL] {
            let tildeExpanded = (pattern as NSString).expandingTildeInPath
            let fullPattern = tildeExpanded.hasPrefix("/")
                ? tildeExpanded
                : dir.appendingPathComponent(tildeExpanded).path

            var globResult = glob_t()
            let rc = fullPattern.withCString { Darwin.glob($0, GLOB_TILDE | GLOB_BRACE, nil, &globResult) }
            defer { Darwin.globfree(&globResult) }
            guard rc == 0, globResult.gl_matchc > 0, let paths = globResult.gl_pathv else {
                let candidate = URL(fileURLWithPath: fullPattern)
                return FileManager.default.isReadableFile(atPath: candidate.path) ? [candidate] : []
            }
            var urls: [URL] = []
            for index in 0 ..< Int(globResult.gl_matchc) {
                if let cPath = paths[index] {
                    let path = String(cString: cPath)
                    var isDir: ObjCBool = false
                    if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue {
                        urls.append(URL(fileURLWithPath: path))
                    }
                }
            }
            return urls.sorted { $0.path < $1.path }
        }

        func parseContent(_ content: String, in dir: URL) {
            // In OpenSSH config, an `Include` inside a `Host` block is conditional on that
            // Host; top-level `Include`s (e.g. OrbStack, Colima, Lima, Coder) appear before
            // or between Host blocks and start in global scope.
            var current: RawHostBlock?

            for rawLine in content.components(separatedBy: .newlines) {
                let uncommented = rawLine.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
                let trimmed = uncommented.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }

                let parts = trimmed.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" || $0 == "=" })
                guard parts.count == 2 else { continue }
                let key = parts[0].lowercased()
                var value = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                if key != "include", key != "host", value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 {
                    value = String(value.dropFirst().dropLast())
                }

                if key == "include" {
                    if let active = current {
                        blocks.append(active)
                        current = nil
                    }
                    for pattern in splitTokens(value) {
                        for includedURL in expandIncludePattern(pattern, relativeTo: dir) {
                            let canonical = includedURL.resolvingSymlinksInPath().standardizedFileURL.path
                            guard visitedFiles.insert(canonical).inserted,
                                  let includedText = try? String(contentsOf: includedURL, encoding: .utf8)
                            else { continue }
                            parseContent(includedText, in: includedURL.deletingLastPathComponent())
                        }
                    }
                } else if key == "host" {
                    if let active = current { blocks.append(active) }
                    let tokens = splitTokens(value)
                    let concrete = tokens.filter { !$0.contains("*") && !$0.contains("?") && !$0.hasPrefix("!") }
                    let hasUniversalWildcard = tokens.contains("*") && !tokens.contains { $0.hasPrefix("!") }
                    current = RawHostBlock(aliases: concrete, matchesAll: concrete.isEmpty && hasUniversalWildcard, directory: dir)
                } else if key == "match" {
                    if let active = current { blocks.append(active) }
                    current = nil
                } else {
                    if current == nil {
                        // Top-level directives before any `Host` apply to all hosts.
                        current = RawHostBlock(aliases: [], matchesAll: true, directory: dir)
                    }
                    // OpenSSH uses first-match-wins per option.
                    switch key {
                    case "hostname": if current?.hostName == nil { current?.hostName = value }
                    case "user": if current?.user == nil { current?.user = value }
                    case "port": if current?.port == nil { current?.port = value }
                    case "identityfile": if current?.identityFile == nil { current?.identityFile = value }
                    case "proxyjump": if current?.proxyJump == nil { current?.proxyJump = value }
                    default: break
                    }
                }
            }
            if let active = current { blocks.append(active) }
        }

        parseContent(text, in: defaultSSHDir)

        var defaultUser: String?
        var defaultPort: String?
        var defaultIdentityFile: (path: String, dir: URL?)?
        var defaultProxyJump: String?
        for block in blocks where block.matchesAll {
            if defaultUser == nil { defaultUser = block.user }
            if defaultPort == nil { defaultPort = block.port }
            if defaultIdentityFile == nil, let id = block.identityFile { defaultIdentityFile = (id, block.directory) }
            if defaultProxyJump == nil { defaultProxyJump = block.proxyJump }
        }

        var importedServers = 0
        var importedIdentities = 0
        var aliasToMachineID: [String: UUID] = [:]
        var pendingProxyJump: [(machineID: UUID, jumpAlias: String)] = []

        var newMachines: [RDMachine] = []
        var knownIdentities = identities
        let existingConfigFolder = folder(named: "SSH Config")
        let sshConfigFolder = existingConfigFolder ?? createFolder(named: "SSH Config")

        for block in blocks where !block.aliases.isEmpty {
            let effectiveUser = block.user ?? defaultUser
            let effectivePort = block.port ?? defaultPort ?? "22"
            let effectiveIdentity = block.identityFile.map { ($0, block.directory) } ?? defaultIdentityFile
            let effectiveProxyJump = block.proxyJump ?? defaultProxyJump

            for alias in block.aliases {
                let host = block.hostName ?? alias
                guard !host.isEmpty else { continue }

                var associatedIdentityID: RDIdentity.ID?
                if effectiveUser != nil || effectiveIdentity != nil {
                    let username = effectiveUser ?? ""
                    var loadedPriv = ""
                    var loadedPub = ""
                    if let (idFile, idBaseDir) = effectiveIdentity {
                        let expanded = (idFile as NSString).expandingTildeInPath
                        let fileURL: URL = if expanded.hasPrefix("/") {
                            URL(fileURLWithPath: expanded)
                        } else {
                            (idBaseDir ?? defaultSSHDir).appendingPathComponent(expanded)
                        }
                        var keyURL = fileURL
                        if let keyDirectory, !FileManager.default.isReadableFile(atPath: keyURL.path) {
                            keyURL = keyDirectory.appendingPathComponent(fileURL.lastPathComponent)
                        }
                        if let priv = try? String(contentsOf: keyURL, encoding: .utf8), RDIdentity.looksLikePrivateKey(priv) {
                            loadedPriv = priv
                            let pubURL = URL(fileURLWithPath: keyURL.path + ".pub")
                            if let pub = try? String(contentsOf: pubURL, encoding: .utf8) {
                                loadedPub = pub
                            }
                        }
                    }

                    if !username.isEmpty || !loadedPriv.isEmpty {
                        let existing: RDIdentity? = if !loadedPriv.isEmpty {
                            knownIdentities.first(where: { $0.privateKey == loadedPriv })
                        } else {
                            knownIdentities.first(where: { $0.username == username })
                                ?? knownIdentities.first(where: { $0.useSSHAgent && $0.group == "SSH Config" })
                        }
                        if let existing {
                            associatedIdentityID = existing.id
                        } else {
                            var newIdentity = RDIdentity(
                                username: username,
                                privateKey: loadedPriv,
                                publicKey: loadedPub,
                                comment: String(localized: "Imported from ssh_config (\(alias))", bundle: .module),
                                group: "SSH Config"
                            )
                            if loadedPriv.isEmpty {
                                newIdentity.useSSHAgent = true
                            }
                            save(newIdentity)
                            knownIdentities.append(newIdentity)
                            associatedIdentityID = newIdentity.id
                            importedIdentities += 1
                        }
                    }
                }

                if let existingMachine = (machines + newMachines).first(where: {
                    $0.name == alias || ($0.remoteAddress == host && $0.remotePort == effectivePort && $0.name == alias)
                }) {
                    aliasToMachineID[alias] = existingMachine.id
                    continue
                }

                let machine = RDMachine(
                    remoteAddress: host,
                    remotePort: effectivePort,
                    name: alias,
                    folderId: sshConfigFolder.id,
                    lastConnection: Date(timeIntervalSince1970: 0),
                    comment: String(localized: "Imported from ~/.ssh/config", bundle: .module),
                    associatedIdentity: associatedIdentityID,
                    sshUsername: effectiveUser ?? ""
                )
                newMachines.append(machine)
                aliasToMachineID[alias] = machine.id
                if let jump = effectiveProxyJump, !jump.isEmpty, jump.lowercased() != "none" {
                    let firstJump = jump.split(separator: ",").first.map(String.init) ?? jump
                    pendingProxyJump.append((machine.id, firstJump.trimmingCharacters(in: .whitespaces)))
                }
                importedServers += 1
            }
        }

        for (machineID, jumpAlias) in pendingProxyJump {
            let resolvedJumpID = aliasToMachineID[jumpAlias]
                ?? (machines + newMachines).first(where: { $0.name == jumpAlias || $0.remoteAddress == jumpAlias })?.id
            if let resolvedJumpID, resolvedJumpID != machineID,
               let index = newMachines.firstIndex(where: { $0.id == machineID })
            {
                newMachines[index].transport = .proxyJump
                newMachines[index].proxyJumpMachineID = resolvedJumpID
            }
        }

        for machine in newMachines {
            save(machine)
        }
        if existingConfigFolder == nil, newMachines.isEmpty {
            deleteFolder(sshConfigFolder.id)
        }
        return (importedServers, importedIdentities)
    }
}
