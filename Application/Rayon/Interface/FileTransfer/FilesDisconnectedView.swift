//
//  FilesDisconnectedView.swift
//  Rayon
//
//  Shown in a folder's place once its connection is lost for good, or could
//  not be made: from which server, why, and how to make it again.
//

import RayonModule
import SwiftUI

struct FilesDisconnectedView: View {
    @ObservedObject var context: FileTransferContext

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "bolt.slash")
        } description: {
            if let failure = context.failure {
                Text(failure)
            } else if !context.destroyedSession {
                Text("The folder is listed again once you reconnect.")
            }
        } actions: {
            if !context.destroyedSession {
                Button("Reconnect") { context.processBootstrap() }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private var title: LocalizedStringKey {
        let host = context.machine.nameInQuestions
        if context.destroyedSession { return "Connection closed" }
        return context.failure == nil ? "Disconnected from \(host)" : "Could not connect to \(host)"
    }
}
