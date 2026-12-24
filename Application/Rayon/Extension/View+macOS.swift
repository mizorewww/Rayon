//
//  View+macOS.swift
//  Rayon
//

#if os(macOS)
    import SwiftUI

    extension View {
        /// On the cells beside a table's name: typing jumps to a row by its
        /// name, and would otherwise by any text in it, such as its owner.
        /// A table goes by the first text a cell draws; it pays no heed to
        /// `typeSelectEquivalent`.
        func skippedByTypeSelect() -> some View {
            background { Text(verbatim: "") }
        }
    }
#endif
