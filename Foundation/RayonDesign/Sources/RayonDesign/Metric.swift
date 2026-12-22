//
//  Metric.swift
//  RayonDesign
//

import SwiftUI

/// A number with its unit beside it, baseline-aligned. One `.xl` per card.
public struct MetricView: View {
    public enum Size {
        case xl
        case md
    }

    let value: String
    let unit: String
    let size: Size

    public init(_ value: String, unit: String = "", size: Size = .xl) {
        self.value = value
        self.unit = unit
        self.size = size
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: RX.Space.s1) {
            Text(value)
                .font(size == .xl ? .rxMetricXL : .rxMetricMD)
                .foregroundStyle(.rxInk)
                .contentTransition(.numericText())
                .animation(.snappy(duration: 0.22), value: value)
            if !unit.isEmpty {
                Text(unit)
                    .font(size == .xl ? .rxUnit : .rxHelp.weight(.medium))
                    .foregroundStyle(.rxInk)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }
}

/// Caption above a medium metric, used in a card's sub-metric row.
private struct LabeledMetric: View {
    let label: LocalizedStringResource
    let value: String
    let unit: String
    let swatch: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: RX.Space.s1) {
            HStack(spacing: 6) {
                if let swatch {
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(swatch)
                        .frame(width: 8, height: 8)
                }
                CapsLabel(label)
            }
            MetricView(value, unit: unit, size: .md)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Sub-metrics split by `hairline` dividers, `space-5` below the headline metric.
public struct SubMetricRow: View {
    let items: [Item]

    public struct Item: Identifiable {
        /// Stable across rebuilds; one row must not repeat a label.
        public var id: String { label.key }
        let label: LocalizedStringResource
        let value: String
        let unit: String
        let swatch: Color?

        public init(_ label: LocalizedStringResource, value: String, unit: String = "", swatch: Color? = nil) {
            self.label = label
            self.value = value
            self.unit = unit
            self.swatch = swatch
        }
    }

    public init(_ items: [Item]) {
        self.items = items
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    Hairline(vertical: true)
                        .padding(.horizontal, RX.Space.s3)
                }
                LabeledMetric(label: item.label, value: item.value, unit: item.unit, swatch: item.swatch)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Facts row under a page title (four columns of caption + value).
public struct FactsRow: View {
    public struct Fact: Identifiable {
        /// Stable across rebuilds; one row must not repeat a label.
        public var id: String { label.key }
        let label: LocalizedStringResource
        let value: String
        let monospaced: Bool
        let redacted: Bool

        public init(_ label: LocalizedStringResource, value: String, monospaced: Bool = false, redacted: Bool = false) {
            self.label = label
            self.value = value
            self.monospaced = monospaced
            self.redacted = redacted
        }
    }

    let facts: [Fact]
    public init(_ facts: [Fact]) {
        self.facts = facts
    }

    public var body: some View {
        HStack(alignment: .top, spacing: RX.Space.s4) {
            ForEach(facts) { fact in
                VStack(alignment: .leading, spacing: RX.Space.s1) {
                    CapsLabel(fact.label)
                    RedactableText(fact.value, redacted: fact.redacted)
                        .font(fact.monospaced ? .rxCode.weight(.medium) : .rxMetricMD)
                        .foregroundStyle(.rxInk)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: RX.Space.s2)
            }
        }
    }
}

public enum RXFormat {
    private static let byteStyle = ByteCountFormatStyle(
        style: .memory,
        allowedUnits: .all,
        spellsOutZero: false,
        includesActualByteCount: false
    )

    /// `23 %` style percentages: integers.
    public static func percent(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        return Int(value.rounded()).formatted(.number.grouping(.never))
    }

    /// One decimal for rates and sizes.
    public static func oneDecimal(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        return value.formatted(.number.precision(.fractionLength(1)).grouping(.never))
    }

    /// Splits a byte count into a number and a unit (`1.4`, `MB`) using `ByteCountFormatStyle`.
    public static func bytes(_ bytes: Double) -> (value: String, unit: String) {
        let count = Int64(max(0, bytes.isFinite ? bytes : 0).rounded())
        let attributed = byteStyle.attributed.format(count)
        var number = ""
        var unit = ""
        for run in attributed.runs {
            if run.byteCount == .value {
                number += String(attributed[run.range].characters)
            } else if case .unit = run.byteCount {
                unit += String(attributed[run.range].characters)
            }
        }
        return (number.isEmpty ? byteStyle.format(count) : number, unit)
    }

    public static func bytesString(_ value: Double) -> String {
        let count = Int64(max(0, value.isFinite ? value : 0).rounded())
        return byteStyle.format(count)
    }

    public static func rate(_ bytesPerSecond: Double) -> (value: String, unit: String) {
        let pair = bytes(bytesPerSecond)
        return (pair.value, pair.unit.isEmpty ? "/s" : "\(pair.unit)/s")
    }

    public static func rateString(_ bytesPerSecond: Double) -> String {
        let pair = rate(bytesPerSecond)
        return "\(pair.value) \(pair.unit)"
    }

    /// "41 days, 3 hr" style uptime.
    public static func duration(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "—" }
        return Duration.seconds(seconds).formatted(
            .units(allowed: [.days, .hours, .minutes], width: .abbreviated, maximumUnitCount: 2)
        )
    }

    /// "2 min ago", "Yesterday" style relative dates; "Never" before 1971.
    public static func relative(_ date: Date, unitsStyle: Date.RelativeFormatStyle.UnitsStyle = .wide) -> String {
        if date.timeIntervalSince1970 < 86400 * 365 { return String(localized: "Never", bundle: .module) }
        if abs(date.timeIntervalSinceNow) < 60 { return String(localized: "Now", bundle: .module) }
        return date.formatted(.relative(presentation: .named, unitsStyle: unitsStyle))
    }
}

/// `RXFormat.relative`, kept true while it is on screen.
public struct RXRelativeText: View {
    private let date: Date
    private let unitsStyle: Date.RelativeFormatStyle.UnitsStyle

    public init(_ date: Date, unitsStyle: Date.RelativeFormatStyle.UnitsStyle = .wide) {
        self.date = date
        self.unitsStyle = unitsStyle
    }

    public var body: some View {
        TimelineView(.everyMinute) { _ in
            Text(RXFormat.relative(date, unitsStyle: unitsStyle))
        }
    }
}
