//
//  EditorWorkspaceView+iOS.swift
//  Rayon
//
//  A server's text files, edited in place, as on the Mac: tabs for the open
//  files (dragged to reorder), the code editor, and a status line with the
//  syntax, the caret, the path and what is unsaved. Open File, Wrap Lines,
//  Reload and Save (⌘S) are in the toolbar. Uses the shared EditorWorkspace
//  in RayonModule, so the editor stays open under Sessions.
//

#if os(iOS)
    import RayonEditor
    import RayonModule
    import SwiftUI
    import UniformTypeIdentifiers

    struct EditorWorkspaceView: View {
        @ObservedObject var workspace: EditorWorkspace
        @ObservedObject var context: FileTransferContext
        @AppSetting(AppSettings.serverRedaction) private var redaction
        @Environment(\.dismiss) private var dismiss
        @Environment(\.inServerWorkspace) private var inServerWorkspace
        @Environment(\.verticalSizeClass) private var verticalSizeClass

        @AppSetting(AppSettings.editorWrapsLines) private var wrapsLines
        @State private var openPrompt = false
        @State private var saveError: String?
        @State private var draggedDocumentID: EditorDocument.ID?

        init(workspace: EditorWorkspace) {
            self.workspace = workspace
            context = workspace.context
        }

        private var current: EditorDocument? { workspace.current }

        var body: some View {
            Group {
                if workspace.documents.isEmpty {
                    ContentUnavailableView {
                        Label("No file open", systemImage: "square.and.pencil")
                    } description: {
                        Text("Open a text file from Files, or by its path.")
                    } actions: {
                        Button("Open File…") { openPrompt = true }
                            .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(RXBackdrop().ignoresSafeArea())
                } else {
                    editor
                }
            }
            .navigationTitle(current?.name ?? (redaction == .all ? String(localized: "Editor") : context.machine.name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .focusedSceneValue(\.editorCommands, EditorCommandActions(
                save: current.map { _ in { save() } },
                openFile: { openPrompt = true },
                closeFile: current.map { document in { close(document) } }
            ))
            .sheet(isPresented: $openPrompt) {
                OpenRemoteFileSheet(folder: context.currentDir) { path in
                    workspace.open(path: path)
                }
            }
            .alert("Couldn't Save", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(saveError ?? "")
            }
        }

        // MARK: Editor

        private var editor: some View {
            VStack(spacing: 0) {
                if workspace.documents.count > 1 {
                    tabStrip
                    Hairline()
                }
                Group {
                    if let current {
                        EditorSurface(document: current, wrapsLines: wrapsLines)
                            .id(current.id)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .ignoresSafeArea(.container, edges: .bottom)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    // An iPhone held sideways has no line to spare.
                    if let current, verticalSizeClass != .compact {
                        EditorStatusLine(document: current, caret: current.caret)
                    }
                }
            }
        }

        private var tabStrip: some View {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 2) {
                        ForEach(workspace.documents) { document in
                            EditorTab(
                                document: document,
                                selected: document.id == workspace.selection,
                                select: { workspace.selection = document.id },
                                close: { close(document) }
                            )
                            .id(document.id)
                            .onDrag {
                                draggedDocumentID = document.id
                                return NSItemProvider(dragging: document.id, as: .rayonDocument)
                            }
                            .onDrop(
                                of: [.rayonDocument],
                                delegate: EditorTabDropDelegate(
                                    targetID: document.id,
                                    draggedID: $draggedDocumentID,
                                    workspace: workspace
                                )
                            )
                            .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .leading)))
                        }
                    }
                    .padding(.horizontal, RX.Space.s2)
                    .animation(.rxMove, value: workspace.documents.map(\.id))
                }
                .frame(height: 40)
                .background(Color.rxSurface)
                .onChange(of: workspace.selection) { selected in
                    guard let selected else { return }
                    withAnimation(.rxMove) { proxy.scrollTo(selected) }
                }
            }
        }

        // MARK: Toolbar

        @ToolbarContentBuilder private var toolbar: some ToolbarContent {
            ToolbarItemGroup(placement: .primaryAction) {
                if current?.saving == true {
                    ProgressView()
                } else {
                    Button {
                        save()
                    } label: {
                        Text("Save").bold()
                    }
                    .disabled(current?.isEdited != true)
                }
                Menu {
                    Section {
                        Button { openPrompt = true } label: {
                            Label("Open File…", systemImage: "doc.badge.plus")
                        }
                        Button { reload() } label: {
                            Label("Reload from Server", systemImage: "arrow.clockwise")
                        }
                        .disabled(current == nil || current?.phase == .loading)
                        Toggle(isOn: $wrapsLines) {
                            Label("Wrap Lines", systemImage: "text.word.spacing")
                        }
                    }
                    if let current {
                        Section {
                            Button { close(current) } label: {
                                Label("Close \(current.name)", systemImage: "xmark")
                            }
                        }
                    }
                    Section {
                        Button(role: .destructive) { closeEditor() } label: {
                            Label("Close Editor", systemImage: "xmark.circle")
                        }
                        .destructiveIcon()
                    }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
        }

        // MARK: Actions

        private func save() {
            current?.save { saveError = $0 }
        }

        private func close(_ document: EditorDocument) {
            workspace.close(document)
        }

        private func closeEditor() {
            EditorSessionActions.close(workspace) {
                if !inServerWorkspace { dismiss() }
            }
        }

        private func reload() {
            guard let current else { return }
            EditorSessionActions.reloadDocument(current)
        }
    }

    // MARK: - Tabs

    private struct EditorTab: View {
        @ObservedObject var document: EditorDocument
        let selected: Bool
        let select: () -> Void
        let close: () -> Void

        var body: some View {
            HStack(spacing: RX.Space.s1) {
                Button(action: select) {
                    Text(document.name)
                        .font(.footnote.weight(selected ? .medium : .regular))
                        .foregroundStyle(selected ? Color.rxInk : Color.rxInkSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 180)
                        .padding(.leading, RX.Space.s3)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])

                ZStack {
                    if document.isEdited, !selected {
                        Circle()
                            .fill(Color.rxInkSecondary)
                            .frame(width: 7, height: 7)
                            .accessibilityLabel("Edited")
                    } else {
                        Button(action: close) {
                            Image(systemName: document.isEdited ? "circle.fill" : "xmark")
                                .font(.system(size: document.isEdited ? 7 : 9, weight: .bold))
                                .foregroundStyle(.rxInkSecondary)
                                .frame(width: 22, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Close \(document.name)")
                    }
                }
                .frame(width: 22, height: 22)
                .padding(.trailing, RX.Space.s1)
            }
            .frame(height: 30)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                        .fill(Color.rxRowSelected)
                }
            }
            .contextMenu {
                Button { Pasteboard.copy(document.path) } label: {
                    Label("Copy Path", systemImage: "doc.on.doc")
                }
                Button(role: .destructive, action: close) {
                    Label("Close", systemImage: "xmark")
                }
                .destructiveIcon()
            }
        }
    }

    #if DEBUG
        struct EditorPreviewScreen: View {
            @State private var text = """
            #!/usr/bin/env bash
            # Rotate logs and restart the service.
            set -euo pipefail
            
            LOG_DIR="/var/log/web"
            KEEP=7
            
            rotate() {
                local file="$1"
                if [[ -s "$file" ]]; then
                    mv "$file" "$file.$(date +%Y%m%d)"
                fi
            }
            
            for log in "$LOG_DIR"/*.log; do
                rotate "$log"
            done
            find "$LOG_DIR" -name '*.log.*' -mtime +"$KEEP" -delete
            systemctl restart web.service   # pick up new log handles
            """
            @State private var caret = EditorCaret(line: 1, column: 1)

            var body: some View {
                NavigationStack {
                    CodeEditor(text: $text, language: .bash) { caret = $0 }
                        .navigationTitle("rotate-logs.sh")
                        .navigationBarTitleDisplayMode(.inline)
                        .safeAreaInset(edge: .bottom, spacing: 0) {
                            HStack {
                                Text("Shell")
                                Text("Ln \(caret.line), Col \(caret.column)").monospacedDigit()
                                Spacer()
                            }
                            .font(.system(size: 12))
                            .foregroundStyle(.rxInkSecondary)
                            .padding(.horizontal, RX.Space.s4)
                            .frame(height: 30)
                            .background(.bar)
                        }
                }
            }
        }
    #endif

#endif
