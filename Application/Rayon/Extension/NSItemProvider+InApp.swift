//
//  NSItemProvider+InApp.swift
//  Rayon
//
//  What is dragged from one place in the app to another. Each kind has a type
//  of its own: a drag that ended nowhere is not heard of, so with plain text
//  the next text dragged over the app would be taken for it.
//

import Foundation
import UniformTypeIdentifiers

extension UTType {
    /// A terminal, by its id.
    static let rayonTerminal = UTType(exportedAs: "me.mizorewww.rayon.terminal")
    /// A file open in the editor, by its id.
    static let rayonDocument = UTType(exportedAs: "me.mizorewww.rayon.document")
}

extension NSItemProvider {
    convenience init(dragging id: UUID, as type: UTType) {
        self.init(item: Data(id.uuidString.utf8) as NSData, typeIdentifier: type.identifier)
    }
}
