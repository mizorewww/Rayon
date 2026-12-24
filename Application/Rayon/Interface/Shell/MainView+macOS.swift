//
//  MainView+macOS.swift
//  Rayon
//

#if os(macOS)
    import MachineStatusView
    import RayonDesign
    import RayonModule
    import SwiftUI

    struct MainView: View {
        @State private var deckStore = ShellDeckStore()
        @State private var openLicenseAgreement = false
        @SceneStorage("ServersTableColumns.v4") private var serverColumns = TableColumnCustomization<RDMachine>()

        var body: some View {
            NavigationSplitView(columnVisibility: $deckStore.sidebarVisibility) {
                SidebarView(deckStore: deckStore)
                    .navigationSplitViewColumnWidth(min: 216, ideal: RX.sidebarWidth, max: 280)
            } detail: {
                detailContent
            }
            .frame(minWidth: MainWindow.minimumSize.width, minHeight: MainWindow.minimumSize.height)
            .tint(.rxAccent)
            .navigationTitle("Rayon")
            .toolbar(removing: .title)
            .modifier(LauncherOverlay())
            .focusedSceneValue(\.sidebarIsHidden, deckStore.sidebarVisibility == .detailOnly)
            .routerSheets()
            // A terminal's name is typed in its row.
            .onChange(of: deckStore.terminal.renaming) { _, renaming in
                if renaming != nil { deckStore.sidebarVisibility = .all }
            }
            .sheet(isPresented: $openLicenseAgreement) {
                AgreementSheet()
            }
            .onAppear {
                if !RayonStore.shared.licenseAgreed { openLicenseAgreement = true }
            }
        }

        @ViewBuilder private var detailContent: some View {
            let base = ZStack {
                RXWindowBackground()
                    .ignoresSafeArea()
                ActiveRouteBackdropHost()
                VStack(spacing: 0) {
                    SessionTabStrip(deckStore: deckStore)
                    KeepAliveDeck(deckStore: deckStore, serverColumns: $serverColumns)
                }
                ActiveRouteChrome(deckStore: deckStore)
            }
            .overlay(alignment: .bottomLeading) {
                if deckStore.sidebarVisibility == .detailOnly {
                    ClosedTerminalNotice()
                        .frame(width: 280)
                        .padding(RX.Space.s5)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { deckStore.detailWidth = $0 }
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)

            if #available(macOS 26.0, *) {
                base.toolbar {
                    ToolbarItem(id: "leading", placement: .navigation) {
                        KeepAliveToolbarSlot(role: .leading, deckStore: deckStore)
                    }
                    .sharedBackgroundVisibility(.hidden)
                    // Without a title, nothing else pushes them apart.
                    ToolbarSpacer(.flexible)
                    ToolbarItem(id: "trailing", placement: .primaryAction) {
                        KeepAliveToolbarSlot(role: .trailing, deckStore: deckStore)
                    }
                    .sharedBackgroundVisibility(.hidden)
                }
            } else {
                base.toolbar {
                    ToolbarItem(id: "leading", placement: .navigation) {
                        KeepAliveToolbarSlot(role: .leading, deckStore: deckStore)
                    }
                    ToolbarItem(placement: .principal) { Spacer() }
                    ToolbarItem(id: "trailing", placement: .primaryAction) {
                        KeepAliveToolbarSlot(role: .trailing, deckStore: deckStore)
                    }
                }
            }
        }
    }

    extension View {
        /// Shows the router's sheets that are for this view's window: the
        /// main windows and Settings each show those asked for in them.
        func routerSheets() -> some View {
            modifier(RouterSheets())
        }
    }

    private struct RouterSheets: ViewModifier {
        @ObservedObject private var router = AppRouter.shared
        @StateObject private var anchor = WindowAnchor()

        func body(content: Content) -> some View {
            content
                .background(WindowReader(anchor: anchor))
                .sheet(item: Binding(
                    get: { router.sheet(in: anchor.window) },
                    set: { if $0 == nil, let shown = router.sheet(in: anchor.window) { router.dismissSheet(shown.id) } }
                )) { sheet in
                    sheet.content { router.dismissSheet(sheet.id) }
                        .environment(RayonStore.shared)
                }
                // A sheet asked for with no window open goes to the first
                // window shown, or the first on screen once it is asked for.
                // The window can join the view before it is on screen and
                // has a number, so its first showing claims as well.
                .onChange(of: anchor.window, initial: true) { router.claimSheet(for: anchor.window) }
                .onChange(of: router.sheets.contains { $0.window == nil }) { router.claimSheet(for: anchor.window) }
                .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)
                    .merge(with: NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)))
                { note in
                    if note.object as? NSWindow === anchor.window { router.claimSheet(for: anchor.window) }
                }
        }
    }

    /// The window a view is in, published after AppKit has inserted the view.
    @MainActor
    final class WindowAnchor: ObservableObject {
        // Weak: the window holds this view, and so this anchor.
        weak var window: NSWindow? {
            willSet { objectWillChange.send() }
        }
    }

    struct WindowReader: NSViewRepresentable {
        let anchor: WindowAnchor

        func makeNSView(context _: Context) -> Probe {
            Probe(anchor: anchor)
        }

        func updateNSView(_: Probe, context _: Context) {}

        final class Probe: NSView {
            let anchor: WindowAnchor

            init(anchor: WindowAnchor) {
                self.anchor = anchor
                super.init(frame: .zero)
            }

            @available(*, unavailable)
            required init?(coder _: NSCoder) { nil }

            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                // Not during the insertion, which can run inside a SwiftUI update.
                Task { @MainActor [anchor, window] in anchor.window = window }
            }
        }
    }
#endif
