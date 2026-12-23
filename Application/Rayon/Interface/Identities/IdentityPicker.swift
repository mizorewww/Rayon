//
//  IdentityPicker.swift
//  Rayon
//
//  The identity a new server signs in with, when none signs in on its own:
//  a Table on the Mac, a List on iPhone and iPad, and New Identity.
//

import RayonModule
import SwiftUI

struct IdentityPicker: View {
    /// Hears the identity chosen; nil when cancelled.
    let onComplete: (RDIdentity.ID?) -> Void

    @Environment(\.dismiss) private var dismiss
    private var store: RayonStore { .shared }
    @State private var selection: RDIdentity.ID?
    @State private var creating = false
    @State private var sortOrder = [KeyPathComparator(\RDIdentity.username, comparator: .localizedStandard)]

    var body: some View {
        identities
            .overlay {
                if store.identities.isEmpty {
                    ContentUnavailableView {
                        Label("No identities yet", systemImage: "person.badge.key")
                    } actions: {
                        Button("New Identity") { creating = true }
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                        onComplete(nil)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Choose") {
                        dismiss()
                        onComplete(selection)
                    }
                    .disabled(selection == nil)
                }
                ToolbarItem(placement: newIdentityPlacement) {
                    Button("New Identity", systemImage: "plus") { creating = true }
                }
            }
            .modalSheet("Choose Identity", width: 500, height: 360)
            .sheet(isPresented: $creating) {
                IdentityEditor(identity: nil) { created in selection = created }
            }
    }

    /// A Mac's sheet has no toolbar: its buttons stand in the row below, which
    /// leaves out a primary action.
    private var newIdentityPlacement: ToolbarItemPlacement {
        #if os(macOS)
            .automatic
        #else
            .primaryAction
        #endif
    }

    #if os(macOS)
        private var identities: some View {
            Table(store.identities.sorted(using: sortOrder), selection: $selection, sortOrder: $sortOrder) {
                TableColumn("Username", value: \.username, comparator: .localizedStandard) { identity in
                    Text(identity.username)
                }
                TableColumn("Authentication") { identity in
                    Text(identity.authDescription).foregroundStyle(.secondary)
                        .skippedByTypeSelect()
                }
                TableColumn("Group", value: \.group, comparator: .localizedStandard) { identity in
                    Text(identity.group.isEmpty ? "Default" : "\(identity.group)").foregroundStyle(.secondary)
                        .skippedByTypeSelect()
                }
            }
            .alternatingRowBackgrounds(.disabled)
            .clipShape(RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                    .strokeBorder(Color.rxHairline, lineWidth: 1)
            )
        }
    #else
        private var identities: some View {
            List(store.identities.sorted(using: sortOrder), selection: $selection) { identity in
                IdentityRow(identity: identity)
            }
            .environment(\.editMode, .constant(.active))
        }
    #endif
}
