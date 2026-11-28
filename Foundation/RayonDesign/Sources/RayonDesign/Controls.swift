//
//  Controls.swift
//  RayonDesign
//
//  Form field wrappers and primary toolbar button helpers.
//

import SwiftUI

// MARK: - Text fields

/// Caption label above a field, optional help or error underneath.
public struct RXField<Content: View>: View {
    let label: LocalizedStringResource
    let help: LocalizedStringResource?
    /// The problem with the value, as its own description says it.
    let error: String?
    let content: Content

    public init(_ label: LocalizedStringResource, help: LocalizedStringResource? = nil, error: String? = nil, @ViewBuilder content: () -> Content) {
        self.label = label
        self.help = help
        self.error = error
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CapsLabel(label)
            content
            if let error, !error.isEmpty {
                HelpText(verbatim: error, isError: true)
            } else if let help {
                HelpText(help)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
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

}
