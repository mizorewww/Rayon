import Darwin
import Foundation
import GhosttyKit
import GhosttyTerminal
import Synchronization

/// Direct bridge to `libghostty` config validation and color resolution APIs.
enum GhosttyConfigRuntime {
    private static let initialized: Void = {
        if let path = GhosttyRuntimeResources.directoryURL?.path {
            setenv("GHOSTTY_RESOURCES_DIR", path, 0)
        }
        _ = ghostty_init(0, nil)
    }()

    private static let colorCache = Mutex<[String: TerminalColor?]>([:])

    static func ensureInitialized() {
        _ = initialized
    }

    /// Runs `body` with a finalized `ghostty_config_t` loaded from `contents`.
    static func withLoadedConfig<R>(_ contents: String, _ body: (ghostty_config_t) -> R) -> R? {
        ensureInitialized()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("rayon-ghostty-\(UUID().uuidString).conf")
        do {
            try contents.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            return nil
        }
        defer { try? FileManager.default.removeItem(at: url) }
        guard let cfg = ghostty_config_new() else { return nil }
        defer { ghostty_config_free(cfg) }
        ghostty_config_load_file(cfg, url.path)
        ghostty_config_finalize(cfg)
        return body(cfg)
    }

    /// Returns Ghostty's own diagnostic messages for `contents` (empty when valid).
    static func diagnostics(for contents: String) -> [String] {
        withLoadedConfig(contents) { cfg in
            let count = ghostty_config_diagnostics_count(cfg)
            guard count > 0 else { return [] }
            return (0 ..< count).compactMap { index in
                guard let ptr = ghostty_config_get_diagnostic(cfg, index).message else { return nil }
                return String(cString: ptr)
            }
        } ?? []
    }

    /// Resolves any Ghostty color literal (`#RRGGBB`, `#RGB`, `RRGGBB`, or X11/CSS color name)
    /// into a `GhosttyTerminal.TerminalColor` via `ghostty_config_get`.
    static func resolveColor(_ raw: String) -> TerminalColor? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let hex = trimmed.hasPrefix("#") ? Substring(trimmed.dropFirst()) : Substring(trimmed)
        if hex.utf8.count == 6, let value = UInt32(hex, radix: 16) {
            return TerminalColor(
                red: UInt8((value >> 16) & 0xFF),
                green: UInt8((value >> 8) & 0xFF),
                blue: UInt8(value & 0xFF)
            )
        }
        let key = trimmed.lowercased()
        if let cached = colorCache.withLock({ $0[key] }) {
            return cached
        }
        let resolved: TerminalColor? = withLoadedConfig("background = \(trimmed)\n") { cfg in
            guard ghostty_config_diagnostics_count(cfg) == 0 else { return nil }
            let field = "background"
            var rawColor = ghostty_config_color_s()
            guard ghostty_config_get(cfg, &rawColor, field, UInt(field.utf8.count)) else { return nil }
            return TerminalColor(red: rawColor.r, green: rawColor.g, blue: rawColor.b)
        } ?? nil
        colorCache.withLock { $0[key] = .some(resolved) }
        return resolved
    }
}

/// Ghostty's config syntax, read into Rayon's settings for
/// "Import from Ghostty…". Supports `config-file` includes (including `?optional`
/// paths) and validates loaded files with `libghostty` while keeping only
/// options in Rayon's catalog.
enum GhosttyConfigImport {
    /// Parses `text` (and any relative `config-file` includes when `baseDirectory`
    /// is provided), returning catalog options in order and skipped non-catalog keys.
    static func parse(_ text: String, baseDirectory: URL? = nil) -> (values: [String: [String]], skipped: [String]) {
        var values: [String: [String]] = [:]
        var skipped: [String] = []
        var visited: Set<String> = []
        parseInto(text: text, baseDirectory: baseDirectory, visited: &visited, values: &values, skipped: &skipped)
        return (values, skipped)
    }

    static func loadFiles(_ urls: [URL]) -> (values: [String: [String]], skipped: [String])? {
        var values: [String: [String]] = [:]
        var skipped: [String] = []
        var visited: Set<String> = []
        var loadedAny = false
        for url in urls {
            let standardized = url.standardizedFileURL
            guard let text = try? String(contentsOf: standardized, encoding: .utf8) else { continue }
            loadedAny = true
            visited.insert(standardized.path)
            // Touch libghostty's own loader so Ghostty validates file syntax/encoding.
            GhosttyConfigRuntime.ensureInitialized()
            if let cfg = ghostty_config_new() {
                ghostty_config_load_file(cfg, standardized.path)
                ghostty_config_finalize(cfg)
                ghostty_config_free(cfg)
            }
            parseInto(
                text: text,
                baseDirectory: standardized.deletingLastPathComponent(),
                visited: &visited,
                values: &values,
                skipped: &skipped
            )
        }
        return loadedAny ? (values, skipped) : nil
    }

    private static func parseInto(
        text: String,
        baseDirectory: URL?,
        visited: inout Set<String>,
        values: inout [String: [String]],
        skipped: inout [String]
    ) {
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.hasPrefix("#"), let separator = line.firstIndex(of: "=") else { continue }
            let key = line[..<separator].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { continue }
            var value = line[line.index(after: separator)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
                value = String(value.dropFirst().dropLast())
            }
            if key == "config-file", let baseDirectory {
                let target = value.hasPrefix("?") ? String(value.dropFirst()) : value
                guard !target.isEmpty else { continue }
                let resolved = target.hasPrefix("/")
                    ? URL(fileURLWithPath: target).standardizedFileURL
                    : baseDirectory.appendingPathComponent(target).standardizedFileURL
                if visited.insert(resolved.path).inserted,
                   let included = try? String(contentsOf: resolved, encoding: .utf8)
                {
                    parseInto(
                        text: included,
                        baseDirectory: resolved.deletingLastPathComponent(),
                        visited: &visited,
                        values: &values,
                        skipped: &skipped
                    )
                }
                continue
            }
            guard SettingCatalog.shared.setting(key) != nil else {
                if !skipped.contains(key) { skipped.append(key) }
                continue
            }
            // An empty value puts the option back to its default.
            if value.isEmpty {
                values[key] = nil
            } else if SettingCatalog.shared.setting(key)?.repeatable == true {
                values[key, default: []].append(value)
            } else {
                values[key] = [value]
            }
        }
    }

    #if os(macOS)
        /// Where Ghostty reads its configuration on a Mac, in the order it
        /// reads them; a later file wins.
        static var ghosttyFiles: [URL] {
            let home = FileManager.default.homeDirectoryForCurrentUser
            let xdg = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"].map { URL(filePath: $0, directoryHint: .isDirectory) }
                ?? home.appending(path: ".config", directoryHint: .isDirectory)
            let support = home.appending(path: "Library/Application Support/com.mitchellh.ghostty", directoryHint: .isDirectory)
            return [xdg.appending(path: "ghostty"), support].flatMap { [$0.appending(path: "config"), $0.appending(path: "config.ghostty")] }
        }
    #endif
}

struct ConfigError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
