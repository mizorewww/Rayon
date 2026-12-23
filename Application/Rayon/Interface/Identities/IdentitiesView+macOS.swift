//
//  IdentitiesView+macOS.swift
//  Rayon
//
//  Identities in a Table: sortable columns, several selected at once for
//  Delete, a double click or Return to edit.
//

#if os(macOS)
    import RayonModule
    import SwiftUI

    @MainActor
    @Observable
    final class IdentitiesPageModel {
        /// What is no longer listed must not stay selected.
        var searchText = "" {
            didSet { if searchText != oldValue { selection.removeAll() } }
        }

        var selection = Set<RDIdentity.ID>()

        func create() {
            IdentityActions.edit(nil) { [weak self] created in
                self?.selection = [created]
            }
        }
    }

    struct IdentitiesTrailingToolbar: View {
        @Bindable var model: IdentitiesPageModel

        var body: some View {
            HStack(spacing: 6) {
                ToolbarSearchField(text: $model.searchText, prompt: "Search identities")
                ToolbarAction("New Identity", systemImage: "plus", primary: true) { model.create() }
            }
        }
    }

    struct IdentitiesRouteChrome: View {
        let model: IdentitiesPageModel

        var body: some View {
            Color.clear
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                // Edit › Delete… (⌘⌫) deletes the selected rows.
                .focusedSceneValue(\.deleteSelection, model.selection.isEmpty ? nil : { [selection = model.selection] in
                    IdentityActions.delete(Array(selection))
                })
        }
    }

    struct IdentitiesView: View {
        @Bindable var model: IdentitiesPageModel
        private var store: RayonStore { .shared }
        @Environment(\.isPageVisible) private var isPageVisible
        @State private var sortOrder = [KeyPathComparator(\RDIdentity.username, comparator: .localizedStandard)]
        @State private var snapshotBox = PageSnapshotBox<Snapshot>()

        private struct Snapshot {
            let isEmpty: Bool
            let filtered: [RDIdentity]
            let serverCounts: [RDIdentity.ID: Int]
        }

        var body: some View {
            let snapshot = snapshotBox.snapshot(isVisible: isPageVisible) {
                let all = store.identities
                let key = model.searchText
                let filtered = all
                    .filter {
                        key.isEmpty || [$0.username, $0.group, $0.comment].contains { $0.localizedStandardContains(key) }
                    }
                    .sorted(using: sortOrder)
                var counts: [RDIdentity.ID: Int] = [:]
                for identity in filtered {
                    counts[identity.id] = store.serverCount(using: identity.id)
                }
                return Snapshot(isEmpty: all.isEmpty, filtered: filtered, serverCounts: counts)
            }

            PageCanvas(scrolls: false) {
                PageTitle("Identities")
            } content: {
                if snapshot.isEmpty {
                    ContentUnavailableView {
                        Label("No identities yet", systemImage: "person.badge.key")
                    } description: {
                        Text("A username with a password or key.")
                    } actions: {
                        Button("New Identity") { model.create() }
                            .buttonStyle(.borderedProminent)
                    }
                    .rxEmptyPage()
                } else {
                    table(snapshot: snapshot)
                }
            }
        }

        private func table(snapshot: Snapshot) -> some View {
            Table(snapshot.filtered, selection: $model.selection, sortOrder: $sortOrder) {
                TableColumn("Username", value: \.username, comparator: .localizedStandard) { identity in
                    Text(identity.username.isEmpty ? "No username" : "\(identity.username)")
                        .lineLimit(1)
                        .foregroundStyle(identity.username.isEmpty ? .secondary : .primary)
                }
                .width(min: 100, ideal: 150)
                TableColumn("Authentication") { identity in
                    Text(identity.authDescription)
                        .lineLimit(1)
                        .foregroundStyle(.secondary)
                        .skippedByTypeSelect()
                }
                .width(min: 100, ideal: 140)
                TableColumn("Group", value: \.group, comparator: .localizedStandard) { identity in
                    Text(identity.group.isEmpty ? "Default" : "\(identity.group)")
                        .lineLimit(1)
                        .foregroundStyle(.secondary)
                        .skippedByTypeSelect()
                }
                .width(min: 72, ideal: 100, max: 160)
                TableColumn("Automatic", value: \.authenticAutomatically.sortKey) { identity in
                    Text(identity.authenticAutomatically ? "Yes" : "No")
                        .lineLimit(1)
                        .foregroundStyle(.secondary)
                        .skippedByTypeSelect()
                }
                .width(min: 68, ideal: 80, max: 110)
                TableColumn("Servers") { identity in
                    Text("\(snapshot.serverCounts[identity.id] ?? 0)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .skippedByTypeSelect()
                }
                .width(min: 56, ideal: 68, max: 96)
            }
            .rxTableCard()
            .contextMenu(forSelectionType: RDIdentity.ID.self) { chosen in
                if chosen.count == 1, let identity = chosen.first {
                    IdentityContextMenu(identity: identity)
                } else if !chosen.isEmpty {
                    Button("Delete \(chosen.count) Identities…", systemImage: "trash", role: .destructive) {
                        IdentityActions.delete(Array(chosen))
                    }
                }
            } primaryAction: { chosen in
                if let identity = chosen.first { IdentityActions.edit(identity) }
            }
            .overlay {
                if snapshot.filtered.isEmpty { ContentUnavailableView.search(text: model.searchText) }
            }
        }
    }

    private extension Bool {
        /// Bool is not Comparable; a Table sorts by this instead.
        var sortKey: Int { self ? 1 : 0 }
    }

#endif
