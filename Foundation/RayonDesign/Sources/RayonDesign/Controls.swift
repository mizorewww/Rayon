//
//  Controls.swift
//  RayonDesign
//
//  The primary action of a view, destructive buttons and segmented controls.
//

import SwiftUI

// MARK: - Small symbols

/// A bare symbol, such as the x in a search field, that takes a click a
/// little beside it too. A button takes none outside its own bounds, so
/// they grow, and the layout does not see it.
public struct SmallSymbolButtonStyle: PrimitiveButtonStyle {
    public func makeBody(configuration: Configuration) -> some View {
        Button(action: configuration.trigger) {
            configuration.label
                .padding(7)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(-7)
    }
}

public extension PrimitiveButtonStyle where Self == SmallSymbolButtonStyle {
    static var smallSymbol: Self { Self() }
}

// MARK: - Liquid Glass actions

public extension View {
    /// The one primary action of a view: Liquid Glass prominent on macOS 26 / iOS 26,
    /// a prominent bordered capsule before that.
    @ViewBuilder
    func rxPrimaryAction() -> some View {
        if #available(macOS 26.0, iOS 26.0, *) {
            buttonStyle(.glassProminent).tint(.rxAccent)
        } else {
            buttonStyle(.borderedProminent).tint(.rxAccent)
        }
    }

    /// A destructive button's icon is red like its title. iOS gives it the app's
    /// color: in a menu by the tint, in a list by the row's.
    func destructiveIcon() -> some View {
        #if os(iOS)
            tint(.rxDanger).listItemTint(Color.rxDanger)
        #else
            self
        #endif
    }

    /// A segmented picker. The chosen segment is a selection, not an action:
    /// on the Mac it is gray, as a chosen row is.
    func rxSegmentedPicker() -> some View {
        #if os(macOS)
            pickerStyle(.segmented).tint(.rxSegmentSelected)
        #else
            pickerStyle(.segmented)
        #endif
    }
}
