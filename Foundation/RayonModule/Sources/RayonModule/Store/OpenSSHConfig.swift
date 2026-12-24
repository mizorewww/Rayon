//
//  OpenSSHConfig.swift
//  RayonModule
//
//  Reads an OpenSSH client configuration (ssh_config(5)): the servers it
//  names and what it says about each. As ssh does, it takes the first value
//  it meets for each option, from any block whose patterns match, included
//  files in place. `Match` blocks other than `Match all` depend on the
//  moment of connecting and are left out.
//

import Darwin
import Foundation

struct OpenSSHConfig {
    /// What the configuration says about one name given to `ssh`.
    struct Host: Equatable {
        var alias: String
        var hostName: String
        var user: String?
        var port: String?
        var identityFile: URL?
        /// The servers to go through, the first one reached first.
        var jumps: [Jump] = []
    }

    /// One hop of `ProxyJump`: `[user@]host[:port]` or an ssh:// URI.
    struct Jump: Equatable {
        var user: String?
        var host: String
        var port: String?
    }

    private struct Block {
        var patterns: [String]
        var options: [String: String] = [:]
        /// What a relative path in the block is relative to.
        var directory: URL
    }

    private var blocks: [Block] = []
    /// The files being read, each included by the one before it.
    private var openFiles: [String] = []

    init(_ text: String, directory: URL) {
        read(text, in: directory, scope: ["*"])
    }

    /// The names of `Host` lines that are no patterns, in order.
    var aliases: [String] {
        var seen = Set<String>()
        return blocks.flatMap(\.patterns)
            .filter { !$0.contains("*") && !$0.contains("?") && !$0.hasPrefix("!") && seen.insert($0).inserted }
    }

    func host(_ alias: String) -> Host {
        let matching = blocks.filter { Self.matches($0.patterns, alias) }
        func first(_ option: String) -> String? { matching.lazy.compactMap { $0.options[option] }.first }
        // ssh tries every key it meets; a server here has one. That is the
        // key given for the name itself, before one given for a pattern.
        let withKey = matching.filter { $0.options["identityfile"] != nil }
        let identity = withKey.first { $0.patterns.contains(alias) } ?? withKey.first
        return Host(
            alias: alias,
            hostName: (first("hostname") ?? alias).replacingOccurrences(of: "%h", with: alias),
            user: first("user"),
            port: first("port"),
            identityFile: identity.flatMap { block in
                block.options["identityfile"].map { path in
                    let path = (path as NSString).expandingTildeInPath
                    return path.hasPrefix("/") ? URL(fileURLWithPath: path) : block.directory.appendingPathComponent(path)
                }
            },
            jumps: Self.jumps(first("proxyjump") ?? "none")
        )
    }

    static func jumps(_ value: String) -> [Jump] {
        guard value.lowercased() != "none" else { return [] }
        return value.split(separator: ",").compactMap { hop in
            var rest = hop.trimmingCharacters(in: .whitespaces)
            if rest.lowercased().hasPrefix("ssh://") { rest.removeFirst(6) }
            var jump = Jump(host: "")
            // The last @: a user name may hold one.
            if let at = rest.lastIndex(of: "@") {
                jump.user = String(rest[..<at])
                rest = String(rest[rest.index(after: at)...])
            }
            // [2001:db8::1]:22 in brackets, a bare 2001:db8::1 without a port.
            if rest.hasPrefix("["), let end = rest.firstIndex(of: "]") {
                jump.host = String(rest[rest.index(after: rest.startIndex) ..< end])
                let after = rest[rest.index(after: end)...]
                if after.hasPrefix(":") { jump.port = String(after.dropFirst()) }
            } else if rest.filter({ $0 == ":" }).count == 1, let colon = rest.firstIndex(of: ":") {
                jump.host = String(rest[..<colon])
                jump.port = String(rest[rest.index(after: colon)...])
            } else {
                jump.host = rest
            }
            return jump.host.isEmpty ? nil : jump
        }
    }

    private static func matches(_ patterns: [String], _ name: String) -> Bool {
        func match(_ pattern: some StringProtocol) -> Bool { fnmatch(String(pattern), name, 0) == 0 }
        guard !patterns.contains(where: { $0.hasPrefix("!") && match($0.dropFirst()) }) else { return false }
        return patterns.contains { !$0.hasPrefix("!") && match($0) }
    }

    /// `scope` is what the lines before the text's first `Host` apply to.
    private mutating func read(_ text: String, in directory: URL, scope: [String]) {
        var block = Block(patterns: scope, directory: directory)
        for line in text.components(separatedBy: .newlines) {
            let content = line.prefix { $0 != "#" }.trimmingCharacters(in: .whitespaces)
            // "Port 22", "Port=22" and "Port = 22" are the same.
            let key = content.prefix { !$0.isWhitespace && $0 != "=" }
            let values = Self.tokens(content.dropFirst(key.count).drop { $0.isWhitespace || $0 == "=" })
            guard let value = values.first else { continue }
            switch key.lowercased() {
            case "host", "match":
                blocks.append(block)
                let patterns = key.lowercased() == "host" ? values : value.lowercased() == "all" ? ["*"] : []
                block = Block(patterns: patterns, directory: directory)
            case "include":
                blocks.append(block)
                for file in values.flatMap({ Self.files(matching: $0, in: directory) }) {
                    // Several blocks may include one file, but not a file itself.
                    let path = file.resolvingSymlinksInPath().standardizedFileURL.path
                    guard !openFiles.contains(path), let included = try? String(contentsOf: file, encoding: .utf8) else { continue }
                    openFiles.append(path)
                    read(included, in: file.deletingLastPathComponent(), scope: block.patterns)
                    openFiles.removeLast()
                }
                block.options = [:]
            case let option:
                if block.options[option] == nil { block.options[option] = value }
            }
        }
        blocks.append(block)
    }

    /// The words of a line's value; quotes keep spaces in one.
    private static func tokens(_ value: some StringProtocol) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inQuotes = false
        for character in value {
            if character == "\"" {
                inQuotes.toggle()
            } else if !inQuotes, character.isWhitespace {
                if !current.isEmpty { tokens.append(current) }
                current = ""
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    private static func files(matching pattern: String, in directory: URL) -> [URL] {
        let path = (pattern as NSString).expandingTildeInPath
        var found = glob_t()
        defer { globfree(&found) }
        guard glob(path.hasPrefix("/") ? path : directory.appendingPathComponent(path).path, GLOB_BRACE, nil, &found) == 0 else { return [] }
        return (0 ..< Int(found.gl_matchc)).compactMap { index in
            found.gl_pathv[index].map { URL(fileURLWithPath: String(cString: $0)) }
        }.filter { !$0.hasDirectoryPath }
    }
}
