//
//  MoreMenu+macOS.swift
//  Rayon
//

#if os(macOS)
    import SwiftUI

    extension View {
        /// The ⋯ menu at the end of a row or card: the icon alone, borderless.
        func moreMenu() -> some View {
            labelStyle(.iconOnly)
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .tint(.secondary)
                .menuIndicator(.hidden)
                .fixedSize()
        }
    }
#endif
