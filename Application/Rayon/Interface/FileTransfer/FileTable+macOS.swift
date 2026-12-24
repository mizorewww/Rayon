//
//  FileTable+macOS.swift
//  Rayon
//
//  A folder's files in the system's Table: resizable and sortable columns,
//  keyboard navigation, several files chosen at once, a context menu, and
//  double-click or Return to open.
//

#if os(macOS)
    import RayonModule
    import SwiftUI

    struct FileTable: View {
        typealias File = FileTransferContext.RemoteFile

        @ObservedObject var browser: FileBrowser

        var body: some View {
            ScrollViewReader { reader in
                Table(browser.files, selection: $browser.selection, sortOrder: $browser.sortOrder) {
                    TableColumn("Name", sortUsing: RemoteFileComparator(.name)) { file in
                        Label {
                            Text(file.name)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        } icon: {
                            FileRowIcon(symbol: file.symbol, isDirectory: file.isFolder)
                        }
                        .help(file.name)
                    }
                    .width(min: 118, ideal: 136)
                    TableColumn("Size", sortUsing: RemoteFileComparator(.size)) { file in
                        Text(file.sizeText)
                            .monospacedDigit()
                            .lineLimit(1)
                            .foregroundStyle(file.isFolder ? .secondary : .primary)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .skippedByTypeSelect()
                    }
                    .width(min: 62, ideal: 66, max: 84)
                    TableColumn("Modified", sortUsing: RemoteFileComparator(.modified)) { file in
                        Text(file.modifiedText)
                            .monospacedDigit()
                            .lineLimit(1)
                            .foregroundStyle(.secondary)
                            .skippedByTypeSelect()
                    }
                    .width(min: 146, ideal: 164, max: 190)
                    TableColumn("Kind", sortUsing: RemoteFileComparator(.kind)) { file in
                        Text(file.kind)
                            .lineLimit(1)
                            .foregroundStyle(.secondary)
                            .help(file.kind)
                            .skippedByTypeSelect()
                    }
                    .width(min: 50, ideal: 66, max: 220)
                    TableColumn("Permissions") { file in
                        Text(file.fstat.permissionDescription)
                            .font(.rxCode)
                            .lineLimit(1)
                            .foregroundStyle(.secondary)
                            .skippedByTypeSelect()
                    }
                    .width(min: 82, ideal: 84, max: 92)
                    TableColumn("Owner") { file in
                        Text(file.ownerText)
                            .monospacedDigit()
                            .lineLimit(1)
                            .foregroundStyle(.secondary)
                            .skippedByTypeSelect()
                    }
                    .width(min: 46, ideal: 48, max: 80)
                }
                .contextMenu(forSelectionType: File.ID.self) { chosen in
                    let files = browser.files.filter { chosen.contains($0.id) }
                    if !files.isEmpty { FileActionsMenu(browser: browser, files: files) }
                } primaryAction: { chosen in
                    // Several files open as one would: folders cannot all be shown.
                    if chosen.count == 1, let file = browser.files.first(where: { chosen.contains($0.id) }) { browser.open(file) }
                }
                // Another folder starts at its top.
                .id(browser.context.currentDir)
                .onChange(of: browser.revealed) { _, file in
                    guard let file else { return }
                    reader.scrollTo(file)
                    browser.revealed = nil
                }
            }
        }
    }

    private struct FileRowIcon: View {
        let symbol: String
        let isDirectory: Bool
        @Environment(\.backgroundProminence) private var backgroundProminence

        var body: some View {
            Image(systemName: symbol)
                .foregroundStyle(
                    backgroundProminence == .increased ? AnyShapeStyle(.white)
                        : isDirectory ? AnyShapeStyle(.rxAccent) : AnyShapeStyle(.secondary)
                )
                // A file's is narrower than a folder's.
                .frame(width: 18)
        }
    }

#endif
