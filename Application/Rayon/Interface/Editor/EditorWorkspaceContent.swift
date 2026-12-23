//
//  EditorWorkspaceContent.swift
//  Rayon
//
//  Shared Editor components across macOS and iOS: tab drag-and-drop delegate,
//  loading/failed/editing document surface, syntax/caret status bar, remote
//  path opener sheet, and unsaved-change confirmation actions.
//

import RayonDesign
import RayonEditor
import RayonModule
import SwiftUI

struct EditorTabDropDelegate: DropDelegate {
    let targetID: EditorDocument.ID
    @Binding var draggedID: EditorDocument.ID?
    let workspace: EditorWorkspace

    func dropEntered(info _: DropInfo) {
        guard let draggedID, draggedID != targetID else { return }
        withAnimation(.rxMove) {
            workspace.moveDocument(fromID: draggedID, toID: targetID)
        }
    }

    func dropUpdated(info _: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info _: DropInfo) -> Bool {
        draggedID = nil
        return true
    }
}

struct EditorSurface: View {
    @ObservedObject var document: EditorDocument
    let wrapsLines: Bool
    #if os(macOS)
        @Environment(\.isPageVisible) private var isPageVisible
    #endif

    var body: some View {
        ZStack {
            switch document.phase {
            case .loading:
                VStack(spacing: RX.Space.s3) {
                    ProgressView()
                        .rxSpinner()
                    Text("Opening \(document.name)…")
                        .font(.rxBody)
                        .foregroundStyle(.rxInkSecondary)
                }
                .transition(.opacity)
            case let .failed(message):
                ContentUnavailableView {
                    Label("Can't open \(document.name)", systemImage: "doc.badge.ellipsis")
                } description: {
                    Text(message)
                } actions: {
                    Button("Try Again") { document.load() }
                        .buttonStyle(.borderedProminent)
                }
                .padding(RX.Space.s4)
                .transition(.opacity)
            case .editing:
                CodeEditor(
                    text: Binding(get: { document.text }, set: { document.text = $0 }),
                    language: document.language,
                    indentation: document.indentation,
                    wrapsLines: wrapsLines
                ) { [caret = document.caret] in
                    caret.value = $0
                }
                #if os(macOS)
                    .takesFocus(isPageVisible)
                #endif
                // The line numbers' background reaches past it.
                .clipped()
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.18), value: document.phase)
    }
}

struct EditorStatusLine: View {
    @ObservedObject var document: EditorDocument
    @ObservedObject var caret: EditorCaretPosition

    var body: some View {
        HStack(spacing: RX.Space.s3) {
            #if os(macOS)
                Picker("Syntax", selection: $document.language) {
                    ForEach(EditorLanguage.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .help("Syntax highlighting")
            #else
                Menu {
                    Picker("Syntax", selection: $document.language) {
                        ForEach(EditorLanguage.allCases) { Text($0.title).tag($0) }
                    }
                } label: {
                    Text(document.language.title)
                }
                .accessibilityLabel("Syntax highlighting")
            #endif
            Text("Ln \(caret.value.line), Col \(caret.value.column)")
                .monospacedDigit()
            Text(document.path)
                .lineLimit(1)
                .truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)
            ZStack(alignment: .trailing) {
                if document.saving {
                    Text("Saving…")
                        .transition(.opacity)
                } else if document.isEdited {
                    Text("Edited")
                        .foregroundStyle(.rxWarning)
                        .transition(.opacity)
                }
            }
            .animation(.rxQuick, value: document.saving)
            .animation(.rxQuick, value: document.isEdited)
        }
        #if os(macOS)
        .font(.callout)
        .padding(.horizontal, RX.Space.s3)
        .frame(height: 28)
        #else
        .font(.caption)
        .padding(.horizontal, RX.Space.s4)
        .frame(height: 30)
        .background(.bar)
        #endif
        .foregroundStyle(.rxInkSecondary)
    }
}

struct OpenRemoteFileSheet: View {
    let folder: String
    let open: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var path = ""
    @State private var finished = false

    private var error: String? {
        if path.isEmpty || path.hasPrefix("/") { return nil }
        return String(localized: "Use an absolute path starting with /.")
    }

    private var isFile: Bool { path.hasPrefix("/") && !path.hasSuffix("/") }

    var body: some View {
        Form {
            Section {
                FormField("Path", text: $path, prompt: Text(verbatim: "/etc/hosts"), code: true)
                    .onSubmit(confirm)
            } footer: {
                if let error {
                    Text(error).foregroundStyle(.rxDanger)
                } else {
                    Text("A text file on the server, up to 4 MB.")
                }
            }
        }
        .formStyle(.grouped)
        .editorSheet(
            "Open File",
            width: 420,
            confirmTitle: "Open",
            canConfirm: isFile,
            onCancel: { dismiss() },
            onConfirm: confirm
        )
        #if os(iOS)
            .presentationDetents([.medium])
        #endif
            .onAppear { path = folder.hasSuffix("/") ? folder : folder + "/" }
    }

    private func confirm() {
        guard !finished, isFile else { return }
        finished = true
        open(path)
        dismiss()
    }
}

@MainActor
enum EditorSessionActions {
    static func closeDocument(_ document: EditorDocument, in workspace: EditorWorkspace) {
        guard document.isEdited else { return workspace.remove(document) }
        Indicator.confirm(
            message: "Close \(document.name) without saving?",
            informative: "Your changes are lost if you don't save them.",
            confirmTitle: "Discard Changes",
            destructive: true
        ) { confirmed in
            MainActor.assumeIsolated {
                if confirmed { workspace.remove(document) }
            }
        }
    }

    static func reloadDocument(_ document: EditorDocument) {
        guard document.isEdited else { return document.load() }
        Indicator.confirm(
            message: "Reload \(document.name) from the server?",
            informative: "Your changes are replaced by the file on the server.",
            confirmTitle: "Reload",
            destructive: true
        ) { confirmed in
            MainActor.assumeIsolated {
                if confirmed { document.load() }
            }
        }
    }

    static func close(_ workspace: EditorWorkspace, onClosed: @escaping @MainActor () -> Void = {}) {
        let end = { @MainActor in
            onClosed()
            EditorCenter.shared.end(workspace.id)
        }
        guard workspace.hasUnsavedChanges else { return end() }
        Indicator.confirm(
            message: "Close the editor on \(workspace.context.machine.nameInSentences)?",
            informative: "Some files have changes that are not saved. They are lost if you close the editor.",
            confirmTitle: "Discard Changes",
            destructive: true
        ) { confirmed in
            if confirmed { MainActor.assumeIsolated { end() } }
        }
    }
}

extension EditorWorkspace {
    @MainActor
    func close(_ document: EditorDocument) {
        EditorSessionActions.closeDocument(document, in: self)
    }
}
