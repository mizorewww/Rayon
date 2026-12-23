//
//  FileTransferPage+macOS.swift
//  Rayon
//
//  SFTP inside the main window: Back, Forward, Up, breadcrumb, Go to Folder, filter, Reload,
//  New Folder, Upload, Download. Table: name, size, modified, kind, permissions, owner,
//  sorted by any of the first four; Download and Delete act on every chosen file.
//  Transfer card with speed and Cancel. Drag files in to upload. Double-click a
//  file to edit it.
//

#if os(macOS)
    import RayonDesign
    import RayonModule
    import SwiftUI
    import UniformTypeIdentifiers

    struct FileTransferLeadingToolbar: View {
        @ObservedObject var context: FileTransferContext
        @ObservedObject var browser: FileBrowser

        private var busy: Bool { browser.busy }

        var body: some View {
            ToolbarActionGroup(items: [
                ToolbarGroupItem("Back", systemImage: "chevron.left", isEnabled: context.canGoBack && !busy && context.connected) {
                    context.goBack()
                },
                ToolbarGroupItem("Forward", systemImage: "chevron.right", isEnabled: context.canGoForward && !busy && context.connected) {
                    context.goForward()
                },
            ])
        }
    }

    struct FileTransferTrailingToolbar: View {
        @ObservedObject var context: FileTransferContext
        @ObservedObject var browser: FileBrowser

        private var busy: Bool { browser.busy }

        var body: some View {
            HStack(spacing: 6) {
                ToolbarActionGroup(items: [
                    ToolbarGroupItem("Reload", systemImage: "arrow.clockwise", isEnabled: !busy && context.connected) {
                        context.loadCurrentFileList()
                    },
                    ToolbarGroupItem("New Folder", systemImage: "folder.badge.plus", isEnabled: !busy && context.connected) {
                        browser.ask(.newFolder)
                    },
                    ToolbarGroupItem("Upload", systemImage: "arrow.up.doc", isEnabled: !busy && context.connected) {
                        FileTransferRouteChrome.upload(to: context)
                    },
                ])
                ToolbarAction("Close Files", systemImage: "xmark") {
                    FileTransferSessionActions.close(context)
                }
                ToolbarAction(
                    "Download",
                    systemImage: "arrow.down.doc",
                    primary: true,
                    isEnabled: !browser.selectedFiles.isEmpty && browser.ready
                ) {
                    browser.download(browser.selectedFiles)
                }
            }
        }
    }

    struct FileTransferRouteChrome: View {
        @ObservedObject var context: FileTransferContext
        @ObservedObject var browser: FileBrowser

        var body: some View {
            Color.clear
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .focusedSceneValue(\.fileBrowserCommands, browser.commands)
                // Edit › Delete… (⌘⌫) deletes the chosen files.
                .focusedSceneValue(\.deleteSelection, browser.selectedFiles.isEmpty || !browser.ready ? nil : { browser.delete(browser.selectedFiles) })
                .sheet(item: $browser.prompt) { prompt in
                    FilePromptSheet(prompt: prompt, browser: browser) { browser.prompt = nil }
                }
        }

        static func upload(to context: FileTransferContext) {
            OpenPanel.present(
                message: "Upload to \(context.currentDir)",
                prompt: "Upload",
                directory: nil,
                canChooseFiles: true,
                canChooseDirectories: true,
                allowsMultipleSelection: true,
                canCreateDirectories: false,
                showsHiddenFiles: false
            ) { urls in
                if !urls.isEmpty { context.upload(urls: urls) }
            }
        }
    }

    struct FileTransferPage: View {
        @ObservedObject var context: FileTransferContext
        @ObservedObject var browser: FileBrowser
        @Environment(\.isPageVisible) private var isPageVisible

        @State private var dropTargeted = false
        @State private var pointerHistory = FolderHistoryPointer()
        @FocusState private var isTableFocused: Bool
        /// The folder whose files last got the keyboard.
        @State private var focusedFolder: String?

        var busy: Bool { browser.busy }

        var body: some View {
            PageCanvas(scrolls: false) {
                VStack(alignment: .leading, spacing: RX.Space.s2) {
                    HStack(spacing: RX.Space.s2) {
                        Button { browser.goUp() } label: {
                            Image(systemName: "arrow.up")
                                .font(.callout.weight(.medium))
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .disabled(!browser.canGoUp || busy || !context.connected)
                        .help("Enclosing Folder")
                        .accessibilityLabel("Enclosing Folder")

                        FolderBreadcrumb(url: context.currentUrl) { path in
                            context.navigate(path: path)
                        }
                        .disabled(busy || !context.connected)

                        Button { browser.ask(.goTo) } label: {
                            Image(systemName: "arrow.turn.down.right")
                                .font(.callout.weight(.medium))
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .disabled(busy || !context.connected)
                        .help("Go to Folder")
                        .accessibilityLabel("Go to Folder")

                        Spacer(minLength: RX.Space.s2)
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField("Filter this folder", text: $browser.filter)
                                .textFieldStyle(.plain)
                                .font(.callout)
                                .onExitCommand { browser.filter = "" }
                            if !browser.filter.isEmpty {
                                Button {
                                    browser.filter = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .contentShape(.rect.inset(by: -6))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Clear")
                            }
                        }
                        .padding(.horizontal, 8)
                        .frame(width: 176, height: RX.controlHeight)
                        .background(Color.rxSurface, in: RoundedRectangle(cornerRadius: RX.Radius.md, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: RX.Radius.md, style: .continuous)
                                .strokeBorder(Color.rxHairline, lineWidth: 0.75)
                        )
                        .disabled(!context.connected)
                    }
                }
            } content: {
                VStack(spacing: RX.Space.s4) {
                    if context.destroyedSession || (!context.connected && !context.processConnection) {
                        FilesDisconnectedView(context: context)
                            .frame(maxWidth: .infinity)
                            .rxCard()
                        Spacer()
                    } else if context.processConnection, !context.isReconnecting, context.currentFileList.isEmpty {
                        VStack(spacing: RX.Space.s3) {
                            ProgressView()
                                .rxSpinner()
                            Text(context.currentHint.isEmpty ? "Connecting…" : "\(context.currentHint)")
                                .font(.rxBody)
                                .foregroundStyle(.rxInkSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(RX.Space.s6)
                        .rxCard()
                        Spacer()
                    } else {
                        VStack(spacing: 0) {
                            if context.isReconnecting { FilesReconnectingCard(context: context) }
                            fileTable
                        }
                        .animation(.rxMove, value: context.isReconnecting)
                    }
                    if context.isProgressRunning, !context.processConnection {
                        TransferCard(context: context)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.rxMove, value: context.isProgressRunning && !context.processConnection)
            }
            .onDrop(of: [.fileURL], isTargeted: $dropTargeted, perform: browser.upload(dropped:))
            .overlay {
                if dropTargeted {
                    RoundedRectangle(cornerRadius: RX.Radius.card, style: .continuous)
                        .strokeBorder(Color.rxAccent, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        .background(Color.rxAccentFill.clipShape(RoundedRectangle(cornerRadius: RX.Radius.card, style: .continuous)))
                        .overlay(
                            Label("Drop to upload to \(context.currentDir)", systemImage: "arrow.up.doc")
                                .font(.rxBodyStrong)
                                .foregroundStyle(.rxAccent)
                        )
                        .padding(RX.Space.s4)
                        .allowsHitTesting(false)
                        .transition(.opacity.combined(with: .scale(scale: 0.98)))
                }
            }
            .animation(.rxQuick, value: dropTargeted)
            // Another folder is another table, and the arrow keys go on in it.
            .onChange(of: busy, initial: true) {
                guard isPageVisible, !busy, focusedFolder != context.currentDir else { return }
                focusedFolder = context.currentDir
                isTableFocused = true
            }
            // The mouse's back and forward buttons, and a swipe, step through
            // the folders while this page is on screen.
            .onAppear { pointerHistory.update(active: isPageVisible, context: context) }
            .onChange(of: isPageVisible) { _, visible in pointerHistory.update(active: visible, context: context) }
            .onDisappear { pointerHistory.update(active: false, context: context) }
            #if DEBUG
                .onReceive(NotificationCenter.default.publisher(for: .benchFiles)) { note in
                    guard isPageVisible else { return }
                    if let index = note.userInfo?["select"] as? Int, browser.files.indices.contains(index) { browser.selection = [browser.files[index].id] }
                    if let text = note.userInfo?["filter"] as? String { browser.filter = text }
                }
            #endif
        }

        // MARK: Table

        var fileTable: some View {
            Group {
                if browser.files.isEmpty, !browser.filter.isEmpty {
                    ContentUnavailableView.search(text: browser.filter)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .rxCard()
                } else if browser.files.isEmpty {
                    EmptyFolderView(context: context)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .rxCard()
                } else {
                    FileTable(browser: browser)
                        .focused($isTableFocused)
                        .rxTableCard()
                        // The Table's NSTableView takes drags over its rows before
                        // the page's drop area sees them.
                        .onDrop(of: [.fileURL], isTargeted: $dropTargeted, perform: browser.upload(dropped:))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // Dims it from above: the header of a table with an opacity of
            // its own shows the rows that scroll under it.
            .overlay {
                if busy {
                    RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                        .fill(Color.rxSurface.opacity(0.4))
                }
            }
            .disabled(busy)
        }
    }

    /// Watches the window's events for the mouse's back and forward buttons and
    /// for a swipe, while a Files page is shown, and steps through its folders.
    @MainActor
    private final class FolderHistoryPointer {
        private var monitor: Any?

        func update(active: Bool, context: FileTransferContext) {
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
            guard active else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.otherMouseDown, .swipe]) { [weak context] event in
                guard let context, Self.handle(event, context: context) else { return event }
                return nil
            }
        }

        /// Steps back or forward for the event; false when it is not one for Files.
        private static func handle(_ event: NSEvent, context: FileTransferContext) -> Bool {
            guard let window = event.window,
                  MainWindow.ordinaryWindows.contains(window),
                  !MainWindow.isShowingSheetOrModal
            else { return false }
            let back: Bool
            switch event.type {
            case .otherMouseDown where event.buttonNumber == 3:
                back = true
            case .otherMouseDown where event.buttonNumber == 4:
                back = false
            case .swipe where event.deltaX != 0:
                // As in Safari and Finder: a swipe to the right goes back.
                back = event.deltaX > 0
            default:
                return false
            }
            guard context.connected, !context.processConnection, !context.isProgressRunning else { return true }
            if back { context.goBack() } else { context.goForward() }
            return true
        }
    }

    // MARK: - Prompts

    /// Go to Folder, New Folder and Rename as small sheets.
    private struct FilePromptSheet: View {
        let prompt: FilePrompt
        @ObservedObject var browser: FileBrowser
        let close: () -> Void

        @State private var text = ""
        @State private var finished = false

        var error: String? { browser.problem(with: text, for: prompt) }

        var body: some View {
            Form {
                Section {
                    FormField(prompt.label, text: $text, prompt: Text(prompt.placeholder), code: prompt.isPath)
                        .onSubmit(confirm)
                } footer: {
                    if let error, !error.isEmpty {
                        Text(error).foregroundStyle(.rxDanger)
                    }
                }
            }
            .formStyle(.grouped)
            .editorSheet(
                prompt.title,
                width: 420,
                confirmTitle: prompt.confirmTitle,
                canConfirm: !text.isEmpty && error == nil,
                onCancel: close,
                onConfirm: confirm
            )
            .onAppear { text = browser.initialText(for: prompt) }
        }

        func confirm() {
            guard !finished, !text.isEmpty, error == nil else { return }
            finished = true
            browser.perform(prompt, with: text)
            close()
        }
    }

#endif
