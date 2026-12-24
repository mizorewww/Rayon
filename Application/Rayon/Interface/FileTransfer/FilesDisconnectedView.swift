//
//  FilesDisconnectedView.swift
//  Rayon
//
//  What Files says about a connection that is not well: above the folder
//  while it is made again, and in its place once it is lost for good or
//  could not be made.
//

import RayonModule
import SwiftUI

struct FilesReconnectingCard: View {
    let context: FileTransferContext

    var body: some View {
        ConnectionCard("Connection lost", "Connecting again. The folder stays as it was until then.") {
            ProgressView().controlSize(.small)
        } actions: {
            Button("Stop") { context.stopReconnecting() }
        }
    }
}

struct FilesDisconnectedView: View {
    @ObservedObject var context: FileTransferContext
    @AppSetting(AppSettings.serverRedaction) private var redaction

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "bolt.slash")
        } description: {
            if let failure = context.failure {
                Text(context.machine.message(failure, shownBy: redaction))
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
        let host = context.machine.name(shownBy: redaction)
        if context.destroyedSession { return "Connection closed" }
        return context.failure == nil ? "Disconnected from \(host)" : "Could not connect to \(host)"
    }
}
