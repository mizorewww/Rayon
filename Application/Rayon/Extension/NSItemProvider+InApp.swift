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
    /// A terminal, by its id. An item and not data: Ghostty's view takes data
    /// dropped on it for a file, and typed the path of a copy into the shell
    /// instead of leaving the drop to the split.
    static let rayonTerminal = UTType(exportedAs: "me.mizorewww.rayon.terminal")
    /// A file open in the editor, by its id.
    static let rayonDocument = UTType(exportedAs: "me.mizorewww.rayon.document")
}

extension NSItemProvider {
    convenience init(dragging id: UUID, as type: UTType) {
        self.init(item: Data(id.uuidString.utf8) as NSData, typeIdentifier: type.identifier)
    }
}
