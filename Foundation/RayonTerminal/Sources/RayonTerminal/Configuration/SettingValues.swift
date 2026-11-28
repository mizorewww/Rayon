import Foundation

/// How compound values are read and written: a pair of numbers, scroll
/// speeds, durations and lengths.
enum PairValue {
    /// `a,b` or one value for both; scroll speeds are `precision:a,discrete:b`.
    static func parse(_ raw: String, scroll: Bool, fallback: [String] = ["1", "3"]) -> (values: [String], linked: Bool) {
        if scroll && (raw.isEmpty || raw.contains(":")) {
            var values = fallback
            for item in raw.components(separatedBy: ",") {
                let pair = item.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                if pair.count == 2, Double(pair[1]) != nil {
                    if pair[0] == "precision" { values[0] = pair[1] }
                    if pair[0] == "discrete" { values[1] = pair[1] }
                }
            }
            return (values, false)
        }
        let parts = raw.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let first = parts.first ?? "0"
        return ([first, parts.count > 1 ? parts[1] : first], parts.count < 2)
    }

    static func render(_ a: String, _ b: String, linked: Bool, scroll: Bool) -> String {
        if scroll { return "precision:\(a),discrete:\(b)" }
        return linked ? a : "\(a),\(b)"
    }
}

/// `font-feature` as Ghostty reads it (HarfBuzz's syntax, roughly): a
/// four-letter tag, `+tag` or `-tag`, `tag=2` or `tag 2`, `tag on` or
/// `tag off`; one value may list several, separated by commas. Ghostty
/// passes over a feature it cannot read without saying so, so a value
/// typed in Settings is checked here, as Ghostty's own parser
/// (`font/shaper/feature.zig`) does.
enum FontFeatureValue {
    static func validate(_ value: String) throws {
        for item in value.split(separator: ",") where !item.allSatisfy({ $0 == " " || $0 == "\t" }) {
            guard isFeature(item) else {
                let shown = item.trimmingCharacters(in: .whitespaces)
                throw ConfigError(String(localized: "font-feature \"\(shown)\" is not an OpenType feature; use a four-letter tag such as liga, -liga, ss07 or cv01=2", bundle: .module))
            }
        }
    }

    static func isFeature(_ item: Substring) -> Bool {
        func isSpace(_ byte: UInt8) -> Bool { byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\t") }
        // Quote marks around the tag are allowed and ignored.
        func isQuote(_ byte: UInt8) -> Bool { byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'") }
        var bytes = Array(item.utf8)[...]
        while let byte = bytes.first, isSpace(byte) { bytes.removeFirst() }
        let signed = bytes.first == UInt8(ascii: "+") || bytes.first == UInt8(ascii: "-")
        if signed { bytes.removeFirst() }
        var tagLength = 0
        while tagLength < 4 {
            guard let byte = bytes.popFirst() else { return false }
            if !isQuote(byte) { tagLength += 1 }
        }
        while let byte = bytes.first, isSpace(byte) || isQuote(byte) || (byte == UInt8(ascii: "=") && !signed) {
            bytes.removeFirst()
        }
        guard !bytes.isEmpty else { return true }
        // A sign is the whole value; nothing may follow it.
        guard !signed else { return false }
        let rest = String(decoding: bytes, as: UTF8.self)
        if rest.utf8.allSatisfy({ (UInt8(ascii: "0") ... UInt8(ascii: "9")).contains($0) }) { return UInt32(rest) != nil }
        return ["on", "off"].contains(rest.trimmingCharacters(in: CharacterSet(charactersIn: " \t")).lowercased())
    }
}

/// Ghostty's durations: `1h30m`, `250ms`.
enum DurationValue {
    static let units = ["ns", "us", "ms", "s", "m", "h", "d", "y"]

    static func parse(_ source: String, allowEmpty: Bool) throws -> [(Int, String)] {
        var remaining = source.trimmingCharacters(in: .whitespacesAndNewlines)
        if remaining.isEmpty {
            if allowEmpty { return [] }
            throw ConfigError(String(localized: "A duration is required", bundle: .module))
        }
        var result: [(Int, String)] = []
        var seen: Set<String> = []
        while !remaining.isEmpty {
            remaining = remaining.trimmingCharacters(in: .whitespaces)
            if remaining.isEmpty { break }
            let digits = remaining.prefix { $0.isASCII && $0.isNumber }
            guard !digits.isEmpty, let number = Int(digits) else { throw ConfigError(String(localized: "Expected a whole number", bundle: .module)) }
            remaining.removeFirst(digits.count)
            // The longest unit first: "ms" before "m".
            guard let unit = units.sorted(by: { $0.count > $1.count }).first(where: { remaining.hasPrefix($0) }) else {
                throw ConfigError(String(localized: "Missing or unknown unit (ns, us, ms, s, m, h, d, y)", bundle: .module))
            }
            guard seen.insert(unit).inserted else { throw ConfigError(String(localized: "\(unit) appears twice", bundle: .module)) }
            remaining.removeFirst(unit.count)
            result.append((number, unit))
        }
        return result
    }

    static func describe(_ segments: [(Int, String)]) -> String {
        segments.map { describe($0.0, $0.1) }.joined(separator: ", ")
    }

    private static func describe(_ count: Int, _ unit: String) -> String {
        switch unit {
        case "ns": String(localized: "\(count) nanoseconds", bundle: .module)
        case "us": String(localized: "\(count) microseconds", bundle: .module)
        case "ms": String(localized: "\(count) milliseconds", bundle: .module)
        case "s": String(localized: "\(count) seconds", bundle: .module)
        case "m": String(localized: "\(count) minutes", bundle: .module)
        case "h": String(localized: "\(count) hours", bundle: .module)
        case "d": String(localized: "\(count) days", bundle: .module)
        case "y": String(localized: "\(count) years", bundle: .module)
        default: "\(count) \(unit)"
        }
    }
}

/// A metric adjustment: points, or a percentage of the default (`20%`).
enum LengthValue {
    static func parse(_ raw: String) -> (number: String, percent: Bool) {
        raw.hasSuffix("%") ? (String(raw.dropLast()), true) : (raw, false)
    }

    static func render(_ number: String, percent: Bool) -> String {
        number.isEmpty ? "" : number + (percent ? "%" : "")
    }
}

extension Double {
    private static let posixNumberFormat = FloatingPointFormatStyle<Double>(locale: Locale(identifier: "en_US_POSIX"))
        .grouping(.never)
        .precision(.fractionLength(0 ... 4))

    /// As a config value: no exponent, no grouping, a "." separator whatever
    /// the region, and no trailing zeros.
    var configText: String {
        formatted(Self.posixNumberFormat)
    }
}
