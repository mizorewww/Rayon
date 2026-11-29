//
//  RemoteFile+Display.swift
//  Rayon
//
//  How a remote file's details read in the file lists.
//

import RayonModule
import SwiftUI

extension FileTransferContext.RemoteFile {
    var symbol: String {
        if isFolder { return "folder" }
        if fstat.isLink { return "link" }
        return "doc"
    }

    var sizeText: String {
        isFolder ? "—" : RXFormat.bytesString(Double(fstat.size ?? 0))
    }

    var modifiedText: String {
        fstat.modificationDate.map { $0.formatted(.dateTime.year().month(.abbreviated).day().hour().minute()) } ?? "—"
    }

    var ownerText: String {
        fstat.ownerUID == 0 ? "root" : String(fstat.ownerUID)
    }
}

extension RemoteFileComparator.Field {
    var title: LocalizedStringResource {
        switch self {
        case .name: "Name"
        case .size: "Size"
        case .modified: "Modified"
        case .kind: "Kind"
        }
    }
}
