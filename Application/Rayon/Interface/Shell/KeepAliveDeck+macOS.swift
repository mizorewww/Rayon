//
//  KeepAliveDeck+macOS.swift
//  Rayon
//
//  AppKit keep-alive view deck and persistent unified toolbar hosts for macOS.
//  Cold visits play an immediate 120 Hz CoreAnimation entrance shell while the
//  real NSHostingView lays out off-visibility at exact final bounds before
//  cross-dissolving in; warm visits toggle NSView.isHidden in < 2 ms with a
//  smooth GPU arrival glide and zero NSToolbar item reconstruction.
//

#if os(macOS)
    import AppKit
    import Combine
    import MachineStatusView
    import QuartzCore
    import RayonDesign
    import RayonModule
    import SwiftUI

    enum DeckKey: Hashable {
        case home
        case servers
        case identities
        case snippets
        case portForward
        case terminal
        case monitor(UUID)
        case transfer(UUID)
        case editor(UUID)
        case desktop(UUID)

        init(_ route: Route) {
            switch route {
            case .home: self = .home
            case .servers: self = .servers
            case .identities: self = .identities
            case .snippets: self = .snippets
            case .portForward: self = .portForward
            case .terminal: self = .terminal
            case let .monitor(id): self = .monitor(id)
            case let .transfer(id): self = .transfer(id)
            case let .editor(id): self = .editor(id)
            case let .desktop(id): self = .desktop(id)
            }
        }

        var isSession: Bool {
            switch self {
            case .terminal, .monitor, .transfer, .editor, .desktop: true
            default: false
            }
        }

        @MainActor
        static func activeSessionKeys() -> Set<DeckKey> {
            var keys = Set<DeckKey>()
            if !TerminalManager.shared.sessionContexts.isEmpty {
                keys.insert(.terminal)
            }
            for transfer in FileTransferManager.shared.transfers {
                keys.insert(.transfer(transfer.id))
            }
            for workspace in EditorCenter.shared.workspaces {
                keys.insert(.editor(workspace.id))
            }
            for session in MonitorCenter.shared.sessions {
                keys.insert(.monitor(session.id))
            }
            for session in RemoteDesktopManager.shared.sessions {
                keys.insert(.desktop(session.id))
            }
            return keys
        }
    }

    @MainActor
    @Observable
    final class ShellDeckStore {
        let servers = ServersPageModel.shared
        let identities = IdentitiesPageModel()
        let snippets = SnippetsPageModel()
        let portForward = PortForwardPageModel()
        var terminal = TerminalPageModel()
        /// As it was left: without the sidebar the tabs are over the page.
        var sidebarVisibility: NavigationSplitViewVisibility = UserDefaults.standard.bool(forKey: hidesSidebarKey) ? .detailOnly : .all {
            didSet { UserDefaults.standard.set(sidebarVisibility == .detailOnly, forKey: Self.hidesSidebarKey) }
        }
        private static let hidesSidebarKey = "interface.hidesSidebar"
        /// The width of the page, next to the sidebar.
        var detailWidth: CGFloat = 800
        /// What the page's actions leave of its toolbar for a title; without
        /// the sidebar, the window's buttons are in it too.
        var titleWidth: CGFloat {
            let taken = trailingToolbarSize.width + (sidebarVisibility == .detailOnly ? 260 : 60)
            return min(520, max(120, detailWidth - taken))
        }
        var leadingToolbarSize = CGSize(width: 1, height: 1)
        var trailingToolbarSize = CGSize(width: 1, height: 1)
        /// False once the window is closed, minimized or covered.
        var isWindowVisible = true

        @ObservationIgnored private var fileBrowsers: [UUID: FileBrowser] = [:]
        @ObservationIgnored private var editorModels: [UUID: EditorPageModel] = [:]

        func setToolbarSize(_ size: CGSize, for role: ToolbarSlotRole) {
            switch role {
            case .leading:
                if leadingToolbarSize != size { leadingToolbarSize = size }
            case .trailing:
                if trailingToolbarSize != size { trailingToolbarSize = size }
            }
        }

        func fileBrowser(for context: FileTransferContext) -> FileBrowser {
            if let existing = fileBrowsers[context.id] {
                return existing
            }
            let created = FileBrowser(context: context)
            fileBrowsers[context.id] = created
            return created
        }

        func editorModel(for id: UUID) -> EditorPageModel {
            if let existing = editorModels[id] {
                return existing
            }
            let created = EditorPageModel()
            editorModels[id] = created
            return created
        }

        func pruneSessions(activeKeys: Set<DeckKey>) {
            if !activeKeys.contains(.terminal) {
                terminal = TerminalPageModel()
            }
            fileBrowsers = fileBrowsers.filter { activeKeys.contains(.transfer($0.key)) }
            editorModels = editorModels.filter { activeKeys.contains(.editor($0.key)) }
        }
    }

    @MainActor
    @Observable
    final class DeckSlotState {
        var route: Route
        var isVisible: Bool

        init(route: Route, isVisible: Bool) {
            self.route = route
            self.isVisible = isVisible
        }
    }

    struct KeepAliveDeck: NSViewRepresentable {
        let deckStore: ShellDeckStore
        @Binding var serverColumns: TableColumnCustomization<RDMachine>

        func makeNSView(context _: Context) -> DeckNSView {
            DeckNSView(deckStore: deckStore, serverColumns: $serverColumns)
        }

        func updateNSView(_ view: DeckNSView, context _: Context) {
            view.serverColumns = $serverColumns
        }
    }

    @MainActor
    final class DeckNSView: NSView {
        private struct Entry {
            let hostingView: NSHostingView<AnyView>
            let slotState: DeckSlotState
        }

        private static let coldEntranceDuration: CFTimeInterval = 0.14
        private static let coldMountDelay: Duration = .milliseconds(140)
        private static let revealDuration: CFTimeInterval = 0.16
        private static let arrivalAnimationKey = "rxDeckArrival"
        private static let fadeOutAnimationKey = "rxDeckFadeOut"

        let deckStore: ShellDeckStore
        var serverColumns: Binding<TableColumnCustomization<RDMachine>>

        private let entranceState = DeckSlotState(route: .home, isVisible: true)
        private lazy var entranceHostingView: NSHostingView<DeckEntranceHost> = {
            let host = NSHostingView(rootView: DeckEntranceHost(state: entranceState))
            host.sizingOptions = []
            host.isHidden = true
            return host
        }()

        private var entries: [DeckKey: Entry] = [:]
        private var activeKey: DeckKey?
        private var scheduledRoute: Route?
        private var isFlushScheduled = false
        private var pendingColdRoute: Route?
        private var pendingColdTask: Task<Void, Never>?
        private var entranceHideTask: Task<Void, Never>?
        private var didMountInitial = false
        private var cancellables = Set<AnyCancellable>()

        init(deckStore: ShellDeckStore, serverColumns: Binding<TableColumnCustomization<RDMachine>>) {
            self.deckStore = deckStore
            self.serverColumns = serverColumns
            super.init(frame: .zero)
            wantsLayer = true
            addSubview(entranceHostingView)
            transition(to: AppRouter.shared.route)
            bindRouterAndSessions()
            NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)
                .sink { [weak self] note in
                    MainActor.assumeIsolated {
                        guard let self, let window = self.window, note.object as? NSWindow === window else { return }
                        self.deckStore.isWindowVisible = window.occlusionState.contains(.visible)
                    }
                }
                .store(in: &cancellables)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { nil }

        override var isFlipped: Bool { true }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            for entry in entries.values {
                entry.hostingView.needsDisplay = true
                entry.hostingView.needsLayout = true
            }
        }

        override func layout() {
            super.layout()
            if !entranceHostingView.isHidden, entranceHostingView.frame != bounds {
                entranceHostingView.frame = bounds
            }
            if let activeKey, let entry = entries[activeKey], !entry.hostingView.isHidden, entry.hostingView.frame != bounds {
                entry.hostingView.frame = bounds
            }
        }

        private func bindRouterAndSessions() {
            AppRouter.shared.$route
                .dropFirst()
                .sink { [weak self] route in
                    MainActor.assumeIsolated {
                        self?.enqueueTransition(to: route)
                    }
                }
                .store(in: &cancellables)

            Publishers.MergeMany(
                TerminalManager.shared.$sessionContexts.map { _ in () }.eraseToAnyPublisher(),
                FileTransferManager.shared.$transfers.map { _ in () }.eraseToAnyPublisher(),
                EditorCenter.shared.$workspaces.map { _ in () }.eraseToAnyPublisher(),
                MonitorCenter.shared.$sessions.map { _ in () }.eraseToAnyPublisher(),
                RemoteDesktopManager.shared.$sessions.map { _ in () }.eraseToAnyPublisher()
            )
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.enqueuePrune()
                }
            }
            .store(in: &cancellables)
        }

        /// Runs transitions on the main run loop outside any active SwiftUI
        /// `AttributeGraph` update pass so nested `NSHostingView` layout never
        /// re-enters `AG::Graph::UpdateStack::update()`.
        private func enqueueTransition(to route: Route) {
            scheduledRoute = route
            guard !isFlushScheduled else { return }
            isFlushScheduled = true
            onNextRunLoopTurn { [weak self] in
                guard let self else { return }
                self.isFlushScheduled = false
                self.pruneClosedSessions(activeKeys: DeckKey.activeSessionKeys())
                if let target = self.scheduledRoute {
                    self.scheduledRoute = nil
                    self.transition(to: target)
                }
            }
        }

        private func enqueuePrune() {
            onNextRunLoopTurn { [weak self] in
                self?.pruneClosedSessions(activeKeys: DeckKey.activeSessionKeys())
            }
        }

        private func pruneClosedSessions(activeKeys: Set<DeckKey>) {
            deckStore.pruneSessions(activeKeys: activeKeys)
            for key in Array(entries.keys) where key.isSession && !activeKeys.contains(key) {
                if let removed = entries.removeValue(forKey: key) {
                    removed.slotState.isVisible = false
                    removed.hostingView.layer?.removeAllAnimations()
                    removed.hostingView.removeFromSuperview()
                }
            }
        }

        private func transition(to route: Route) {
            let targetKey = DeckKey(route)

            if targetKey == activeKey {
                if let entry = entries[targetKey] {
                    if entry.slotState.route != route {
                        entry.slotState.route = route
                    }
                } else if pendingColdTask != nil {
                    pendingColdRoute = route
                    entranceState.route = route
                }
                return
            }

            cancelPendingTransitions()
            hideInactiveEntries(keeping: targetKey)

            if !didMountInitial {
                didMountInitial = true
                activeKey = targetKey
                entranceHostingView.isHidden = true
                let entry = makeEntry(for: targetKey, initialRoute: route, visible: true)
                entry.hostingView.frame = bounds
                entry.hostingView.alphaValue = 1
                entry.hostingView.isHidden = false
                addSubview(entry.hostingView)
                entries[targetKey] = entry
                return
            }

            activeKey = targetKey

            // Warm switch: reuse the existing AppKit subtree and glide in on CoreAnimation GPU.
            if let entry = entries[targetKey] {
                entranceHostingView.layer?.removeAllAnimations()
                entranceHostingView.isHidden = true
                entranceHostingView.alphaValue = 1

                if entry.slotState.route != route {
                    entry.slotState.route = route
                }
                entry.slotState.isVisible = true
                if entry.hostingView.frame != bounds {
                    entry.hostingView.frame = bounds
                }
                entry.hostingView.layoutSubtreeIfNeeded()
                entry.hostingView.alphaValue = 1
                entry.hostingView.isHidden = false
                Self.animateArrival(on: entry.hostingView, yOffset: 5, duration: Self.revealDuration)
                return
            }

            // Cold switch:
            // 1. Immediately play a smooth 120 Hz entrance shell animation with zero heavy work.
            pendingColdRoute = route
            entranceState.route = route
            entranceHostingView.layer?.removeAllAnimations()
            entranceHostingView.frame = bounds
            entranceHostingView.alphaValue = 1
            entranceHostingView.isHidden = false
            entranceHostingView.layoutSubtreeIfNeeded()
            Self.animateArrival(on: entranceHostingView, yOffset: 6, duration: Self.coldEntranceDuration)

            // 2. Once the entrance glide finishes, construct & lay out the page off-visibility,
            //    then smoothly cross-dissolve it in with zero column/layout shift.
            pendingColdTask = Task { @MainActor [weak self] in
                if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                    try? await Task.sleep(for: Self.coldMountDelay)
                }
                guard let self, !Task.isCancelled, self.activeKey == targetKey else { return }
                let resolvedRoute = self.pendingColdRoute ?? route
                self.pendingColdTask = nil
                self.pendingColdRoute = nil

                let entry = self.makeEntry(for: targetKey, initialRoute: resolvedRoute, visible: true)
                let host = entry.hostingView
                host.frame = self.bounds
                host.alphaValue = 0
                host.isHidden = false
                self.addSubview(host, positioned: .above, relativeTo: self.entranceHostingView)
                host.layoutSubtreeIfNeeded()
                TableCornerCleaner.clean(in: host)
                self.entries[targetKey] = entry

                Self.animateArrival(on: host, yOffset: 0, duration: Self.revealDuration)
                Self.animateFadeOut(on: self.entranceHostingView, duration: Self.coldEntranceDuration)

                self.entranceHideTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(160))
                    guard let self, !Task.isCancelled else { return }
                    self.entranceHostingView.layer?.removeAllAnimations()
                    self.entranceHostingView.isHidden = true
                    self.entranceHostingView.alphaValue = 1
                }
            }
        }

        private func cancelPendingTransitions() {
            pendingColdTask?.cancel()
            pendingColdTask = nil
            pendingColdRoute = nil
            entranceHideTask?.cancel()
            entranceHideTask = nil
        }

        private func hideInactiveEntries(keeping active: DeckKey) {
            for (key, entry) in entries where key != active {
                if entry.slotState.isVisible {
                    entry.slotState.isVisible = false
                }
                if !entry.hostingView.isHidden {
                    entry.hostingView.layer?.removeAllAnimations()
                    entry.hostingView.isHidden = true
                }
            }
        }

        private func makeEntry(for key: DeckKey, initialRoute: Route, visible: Bool) -> Entry {
            let slotState = DeckSlotState(route: initialRoute, isVisible: visible)
            let root = DeckSlotRoot(
                key: key,
                state: slotState,
                deckStore: deckStore,
                serverColumns: serverColumns
            )
            let host = NSHostingView(rootView: AnyView(root))
            host.sizingOptions = []
            return Entry(hostingView: host, slotState: slotState)
        }

        private static func animateArrival(on view: NSView, yOffset: CGFloat, duration: CFTimeInterval) {
            view.alphaValue = 1
            guard let layer = view.layer else { return }
            layer.removeAnimation(forKey: arrivalAnimationKey)
            layer.removeAnimation(forKey: fadeOutAnimationKey)
            layer.opacity = 1
            layer.transform = CATransform3DIdentity
            guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }

            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.0
            fade.toValue = 1.0

            var animations: [CAAnimation] = [fade]
            if yOffset != 0 {
                let slide = CABasicAnimation(keyPath: "transform.translation.y")
                slide.fromValue = yOffset
                slide.toValue = 0.0
                animations.append(slide)
            }

            let group = CAAnimationGroup()
            group.animations = animations
            group.duration = duration
            group.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            layer.add(group, forKey: arrivalAnimationKey)
        }

        private static func animateFadeOut(on view: NSView, duration: CFTimeInterval) {
            guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                  let layer = view.layer
            else {
                view.isHidden = true
                return
            }
            layer.removeAnimation(forKey: arrivalAnimationKey)
            layer.removeAnimation(forKey: fadeOutAnimationKey)
            view.alphaValue = 0

            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1.0
            fade.toValue = 0.0
            fade.duration = duration
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(fade, forKey: fadeOutAnimationKey)
        }
    }

    // MARK: - Hosted Slot Content

    private struct DeckSlotRoot: View {
        let key: DeckKey
        let state: DeckSlotState
        let deckStore: ShellDeckStore
        let serverColumns: Binding<TableColumnCustomization<RDMachine>>

        var body: some View {
            slotContent
                .environment(\.isPageVisible, state.isVisible)
                .environment(\.isWindowVisible, deckStore.isWindowVisible)
                .environment(RayonStore.shared)
                .tint(.rxAccent)
        }

        @ViewBuilder private var slotContent: some View {
            switch key {
            case .home:
                HomeView()
            case .servers:
                ServersView(model: deckStore.servers, columns: serverColumns)
            case .identities:
                IdentitiesView(model: deckStore.identities)
            case .snippets:
                SnippetsView(model: deckStore.snippets)
            case .portForward:
                PortForwardView(model: deckStore.portForward)
            case .terminal:
                TerminalDeckSlot(route: state.route, deckStore: deckStore)
            case let .transfer(id):
                TransferDeckSlot(id: id, deckStore: deckStore)
            case let .editor(id):
                EditorDeckSlot(id: id, deckStore: deckStore)
            case let .monitor(id):
                MonitorDeckSlot(id: id)
            case let .desktop(id):
                DesktopDeckSlot(id: id)
            }
        }
    }

    private struct TerminalDeckSlot: View {
        let route: Route
        let deckStore: ShellDeckStore
        @ObservedObject private var terminals = TerminalManager.shared

        var body: some View {
            if let context = terminals.sessionContexts.first(where: { .terminal($0.id) == route }) ?? terminals.sessionContexts.first {
                TerminalPage(context: context, model: deckStore.terminal)
            }
        }
    }

    private struct TransferDeckSlot: View {
        let id: UUID
        let deckStore: ShellDeckStore
        @ObservedObject private var transfers = FileTransferManager.shared

        var body: some View {
            if let context = transfers.transfers.first(where: { $0.id == id }) {
                FileTransferPage(context: context, browser: deckStore.fileBrowser(for: context))
            }
        }
    }

    private struct EditorDeckSlot: View {
        let id: UUID
        let deckStore: ShellDeckStore
        @ObservedObject private var editors = EditorCenter.shared

        var body: some View {
            if let workspace = editors.workspaces.first(where: { $0.id == id }) {
                EditorPage(workspace: workspace, model: deckStore.editorModel(for: id))
            }
        }
    }

    private struct MonitorDeckSlot: View {
        let id: UUID
        @ObservedObject private var monitors = MonitorCenter.shared

        var body: some View {
            if let session = monitors.sessions.first(where: { $0.id == id }) {
                MonitorPage(session: session)
            }
        }
    }

    private struct DesktopDeckSlot: View {
        let id: UUID
        @ObservedObject private var desktops = RemoteDesktopManager.shared

        var body: some View {
            if let session = desktops.sessions.first(where: { $0.id == id }) {
                RemoteDesktopPage(session: session)
            }
        }
    }

    /// Runs `body` on the main run loop's next turn, out of the update SwiftUI
    /// is in. In the common modes, so also while a menu is open or a window is
    /// being resized, when the main queue's tasks may wait.
    @MainActor
    func onNextRunLoopTurn(_ body: @escaping @MainActor () -> Void) {
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) {
            MainActor.assumeIsolated(body)
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }

#endif
