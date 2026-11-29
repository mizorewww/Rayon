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
            Table(browser.files, selection: $browser.selection, sortOrder: $browser.sortOrder) {
                TableColumn("Name", sortUsing: RemoteFileComparator(.name)) { file in
                    Label {
                        Text(file.name)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } icon: {
                        Image(systemName: file.symbol)
                            .foregroundStyle(file.isFolder ? Color.rxAccent : Color.rxInkSecondary)
                    }
                }
                .width(min: 130, ideal: 190)
                TableColumn("Size", sortUsing: RemoteFileComparator(.size)) { file in
                    Text(file.sizeText)
                        .monospacedDigit()
                        .lineLimit(1)
                        .foregroundStyle(file.isFolder ? Color.rxInkSecondary : Color.rxInk)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .width(min: 58, ideal: 68, max: 100)
                TableColumn("Modified", sortUsing: RemoteFileComparator(.modified)) { file in
                    Text(file.modifiedText)
                        .monospacedDigit()
                        .lineLimit(1)
                        .foregroundStyle(.rxInkSecondary)
                }
                .width(min: 148, ideal: 162, max: 210)
                TableColumn("Kind", sortUsing: RemoteFileComparator(.kind)) { file in
                    Text(file.kind)
                        .lineLimit(1)
                        .foregroundStyle(.rxInkSecondary)
                }
                .width(min: 64, ideal: 88, max: 140)
                TableColumn("Permissions") { file in
                    Text(file.fstat.permissionDescription)
                        .font(.rxCode)
                        .lineLimit(1)
                        .foregroundStyle(.rxInkSecondary)
                }
                .width(min: 78, ideal: 86, max: 112)
                TableColumn("Owner") { file in
                    Text(file.ownerText)
                        .monospacedDigit()
                        .lineLimit(1)
                        .foregroundStyle(.rxInkSecondary)
                }
                .width(min: 42, ideal: 50, max: 84)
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
        }
    }

#endif
