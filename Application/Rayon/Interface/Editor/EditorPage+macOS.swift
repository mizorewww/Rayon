//
//  EditorPage+macOS.swift
//  Rayon
//
//  A server's text files, edited in place: tabs for the open files, the code
//  editor, and a status line with the syntax, the caret and what is unsaved.
//  Open File, Wrap Lines, Reload, Close and Save (⌘S) are in the toolbar.
//

#if os(macOS)
    import RayonEditor
    import RayonModule
    import SwiftUI
    import UniformTypeIdentifiers

    struct EditorPage: View {
        @ObservedObject var workspace: EditorWorkspace
        @ObservedObject var context: FileTransferContext
        @EnvironmentObject var store: RayonStore
        @AppSetting(AppSettings.serverRedaction) private var redaction

        @AppSetting(AppSettings.editorWrapsLines) private var wrapsLines
        @State private var openPrompt = false
        @State private var draggedDocumentID: EditorDocument.ID?

        init(workspace: EditorWorkspace) {
            self.workspace = workspace
            context = workspace.context
        }

        private var current: EditorDocument? { workspace.current }

        var body: some View {
            PageScaffold(
                scrolls: false,
                primary: ToolbarAction(
                    "Save",
                    systemImage: "square.and.arrow.down",
                    primary: true,
                    isEnabled: current?.isEdited == true && current?.saving == false
                ) {
                    current?.save()
                }
            ) {
            } trailing: {
                ToolbarAction("Open File…", systemImage: "doc.badge.plus") { openPrompt = true }
                ToolbarAction(wrapsLines ? "Don't Wrap Lines" : "Wrap Lines", systemImage: wrapsLines ? "text.justify.leading" : "text.word.spacing") {
                    wrapsLines.toggle()
                }
                ToolbarAction("Reload from Server", systemImage: "arrow.clockwise") { reload() }
                    .disabled(current == nil || current?.phase == .loading)
                ToolbarAction("Close Editor", systemImage: "xmark") { EditorSessionActions.close(workspace) }
            } header: {
                PageTitle(redaction == .all ? "Editor" : "\(context.machine.name)", subtitle: "\(subtitle)")
            } content: {
                if workspace.documents.isEmpty {
                    VStack(spacing: RX.Space.s4) {
                        ContentUnavailableView {
                            Label("No file open", systemImage: "square.and.pencil")
                        } description: {
                            Text("Double-click a text file in Files, or open one by its path.")
                        } actions: {
                            Button("Open File…") { openPrompt = true }
                                .buttonStyle(.borderedProminent)
                        }
                        .frame(maxWidth: .infinity)
                        .rxCard()
                        Spacer()
                    }
                } else {
                    editor
                }
            }
            .focusedSceneValue(\.editorCommands, EditorCommandActions(
                save: current?.isEdited == true && current?.saving == false ? { current?.save() } : nil,
                openFile: { openPrompt = true },
                closeFile: current.map { document in { workspace.close(document) } }
            ))
            .sheet(isPresented: $openPrompt) {
                OpenRemoteFileSheet(folder: context.currentDir) { path in
                    workspace.open(path: path)
                }
            }
            .serverToolSwitcher(machine: context.machine.id, current: .editor)
        }

        private var subtitle: String {
            redaction == .none ? context.machine.getCommand(insertLeadingSSH: false) : ""
        }

        // MARK: Editor

        private var editor: some View {
            VStack(spacing: 0) {
                tabStrip
                Hairline()
                // Render the active document so background NSTextViews do not pollute the accessibility tree.
                Group {
                    if let current {
                        EditorSurface(document: current, wrapsLines: wrapsLines)
                            .id(current.id)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if let current {
                    Hairline()
                    EditorStatusLine(document: current, caret: current.caret)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .rxCardChrome()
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
                                close: { workspace.close(document) }
                            )
                            .id(document.id)
                            .onDrag {
                                draggedDocumentID = document.id
                                return NSItemProvider(object: document.id.uuidString as NSString)
                            }
                            .onDrop(
                                of: [UTType.text],
                                delegate: EditorTabDropDelegate(
                                    targetID: document.id,
                                    draggedID: $draggedDocumentID,
                                    workspace: workspace
                                )
                            )
                        }
                    }
                    .padding(.horizontal, RX.Space.s2)
                }
                .frame(height: 36)
                .onChange(of: workspace.selection) { selected in
                    guard let selected else { return }
                    withAnimation(.snappy(duration: 0.18)) { proxy.scrollTo(selected) }
                }
            }
        }

        private func reload() {
            guard let current else { return }
            guard current.isEdited else { return current.load() }
            Indicator.confirm(
                message: "Reload \(current.name) from the server?",
                informative: "Your changes are replaced by the file on the server.",
                confirmTitle: "Reload",
                destructive: true
            ) { confirmed in
                MainActor.assumeIsolated {
                    if confirmed { current.load() }
                }
            }
        }
    }

    // MARK: - Tabs

    private struct EditorTabDropDelegate: DropDelegate {
        let targetID: EditorDocument.ID
        @Binding var draggedID: EditorDocument.ID?
        let workspace: EditorWorkspace

        func dropEntered(info _: DropInfo) {
            guard let draggedID, draggedID != targetID else { return }
            withAnimation(.snappy(duration: 0.18)) {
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

    private struct EditorTab: View {
        @ObservedObject var document: EditorDocument
        let selected: Bool
        let select: () -> Void
        let close: () -> Void
        @State private var hovered = false

        var body: some View {
            HStack(spacing: RX.Space.s1) {
                Button(action: select) {
                    Text(document.name)
                        .font(.callout.weight(selected ? .medium : .regular))
                        .foregroundStyle(selected ? Color.rxInk : Color.rxInkSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 180)
                        .padding(.leading, RX.Space.s3)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(document.path)
                .accessibilityAddTraits(selected ? .isSelected : [])

                ZStack {
                    if hovered || (selected && !document.isEdited) {
                        Button(action: close) {
                            Image(systemName: "xmark")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.rxInkSecondary)
                                .frame(width: 16, height: 16)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Close \(document.name)")
                    } else if document.isEdited {
                        Circle()
                            .fill(Color.rxInkSecondary)
                            .frame(width: 7, height: 7)
                            .accessibilityLabel("Edited")
                    }
                }
                .frame(width: 16, height: 16)
                .padding(.trailing, RX.Space.s1)
            }
            .frame(height: 26)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                        .fill(Color.rxRowSelected)
                } else if hovered {
                    RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                        .fill(Color.rxRowHover)
                }
            }
            .onHover { hovered = $0 }
        }
    }

    // MARK: - Surface

    /// One file: opening, the editor, or why it could not be opened.
    private struct EditorSurface: View {
        @ObservedObject var document: EditorDocument
        let wrapsLines: Bool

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
                case .editing:
                    CodeEditor(
                        text: Binding(get: { document.text }, set: { document.text = $0 }),
                        language: document.language,
                        indentation: document.indentation,
                        wrapsLines: wrapsLines
                    ) { [caret = document.caret] in
                        caret.value = $0
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Syntax, caret position, the file's folder, and whether it has unsaved changes.
    private struct EditorStatusLine: View {
        @ObservedObject var document: EditorDocument
        @ObservedObject var caret: EditorCaretPosition

        var body: some View {
            HStack(spacing: RX.Space.s3) {
                Picker("Syntax", selection: $document.language) {
                    ForEach(EditorLanguage.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .fixedSize()
                .help("Syntax highlighting")
                Text("Ln \(caret.value.line), Col \(caret.value.column)")
                    .monospacedDigit()
                Text(document.path)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if document.saving {
                    Text("Saving…")
                } else if document.isEdited {
                    Text("Edited")
                        .foregroundStyle(.rxWarning)
                }
            }
            .font(.callout)
            .foregroundStyle(.rxInkSecondary)
            .padding(.horizontal, RX.Space.s3)
            .frame(height: 28)
        }
    }

    // MARK: - Open by path

    private struct OpenRemoteFileSheet: View {
        let folder: String
        let open: (String) -> Void
        @Environment(\.dismiss) private var dismiss
        @State private var path = ""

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
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Open", action: confirm)
                        .disabled(!isFile)
                }
            }
            .editorSheet("Open File", width: 420)
            .onAppear { path = folder.hasSuffix("/") ? folder : folder + "/" }
        }

        private func confirm() {
            guard isFile else { return }
            open(path)
            dismiss()
        }
    }

#endif
