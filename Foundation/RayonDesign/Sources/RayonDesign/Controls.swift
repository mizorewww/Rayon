//
//  Controls.swift
//  RayonDesign
//
//  Primary toolbar button helpers.
//

import SwiftUI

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

}
