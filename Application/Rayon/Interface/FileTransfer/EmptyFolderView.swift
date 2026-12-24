//
//  EmptyFolderView.swift
//  Rayon
//
//  Shown for a folder without files: that it is empty, or why the server
//  would not list it.
//

import RayonModule
import SwiftUI

struct EmptyFolderView: View {
    @ObservedObject var context: FileTransferContext

    var body: some View {
        if let failure = context.failure {
            ContentUnavailableView {
                Label(failure, systemImage: "exclamationmark.triangle")
            } actions: {
                Button("Try Again") { context.loadCurrentFileList() }
            }
        } else {
            ContentUnavailableView("Empty folder", systemImage: "folder")
        }
    }
}
