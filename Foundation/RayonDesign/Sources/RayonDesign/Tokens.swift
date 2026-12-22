//
//  Tokens.swift
//  RayonDesign
//
//  Color, type, spacing and radius tokens of the Rayon design system.
//

import SwiftUI

#if canImport(AppKit) && !targetEnvironment(macCatalyst)
    import AppKit
#elseif canImport(UIKit)
    import UIKit
#endif

// MARK: - Spacing, radius, metrics

public enum RX {
    /// 4pt alignment grid.
    public enum Space {
        public static let s1: CGFloat = 4
        public static let s2: CGFloat = 8
        public static let s3: CGFloat = 12
        public static let s4: CGFloat = 16
        public static let s5: CGFloat = 20
        public static let s6: CGFloat = 24
    }

    public enum Radius {
        public static let sm: CGFloat = 5
        public static let md: CGFloat = 7
        public static let lg: CGFloat = 10
        public static let card: CGFloat = 18
    }

    /// Every button, field, segmented control and pill.
    public static let controlHeight: CGFloat = 28
    public static let sidebarWidth: CGFloat = 216
    public static let tableRowHeight: CGFloat = 40
}

// MARK: - Colors

extension Color {
    /// Builds an appearance-aware color from `0xRRGGBBAA` literals.
    init(rxLight light: UInt32, dark: UInt32) {
        #if canImport(AppKit) && !targetEnvironment(macCatalyst)
            let color = NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                return NSColor(rxRGBA: isDark ? dark : light)
            }
            self.init(nsColor: color)
        #else
            let color = UIColor { traits in
                UIColor(rxRGBA: traits.userInterfaceStyle == .dark ? dark : light)
            }
            self.init(uiColor: color)
        #endif
    }
}

#if canImport(AppKit) && !targetEnvironment(macCatalyst)
    extension NSColor {
        convenience init(rxRGBA value: UInt32) {
            self.init(
                srgbRed: CGFloat((value >> 24) & 0xFF) / 255,
                green: CGFloat((value >> 16) & 0xFF) / 255,
                blue: CGFloat((value >> 8) & 0xFF) / 255,
                alpha: CGFloat(value & 0xFF) / 255
            )
        }
    }

#else
    extension UIColor {
        convenience init(rxRGBA value: UInt32) {
            self.init(
                red: CGFloat((value >> 24) & 0xFF) / 255,
                green: CGFloat((value >> 16) & 0xFF) / 255,
                blue: CGFloat((value >> 8) & 0xFF) / 255,
                alpha: CGFloat(value & 0xFF) / 255
            )
        }
    }
#endif

/// Color tokens. Usage notes follow the design system's token table.
public extension ShapeStyle where Self == Color {
    /// Window background behind the sidebar and the card grid.
    static var rxWindow: Color { RXPalette.window }
    /// Card fill.
    static var rxSurface: Color { RXPalette.surface }
    /// Tracks of segmented controls and usage bars; inset areas inside a card.
    static var rxSurfaceSunken: Color { RXPalette.surfaceSunken }
    /// Fill of toolbar status pills.
    static var rxPill: Color { RXPalette.pill }
    /// 1px dividers, list separators, chart gridlines.
    static var rxHairline: Color { RXPalette.hairline }
    /// 1px border of bordered buttons, fields and segmented tracks.
    static var rxControlBorder: Color { RXPalette.controlBorder }
    /// Primary text and numbers.
    static var rxInk: Color { RXPalette.ink }
    /// Captions, section labels and units.
    static var rxInkSecondary: Color { RXPalette.inkSecondary }
    /// Chart axes and scale hints on `surface` only.
    static var rxInkTertiary: Color { RXPalette.inkTertiary }
    /// Rayon indigo: first data series, selection, links, focus.
    static var rxAccent: Color { RXPalette.accent }
    /// Text and icons on an `accent` fill.
    static var rxOnAccent: Color { RXPalette.onAccent }
    /// Second data series.
    static var rxSeries2: Color { RXPalette.series2 }
    static var rxSeries2Fill: Color { RXPalette.series2Fill }
    static var rxAccentFill: Color { RXPalette.accentFill }
    static var rxSuccess: Color { RXPalette.success }
    static var rxSuccessHalo: Color { RXPalette.successHalo }
    static var rxWarning: Color { RXPalette.warning }
    static var rxDanger: Color { RXPalette.danger }
    static var rxRowSelected: Color { RXPalette.rowSelected }
    #if os(macOS)
        /// The tint of a segmented control whose chosen segment is a selection,
        /// not an action. It has to be opaque: the label turns black or white by it.
        static var rxSegmentSelected: Color { RXPalette.segmentSelected }
    #endif
    static var rxRowHover: Color { RXPalette.rowHover }
    /// Terminal surface in both themes; also code previews.
    static var rxTerminalBackground: Color { RXPalette.terminalBackground }
}

extension ShapeStyle where Self == Color {
    static var rxTerminalForeground: Color { RXPalette.terminalForeground }
}

enum RXPalette {
    static let window = Color(rxLight: 0xECEF_F6FF, dark: 0x1617_1CFF)
    #if os(macOS)
        static let surface = Color(rxLight: 0xFFFF_FFC2, dark: 0x282A_32B8)
    #else
        static let surface = Color(rxLight: 0xFFFF_FFBF, dark: 0x2628_30B3)
    #endif
    static let surfaceSunken = Color(rxLight: 0x1014_2613, dark: 0x0708_0E59)
    static let pill = Color(rxLight: 0xFFFF_FFD6, dark: 0x2F31_3AC4)
    static let hairline = Color(rxLight: 0x1216_261C, dark: 0xFFFF_FF1F)
    static let controlBorder = Color(rxLight: 0x1216_2647, dark: 0xFFFF_FF42)
    static let ink = Color(rxLight: 0x1617_1DFF, dark: 0xF5F6_FAFF)
    static let inkSecondary = Color(rxLight: 0x5053_5EFF, dark: 0xACAF_BAFF)
    static let inkTertiary = Color(rxLight: 0x686C_7AFF, dark: 0x8C90_9EFF)
    static let accent = Color(rxLight: 0x4B49_C8FF, dark: 0x8583_FFFF)
    static let onAccent = Color(rxLight: 0xFFFF_FFFF, dark: 0xFFFF_FFFF)
    static let series2 = Color(rxLight: 0x3B94_D6FF, dark: 0x6CBC_F2FF)
    static let series2Fill = Color(rxLight: 0x3B94_D633, dark: 0x6CBC_F229)
    static let accentFill = Color(rxLight: 0x4B49_C826, dark: 0x8583_FF2E)
    static let success = Color(rxLight: 0x24A1_48FF, dark: 0x34D1_58FF)
    static let successHalo = Color(rxLight: 0x24A1_4826, dark: 0x34D1_5833)
    static let warning = Color(rxLight: 0xA864_00FF, dark: 0xFFB3_40FF)
    static let danger = Color(rxLight: 0xD930_25FF, dark: 0xFF69_61FF)
    #if os(macOS)
        static let rowSelected = Color(rxLight: 0x1216_261F, dark: 0xFFFF_FF24)
        static let segmentSelected = Color(rxLight: 0xFFFF_FFFF, dark: 0x5E5E_5EFF)
    #else
        static let rowSelected = Color(rxLight: 0x4B49_C824, dark: 0x8583_FF33)
    #endif
    static let rowHover = Color(rxLight: 0x1216_260E, dark: 0xFFFF_FF12)
    static let terminalBackground = Color(rxLight: 0x1617_1AFF, dark: 0x1213_16FF)
    static let terminalForeground = Color(rxLight: 0xE6E7_EAFF, dark: 0xE6E7_EAFF)
}

// MARK: - Type

extension Font {
    /// One per page, top-left of the content column.
    #if os(macOS)
        static let rxPageTitle = Font.largeTitle.bold()
    #else
        static let rxPageTitle = Font.title2.bold()
    #endif
    /// The headline number of a card.
    #if os(macOS)
        static let rxMetricXL = Font.largeTitle.weight(.semibold).monospacedDigit()
    #else
        static let rxMetricXL = Font.title.weight(.semibold).monospacedDigit()
    #endif
    /// Section titles above a card group on a page.
    static let rxSectionTitle = Font.headline
    /// Unit after a metric number.
    #if os(macOS)
        static let rxUnit = Font.body.weight(.medium)
    #else
        static let rxUnit = Font.subheadline.weight(.medium)
    #endif
}

public extension Font {
    /// Sub-metrics and header values.
    #if os(macOS)
        static let rxMetricMD = Font.title3.weight(.semibold).monospacedDigit()
    #else
        static let rxMetricMD = Font.callout.weight(.semibold).monospacedDigit()
    #endif
    /// Default text: rows, form labels.
    static let rxBody = Font.body
    /// Row titles, values in a usage list.
    static let rxBodyStrong = Font.headline
    /// Card titles and metric labels (always uppercase, use `CapsLabel`).
    static let rxCaption = Font.caption.weight(.medium)
    /// One-sentence descriptions under a title.
    #if os(macOS)
        static let rxHelp = Font.subheadline
    #else
        static let rxHelp = Font.footnote
    #endif
    /// Chart axis and scale labels.
    static let rxAxis = Font.caption2.monospacedDigit()
    /// Addresses, ports, commands, paths and keys.
    #if os(macOS)
        static let rxCode = Font.callout.monospaced()
    #else
        static let rxCode = Font.footnote.monospaced()
    #endif
}

/// Letter spacing of `caption-caps` (0.04em of 11pt).
public let rxCapsTracking: CGFloat = 0.44
