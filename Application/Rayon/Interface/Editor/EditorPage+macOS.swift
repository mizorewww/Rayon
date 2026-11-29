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

    @MainActor
    @Observable
    final class EditorPageModel {
        var openPrompt = false
    }

    struct EditorTrailingToolbar: View {
        @ObservedObject var workspace: EditorWorkspace
        let model: EditorPageModel
        @AppSetting(AppSettings.editorWrapsLines) private var wrapsLines

        var body: some View {
            if let current = workspace.current {
                EditorDocumentTrailingToolbar(workspace: workspace, current: current, model: model, wrapsLines: $wrapsLines)
            } else {
                bar(canSave: false, canReload: false, saveAction: nil)
            }
        }

        fileprivate func bar(canSave: Bool, canReload: Bool, saveAction: (() -> Void)?) -> some View {
            HStack(spacing: 6) {
                ToolbarActionGroup(items: [
                    ToolbarGroupItem("Open File…", systemImage: "doc.badge.plus") { model.openPrompt = true },
                    ToolbarGroupItem(
                        wrapsLines ? "Don't Wrap Lines" : "Wrap Lines",
                        systemImage: wrapsLines ? "text.justify.leading" : "text.word.spacing"
                    ) {
                        wrapsLines.toggle()
                    },
                    ToolbarGroupItem("Reload from Server", systemImage: "arrow.clockwise", isEnabled: canReload) {
                        if let current = workspace.current { EditorSessionActions.reloadDocument(current) }
                    },
                ])
                ToolbarAction("Close Editor", systemImage: "xmark") { EditorSessionActions.close(workspace) }
                ToolbarAction("Save", systemImage: "square.and.arrow.down", primary: true, isEnabled: canSave) {
                    saveAction?()
                }
            }
        }
    }

    private struct EditorDocumentTrailingToolbar: View {
        @ObservedObject var workspace: EditorWorkspace
        @ObservedObject var current: EditorDocument
        let model: EditorPageModel
        @Binding var wrapsLines: Bool

        var body: some View {
            EditorTrailingToolbar(workspace: workspace, model: model).bar(
                canSave: current.isEdited && !current.saving,
                canReload: current.phase != .loading,
                saveAction: { current.save() }
            )
        }
    }

    struct EditorRouteChrome: View {
        @ObservedObject var workspace: EditorWorkspace
        @ObservedObject var context: FileTransferContext
        @Bindable var model: EditorPageModel

        init(workspace: EditorWorkspace, model: EditorPageModel) {
            self.workspace = workspace
            context = workspace.context
            self.model = model
        }

        private var current: EditorDocument? { workspace.current }

        var body: some View {
            if let current {
                EditorDocumentChrome(workspace: workspace, context: context, current: current, model: model)
            } else {
                chromeBody(canSave: false, saveAction: nil)
            }
        }

        fileprivate func chromeBody(canSave: Bool, saveAction: (() -> Void)?) -> some View {
            Color.clear
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .focusedSceneValue(\.editorCommands, EditorCommandActions(
                    save: canSave ? saveAction : nil,
                    openFile: { model.openPrompt = true },
                    closeFile: current.map { document in { workspace.close(document) } }
                ))
                .sheet(isPresented: $model.openPrompt) {
                    OpenRemoteFileSheet(folder: context.currentDir) { path in
                        workspace.open(path: path)
                    }
                }
        }
    }

    private struct EditorDocumentChrome: View {
        @ObservedObject var workspace: EditorWorkspace
        @ObservedObject var context: FileTransferContext
        @ObservedObject var current: EditorDocument
        @Bindable var model: EditorPageModel

        var body: some View {
            EditorRouteChrome(workspace: workspace, model: model).chromeBody(
                canSave: current.isEdited && !current.saving,
                saveAction: { current.save() }
            )
        }
    }

    struct EditorPage: View {
        @ObservedObject var workspace: EditorWorkspace
        @ObservedObject var context: FileTransferContext
        @Bindable var model: EditorPageModel
        @AppSetting(AppSettings.serverRedaction) private var redaction
        @AppSetting(AppSettings.editorWrapsLines) private var wrapsLines
        @State private var draggedDocumentID: EditorDocument.ID?

        init(workspace: EditorWorkspace, model: EditorPageModel) {
            self.workspace = workspace
            context = workspace.context
            self.model = model
        }

        private var current: EditorDocument? { workspace.current }

        var body: some View {
            PageCanvas(scrolls: false) {
                PageTitle(redaction == .all ? "Editor" : "\(context.machine.name)", subtitle: "\(subtitle)")
            } content: {
                Group {
                    if workspace.documents.isEmpty {
                        VStack(spacing: RX.Space.s4) {
                            ContentUnavailableView {
                                Label("No file open", systemImage: "square.and.pencil")
                            } description: {
                                Text("Double-click a text file in Files, or open one by its path.")
                            } actions: {
                                Button("Open File…") { model.openPrompt = true }
                                    .buttonStyle(.borderedProminent)
                            }
                            .frame(maxWidth: .infinity)
                            .rxCard()
                            Spacer()
                        }
                        .transition(.opacity)
                    } else {
                        editor
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.18), value: workspace.documents.isEmpty)
            }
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
                            .transition(.opacity.combined(with: .scale(scale: 0.95, anchor: .leading)))
                        }
                    }
                    .padding(.horizontal, RX.Space.s2)
                    .animation(.rxMove, value: workspace.documents.map(\.id))
                }
                .frame(height: 36)
                .onChange(of: workspace.selection) { selected in
                    guard let selected else { return }
                    withAnimation(.rxMove) { proxy.scrollTo(selected) }
                }
            }
        }
    }

    // MARK: - Tabs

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
                        .transition(.opacity)
                    } else if document.isEdited {
                        Circle()
                            .fill(Color.rxInkSecondary)
                            .frame(width: 7, height: 7)
                            .transition(.scale.combined(with: .opacity))
                            .accessibilityLabel("Edited")
                    }
                }
                .frame(width: 16, height: 16)
                .padding(.trailing, RX.Space.s1)
                .animation(.rxQuick, value: hovered)
                .animation(.rxQuick, value: document.isEdited)
            }
            .frame(height: 26)
            .rxRowBackground(selected: selected, hovered: hovered)
            .onHover { hovered = $0 }
        }
    }

#endif
