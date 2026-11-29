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
        case dashboard
        case servers
        case identities
        case snippets
        case portForward
        case desktops
        case terminal
        case monitor(UUID)
        case transfer(UUID)
        case editor(UUID)
        case desktop(UUID)

        init(_ route: Route) {
            switch route {
            case .home: self = .home
            case .dashboard: self = .dashboard
            case .servers: self = .servers
            case .identities: self = .identities
            case .snippets: self = .snippets
            case .portForward: self = .portForward
            case .desktops: self = .desktops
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
        let servers = ServersPageModel()
        let identities = IdentitiesPageModel()
        let snippets = SnippetsPageModel()
        let portForward = PortForwardPageModel()
        let desktops = RemoteDesktopsPageModel()
        var terminal = TerminalPageModel()
        var activeToolbarRoute: Route = AppRouter.shared.route
        var leadingToolbarSize = CGSize(width: 1, height: 1)
        var trailingToolbarSize = CGSize(width: 1, height: 1)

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
    private final class DeckSlotState {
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
            CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isFlushScheduled = false
                    self.pruneClosedSessions(activeKeys: DeckKey.activeSessionKeys())
                    if let target = self.scheduledRoute {
                        self.scheduledRoute = nil
                        self.transition(to: target)
                    }
                }
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }

        private func enqueuePrune() {
            CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) { [weak self] in
                MainActor.assumeIsolated {
                    self?.pruneClosedSessions(activeKeys: DeckKey.activeSessionKeys())
                }
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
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
                .environment(RayonStore.shared)
                .tint(.rxAccent)
        }

        @ViewBuilder private var slotContent: some View {
            switch key {
            case .home:
                HomeView()
            case .dashboard:
                DashboardView()
            case .servers:
                ServersView(model: deckStore.servers, columns: serverColumns)
            case .identities:
                IdentitiesView(model: deckStore.identities)
            case .snippets:
                SnippetsView(model: deckStore.snippets)
            case .portForward:
                PortForwardView(model: deckStore.portForward)
            case .desktops:
                RemoteDesktopsView(model: deckStore.desktops)
            case .terminal:
                TerminalDeckSlot(route: state.route, model: deckStore.terminal)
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
        let model: TerminalPageModel
        @ObservedObject private var terminals = TerminalManager.shared

        var body: some View {
            if case let .terminal(id) = route,
               let context = terminals.sessionContexts.first(where: { $0.id == id })
            {
                TerminalPage(context: context, model: model)
            } else if let fallback = terminals.sessionContexts.first {
                TerminalPage(context: fallback, model: model)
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

    // MARK: - Lightweight Cold Entrance Shell

    private struct DeckEntranceHost: View {
        let state: DeckSlotState

        var body: some View {
            DeckEntranceView(route: state.route)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private struct DeckEntranceView: View {
        let route: Route
        @AppSetting(AppSettings.serverRedaction) private var redaction

        var body: some View {
            switch route {
            case .home:
                Color.clear
            case .dashboard:
                dashboardShell
            case .servers:
                titledCardShell { PageTitle("Servers") }
            case .identities:
                titledCardShell { PageTitle("Identities") }
            case .snippets:
                snippetsShell
            case .portForward:
                titledCardShell { PageTitle("Port Forward") }
            case .desktops:
                titledCardShell {
                    PageTitle("Remote Desktop", subtitle: "VNC, macOS Screen Sharing and NetEase UU Remote")
                }
            case .terminal:
                terminalShell
            case let .transfer(id):
                let context = FileTransferManager.shared.transfers.first { $0.id == id }
                let title = redaction == .all ? String(localized: "File Transfer") : (context?.machine.name ?? String(localized: "File Transfer"))
                let subtitle = redaction == .none ? (context?.machine.getCommand(insertLeadingSSH: false) ?? "") : ""
                titledCardShell {
                    PageTitle("\(title)", subtitle: "\(subtitle)")
                }
            case let .editor(id):
                let workspace = EditorCenter.shared.workspaces.first { $0.id == id }
                let title = redaction == .all ? String(localized: "Editor") : (workspace?.context.machine.name ?? String(localized: "Editor"))
                let subtitle = redaction == .none ? (workspace?.context.machine.getCommand(insertLeadingSSH: false) ?? "") : ""
                titledCardShell {
                    PageTitle("\(title)", subtitle: "\(subtitle)")
                }
            case let .monitor(id):
                let session = MonitorCenter.shared.session(withID: id)
                let title = redaction == .all ? String(localized: "Server") : (session?.machine.name ?? String(localized: "Server"))
                titledCardShell {
                    PageTitle("\(title)")
                }
            case .desktop:
                PageCanvas(scrolls: false) {
                    RoundedRectangle(cornerRadius: RX.Radius.md, style: .continuous)
                        .fill(Color.rxSurface.opacity(0.65))
                        .overlay(
                            RoundedRectangle(cornerRadius: RX.Radius.md, style: .continuous)
                                .strokeBorder(Color.rxHairline)
                        )
                }
            }
        }

        private var dashboardShell: some View {
            GeometryReader { proxy in
                if proxy.size.width > 0 {
                    let width = max(0, proxy.size.width - RX.Space.s6 * 2)
                    let count = RayonStore.shared.machineCount
                    VStack(alignment: .leading, spacing: RX.Space.s3) {
                        if count == 0 {
                            RoundedRectangle(cornerRadius: RX.Radius.card, style: .continuous)
                                .fill(Color.clear)
                                .frame(maxWidth: 640, minHeight: 180, maxHeight: 180)
                                .rxCardChrome(radius: RX.Radius.card)
                                .frame(maxWidth: .infinity)
                        } else {
                            SectionTitle("Servers")
                                .frame(maxWidth: .infinity, alignment: .leading)
                            let columns = DeterministicGrid.columns(
                                for: width,
                                minimum: DashboardView.minimumTileWidth,
                                spacing: RX.Space.s4
                            )
                            let tileCount = min(count + 1, columns.count * 2)
                            LazyVGrid(columns: columns, spacing: RX.Space.s4) {
                                ForEach(0 ..< tileCount, id: \.self) { _ in
                                    RoundedRectangle(cornerRadius: RX.Radius.card, style: .continuous)
                                        .fill(Color.clear)
                                        .frame(height: DashboardView.tileHeight)
                                        .rxCardChrome(radius: RX.Radius.card)
                                }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(RX.Space.s6)
                }
            }
        }

        private var snippetsShell: some View {
            GeometryReader { proxy in
                if proxy.size.width > 0 {
                    let width = max(0, proxy.size.width - RX.Space.s6 * 2)
                    let count = RayonStore.shared.snippetCount
                    PageCanvas(scrolls: false) {
                        PageTitle("Snippets")
                    } content: {
                        if count == 0 {
                            RoundedRectangle(cornerRadius: RX.Radius.card, style: .continuous)
                                .fill(Color.clear)
                                .frame(maxWidth: .infinity, minHeight: 180, maxHeight: 180)
                                .rxCardChrome(radius: RX.Radius.card)
                        } else {
                            let columns = DeterministicGrid.columns(for: width, minimum: 280, spacing: RX.Space.s4)
                            let tileCount = min(count, columns.count * 2)
                            LazyVGrid(columns: columns, spacing: RX.Space.s4) {
                                ForEach(0 ..< tileCount, id: \.self) { _ in
                                    RoundedRectangle(cornerRadius: RX.Radius.card, style: .continuous)
                                        .fill(Color.clear)
                                        .frame(height: 136)
                                        .rxCardChrome(radius: RX.Radius.card)
                                }
                            }
                        }
                    }
                }
            }
        }

        private var terminalShell: some View {
            VStack(spacing: 0) {
                RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                    .fill(Color.rxTerminalBackground.opacity(0.88))
                    .overlay(
                        RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                            .strokeBorder(Color.rxHairline, lineWidth: 1)
                    )
                    .padding(.horizontal, RX.Space.s6)
                Color.clear
                    .frame(height: 32)
            }
            .padding(.top, RX.Space.s3)
        }

        private func titledCardShell<Header: View>(@ViewBuilder header: () -> Header) -> some View {
            PageCanvas(scrolls: false, header: header) {
                RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                    .fill(Color.clear)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .rxCardChrome(radius: RX.Radius.lg)
            }
        }
    }

    // MARK: - Keep-Alive Unified Toolbar Slots & Active Route Chrome

    enum ToolbarSlotRole {
        case leading
        case trailing
    }

    struct KeepAliveToolbarSlot: View {
        let role: ToolbarSlotRole
        let deckStore: ShellDeckStore

        var body: some View {
            let size = role == .leading ? deckStore.leadingToolbarSize : deckStore.trailingToolbarSize
            KeepAliveToolbarRepresentable(role: role, size: size, deckStore: deckStore)
                .frame(width: size.width, height: size.height)
        }
    }

    private struct KeepAliveToolbarRepresentable: NSViewRepresentable {
        let role: ToolbarSlotRole
        let size: CGSize
        let deckStore: ShellDeckStore

        func makeNSView(context _: Context) -> ToolbarSlotNSView {
            let view = ToolbarSlotNSView(role: role, deckStore: deckStore)
            view.didCommitWrapperSize(size)
            return view
        }

        func updateNSView(_ nsView: ToolbarSlotNSView, context _: Context) {
            nsView.didCommitWrapperSize(size)
            nsView.needsLayout = true
        }
    }

    private final class ToolbarHostingView<Content: View>: NSHostingView<Content> {
        var onSizeInvalidated: (() -> Void)?
        private var lastObservedSize = CGSize.zero

        override func invalidateIntrinsicContentSize() {
            super.invalidateIntrinsicContentSize()
            onSizeInvalidated?()
        }

        override func layout() {
            super.layout()
            let ideal = intrinsicContentSize
            if ideal != lastObservedSize {
                lastObservedSize = ideal
                onSizeInvalidated?()
            }
        }
    }

    @MainActor
    final class ToolbarSlotNSView: NSView {
        private struct Entry {
            let hostingView: ToolbarHostingView<AnyView>
            let slotState: DeckSlotState
        }

        let role: ToolbarSlotRole
        let deckStore: ShellDeckStore

        private var entries: [DeckKey: Entry] = [:]
        private var activeKey: DeckKey?
        private var currentSize = NSSize(width: 1, height: 1)
        private(set) var lastSyncedToolbarSize = CGSize.zero
        private var scheduledRoute: Route?
        private var isFlushScheduled = false
        private var isSizeRefreshScheduled = false
        private var isToolbarSyncScheduled = false
        private var isPostCommitObserverScheduled = false
        private var isApplyingItemMetadata = false
        private var isMetadataReassertScheduled = false
        private weak var observedToolbarItem: NSToolbarItem?
        private var toolbarItemObservations: [NSKeyValueObservation] = []
        private weak var cachedToolbarItem: NSToolbarItem?
        private weak var cachedToolbar: NSToolbar?
        private lazy var overflowController = ToolbarOverflowMenuController(slotView: self)
        private var cancellables = Set<AnyCancellable>()

        private lazy var widthConstraint: NSLayoutConstraint = {
            let constraint = widthAnchor.constraint(equalToConstant: 1)
            constraint.priority = .defaultHigh
            return constraint
        }()

        private lazy var heightConstraint: NSLayoutConstraint = {
            let constraint = heightAnchor.constraint(equalToConstant: 1)
            constraint.priority = .defaultHigh
            return constraint
        }()

        init(role: ToolbarSlotRole, deckStore: ShellDeckStore) {
            self.role = role
            self.deckStore = deckStore
            super.init(frame: .zero)
            translatesAutoresizingMaskIntoConstraints = false
            setContentHuggingPriority(.required, for: .horizontal)
            setContentHuggingPriority(.required, for: .vertical)
            setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            setContentCompressionResistancePriority(.defaultHigh, for: .vertical)
            NSLayoutConstraint.activate([widthConstraint, heightConstraint])
            applyRoute(AppRouter.shared.route)
            bindRouterAndSessions()
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { nil }

        override var intrinsicContentSize: NSSize { currentSize }

        fileprivate var activeHostingView: NSView? {
            guard let activeKey, let entry = entries[activeKey], !entry.hostingView.isHidden else { return nil }
            return entry.hostingView
        }

        private var resolvedToolbarItem: NSToolbarItem? {
            if let window, let toolbar = window.toolbar {
                cachedToolbar = toolbar
                let expectedID = role == .leading ? "leading" : "trailing"
                if let found = toolbar.items.first(where: { item in
                    if item.itemIdentifier.rawValue == expectedID { return true }
                    guard let itemView = item.view else { return false }
                    return isDescendant(of: itemView)
                }) {
                    cachedToolbarItem = found
                    observeToolbarItemIfNeeded(found)
                    return found
                }
            }
            if let cachedToolbarItem {
                observeToolbarItemIfNeeded(cachedToolbarItem)
            }
            return cachedToolbarItem
        }

        private func observeToolbarItemIfNeeded(_ item: NSToolbarItem) {
            guard observedToolbarItem !== item else { return }
            observedToolbarItem = item
            toolbarItemObservations.removeAll()
            // SwiftUI's `AppKitToolbarItem` re-synthesizes `label` and
            // `menuFormRepresentation` whenever `ToolbarItemHostingView.layout()`
            // flushes `ViewGraph` outputs. Observing KVO lets us re-apply our
            // multi-item overflow menu and clean label without touching layout.
            toolbarItemObservations.append(
                item.observe(\.menuFormRepresentation, options: [.new]) { [weak self] _, _ in
                    MainActor.assumeIsolated {
                        guard let self, !self.isApplyingItemMetadata else { return }
                        self.scheduleMetadataReassert()
                    }
                }
            )
            toolbarItemObservations.append(
                item.observe(\.label, options: [.new]) { [weak self] _, _ in
                    MainActor.assumeIsolated {
                        guard let self, !self.isApplyingItemMetadata else { return }
                        self.scheduleMetadataReassert()
                    }
                }
            )
        }

        private func scheduleMetadataReassert() {
            guard !isMetadataReassertScheduled else { return }
            isMetadataReassertScheduled = true
            CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isMetadataReassertScheduled = false
                    self.applyToolbarItemMetadata()
                }
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }

        private func applyToolbarItemMetadata() {
            configureToolbarAppearance()
            guard let item = resolvedToolbarItem else { return }
            isApplyingItemMetadata = true
            defer { isApplyingItemMetadata = false }
            let label = slotLabel
            if item.label != label {
                item.label = label
            }
            if item.paletteLabel != label {
                item.paletteLabel = label
            }
            let menuItem = overflowController.makeMenuFormRepresentation(for: role)
            if item.menuFormRepresentation !== menuItem {
                item.menuFormRepresentation = menuItem
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            _ = resolvedToolbarItem
            configureToolbarAppearance()
            scheduleToolbarSync()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            for entry in entries.values {
                entry.hostingView.needsDisplay = true
                entry.hostingView.needsLayout = true
            }
        }

        override func layout() {
            super.layout()
            if let activeKey, let entry = entries[activeKey], !entry.hostingView.isHidden {
                entry.hostingView.frame = bounds
            }
        }

        /// Called from `KeepAliveToolbarRepresentable` once SwiftUI commits
        /// `.frame(width: size.width, height: size.height)` onto the outer toolbar
        /// wrapper so in-place dynamic slot growth (such as `Terminal`'s
        /// `Reconnect` button appearing without a route transition) immediately
        /// re-layouts `NSToolbarItemViewer` and keeps the trailing margin intact.
        func didCommitWrapperSize(_ size: CGSize) {
            guard lastSyncedToolbarSize != size else { return }
            lastSyncedToolbarSize = size
            if widthConstraint.constant != size.width {
                widthConstraint.constant = size.width
            }
            if heightConstraint.constant != size.height {
                heightConstraint.constant = size.height
            }
            invalidateIntrinsicContentSize()
            invalidateEnclosingToolbarLayout(performLayoutNow: false)
            schedulePostFrameToolbarInvalidation()
        }

        private func bindRouterAndSessions() {
            AppRouter.shared.$route
                .dropFirst()
                .sink { [weak self] route in
                    MainActor.assumeIsolated {
                        self?.enqueueRoute(route)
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

        private func enqueueRoute(_ route: Route) {
            scheduledRoute = route
            guard !isFlushScheduled else { return }
            isFlushScheduled = true
            CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isFlushScheduled = false
                    self.pruneClosedSessions(activeKeys: DeckKey.activeSessionKeys())
                    if let route = self.scheduledRoute {
                        self.scheduledRoute = nil
                        self.applyRoute(route)
                        self.syncToolbarState(route: route)
                    }
                }
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }

        private func enqueuePrune() {
            CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) { [weak self] in
                MainActor.assumeIsolated {
                    self?.pruneClosedSessions(activeKeys: DeckKey.activeSessionKeys())
                }
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }

        private func pruneClosedSessions(activeKeys: Set<DeckKey>) {
            for key in Array(entries.keys) where key.isSession && !activeKeys.contains(key) {
                if let removed = entries.removeValue(forKey: key) {
                    removed.hostingView.onSizeInvalidated = nil
                    removed.hostingView.removeFromSuperview()
                }
            }
        }

        private func hasContent(for route: Route) -> Bool {
            switch role {
            case .leading:
                switch route {
                case .servers, .snippets, .terminal, .transfer: true
                default: false
                }
            case .trailing:
                switch route {
                case .home, .dashboard: false
                default: true
                }
            }
        }

        private func applyRoute(_ route: Route) {
            guard hasContent(for: route) else {
                hideAllEntries()
                activeKey = nil
                updateSize(NSSize(width: 1, height: 1))
                scheduleToolbarSync()
                return
            }

            let targetKey = DeckKey(route)
            for (key, entry) in entries where key != targetKey {
                if !entry.hostingView.isHidden {
                    entry.hostingView.isHidden = true
                }
            }

            activeKey = targetKey
            let entry: Entry
            if let existing = entries[targetKey] {
                if existing.slotState.route != route {
                    existing.slotState.route = route
                }
                existing.hostingView.isHidden = false
                entry = existing
            } else {
                let created = makeEntry(for: targetKey, initialRoute: route)
                addSubview(created.hostingView)
                entries[targetKey] = created
                entry = created
            }

            entry.hostingView.layoutSubtreeIfNeeded()
            refreshActiveSize()
            scheduleToolbarSync()
        }

        private func hideAllEntries() {
            for entry in entries.values where !entry.hostingView.isHidden {
                entry.hostingView.isHidden = true
            }
        }

        private func scheduleSizeRefresh() {
            guard !isSizeRefreshScheduled else { return }
            isSizeRefreshScheduled = true
            CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isSizeRefreshScheduled = false
                    self.refreshActiveSize()
                }
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }

        private func refreshActiveSize() {
            guard let activeKey, let entry = entries[activeKey], !entry.hostingView.isHidden else { return }
            entry.hostingView.layoutSubtreeIfNeeded()
            let intrinsic = entry.hostingView.intrinsicContentSize
            let fitted = (intrinsic.width > 0 && intrinsic.height > 0) ? intrinsic : entry.hostingView.fittingSize
            let clamped = NSSize(width: max(1, ceil(fitted.width)), height: max(1, ceil(fitted.height)))
            updateSize(clamped)
            scheduleToolbarSync()
            needsLayout = true
        }

        private func updateSize(_ next: NSSize) {
            guard currentSize != next else { return }
            currentSize = next
            widthConstraint.constant = next.width
            heightConstraint.constant = next.height
            invalidateIntrinsicContentSize()
            scheduleToolbarSync()
        }

        /// Publishes the updated intrinsic size and overflow menu outside any active
        /// SwiftUI `AttributeGraph` pass so `NSToolbarItemViewer` re-anchors cleanly.
        private func scheduleToolbarSync() {
            guard !isToolbarSyncScheduled else { return }
            isToolbarSyncScheduled = true
            CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isToolbarSyncScheduled = false
                    self.syncToolbarState(route: nil)
                }
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }

        private func schedulePostFrameToolbarInvalidation() {
            guard !isPostCommitObserverScheduled else { return }
            isPostCommitObserverScheduled = true
            // CoreAnimation's implicit transaction commits in `.beforeWaiting` at
            // order 2_000_000 (where SwiftUI's `ToolbarBridge` also updates
            // `AppKitToolbarItem`). Running a one-shot observer at `CFIndex.max`
            // executes in the same frame strictly after `ToolbarBridge` finishes.
            let activities = CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue
            let observer = CFRunLoopObserverCreateWithHandler(nil, activities, false, CFIndex.max) { [weak self] observer, _ in
                if let observer {
                    CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)
                }
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isPostCommitObserverScheduled = false
                    self.invalidateEnclosingToolbarLayout(performLayoutNow: true)
                }
            }
            if let observer {
                CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
                CFRunLoopWakeUp(CFRunLoopGetMain())
            }
        }

        private func configureToolbarAppearance() {
            if let toolbar = window?.toolbar ?? cachedToolbar {
                if toolbar.displayMode != .iconOnly {
                    toolbar.displayMode = .iconOnly
                }
                if toolbar.allowsUserCustomization {
                    toolbar.allowsUserCustomization = false
                }
            }
        }

        private var slotLabel: String {
            guard activeKey != nil else { return "" }
            return role == .leading ? String(localized: "Tools") : String(localized: "Actions")
        }

        private func invalidateEnclosingToolbarLayout(performLayoutNow: Bool) {
            configureToolbarAppearance()
            let item = resolvedToolbarItem
            if performLayoutNow {
                layoutSubtreeIfNeeded()
            }
            if let itemView = item?.view {
                itemView.invalidateIntrinsicContentSize()
                itemView.needsLayout = true
                if performLayoutNow {
                    itemView.layoutSubtreeIfNeeded()
                }
                itemView.superview?.invalidateIntrinsicContentSize()
                itemView.superview?.needsLayout = true
                itemView.superview?.superview?.invalidateIntrinsicContentSize()
                itemView.superview?.superview?.needsLayout = true
                if performLayoutNow {
                    itemView.superview?.superview?.layoutSubtreeIfNeeded()
                }
            }
            (window?.toolbar ?? cachedToolbar)?.validateVisibleItems()
            if performLayoutNow {
                applyToolbarItemMetadata()
            }
        }

        private func syncToolbarState(route: Route?) {
            deckStore.setToolbarSize(currentSize, for: role)
            if let route, deckStore.activeToolbarRoute != route {
                deckStore.activeToolbarRoute = route
            }
            invalidateEnclosingToolbarLayout(performLayoutNow: true)
            schedulePostFrameToolbarInvalidation()
        }

        private func makeEntry(for key: DeckKey, initialRoute: Route) -> Entry {
            let state = DeckSlotState(route: initialRoute, isVisible: true)
            let onInvalidate: () -> Void = { [weak self, key] in
                MainActor.assumeIsolated {
                    guard let self, self.activeKey == key else { return }
                    self.scheduleSizeRefresh()
                }
            }
            let view = ToolbarSlotContent(
                role: role,
                state: state,
                deckStore: deckStore,
                onSizeInvalidated: onInvalidate
            )
            .environment(RayonStore.shared)
            .tint(.rxAccent)
            let host = ToolbarHostingView(rootView: AnyView(view))
            host.sizingOptions = [.intrinsicContentSize]
            host.onSizeInvalidated = onInvalidate
            return Entry(hostingView: host, slotState: state)
        }
    }

    /// Builds a complete multi-item `menuFormRepresentation` for `KeepAliveToolbarSlot`
    /// so `NSToolbar`'s `[»]` overflow menu exposes every live button, capsule segment,
    /// and menu instead of collapsing a custom-view `NSToolbarItem` into a single item.
    @MainActor
    private final class ToolbarOverflowMenuController: NSObject, NSMenuDelegate {
        private struct CollectedAction {
            let minX: CGFloat
            let order: Int
            let title: String
            let image: NSImage?
            let isEnabled: Bool
            let state: NSControl.StateValue
            let submenuItems: [(title: String, isSeparator: Bool, isEnabled: Bool, state: NSControl.StateValue, invoke: () -> Void)]?
            let invoke: (() -> Void)?
        }

        private weak var slotView: ToolbarSlotNSView?
        private var handlers: [Int: () -> Void] = [:]
        private(set) var currentMenuItem: NSMenuItem?

        init(slotView: ToolbarSlotNSView) {
            self.slotView = slotView
        }

        func makeMenuFormRepresentation(for role: ToolbarSlotRole) -> NSMenuItem? {
            guard let slotView, let host = slotView.activeHostingView else {
                currentMenuItem = nil
                return nil
            }
            let actions = sortedActions(in: host, coordinateSpace: slotView)
            guard !actions.isEmpty else {
                currentMenuItem = nil
                return nil
            }

            if actions.count == 1, let single = actions.first, single.submenuItems == nil {
                handlers.removeAll()
                handlers[1] = single.invoke
                let item = NSMenuItem(title: single.title, action: #selector(invokeMenuAction(_:)), keyEquivalent: "")
                item.target = self
                item.tag = 1
                item.image = single.image
                item.isEnabled = single.isEnabled
                item.state = single.state
                currentMenuItem = item
                return item
            }

            let menuTitle = role == .leading ? String(localized: "Tools") : String(localized: "Actions")
            let submenu = NSMenu(title: menuTitle)
            submenu.autoenablesItems = false
            submenu.delegate = self
            populate(submenu, with: actions)

            let parent = NSMenuItem(title: menuTitle, action: nil, keyEquivalent: "")
            parent.submenu = submenu
            currentMenuItem = parent
            return parent
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            guard let slotView, let host = slotView.activeHostingView else {
                menu.removeAllItems()
                handlers.removeAll()
                return
            }
            populate(menu, with: sortedActions(in: host, coordinateSpace: slotView))
        }

        private func sortedActions(in host: NSView, coordinateSpace: NSView) -> [CollectedAction] {
            var actions: [CollectedAction] = []
            var handledObjects = Set<ObjectIdentifier>()
            var handledRects: [CGRect] = []
            collectViewActions(
                in: host,
                coordinateSpace: coordinateSpace,
                handledObjects: &handledObjects,
                handledRects: &handledRects,
                into: &actions
            )
            collectAccessibilityActions(
                from: host,
                coordinateSpace: coordinateSpace,
                handledObjects: handledObjects,
                handledRects: &handledRects,
                into: &actions
            )
            actions.sort {
                if abs($0.minX - $1.minX) > 0.5 { return $0.minX < $1.minX }
                return $0.order < $1.order
            }
            return actions
        }

        private func populate(_ menu: NSMenu, with actions: [CollectedAction]) {
            menu.removeAllItems()
            handlers.removeAll()
            var nextTag = 1

            for action in actions {
                if let subItems = action.submenuItems {
                    let sub = NSMenu(title: action.title)
                    sub.autoenablesItems = false
                    for entry in subItems {
                        if entry.isSeparator {
                            sub.addItem(.separator())
                        } else {
                            let tag = nextTag
                            nextTag += 1
                            handlers[tag] = entry.invoke
                            let item = NSMenuItem(title: entry.title, action: #selector(invokeMenuAction(_:)), keyEquivalent: "")
                            item.target = self
                            item.tag = tag
                            item.isEnabled = entry.isEnabled
                            item.state = entry.state
                            sub.addItem(item)
                        }
                    }
                    let parent = NSMenuItem(title: action.title, action: nil, keyEquivalent: "")
                    parent.image = action.image
                    parent.isEnabled = action.isEnabled
                    parent.submenu = sub
                    menu.addItem(parent)
                } else if let invoke = action.invoke {
                    let tag = nextTag
                    nextTag += 1
                    handlers[tag] = invoke
                    let item = NSMenuItem(title: action.title, action: #selector(invokeMenuAction(_:)), keyEquivalent: "")
                    item.target = self
                    item.tag = tag
                    item.image = action.image
                    item.isEnabled = action.isEnabled
                    item.state = action.state
                    menu.addItem(item)
                }
            }
        }

        @objc private func invokeMenuAction(_ sender: NSMenuItem) {
            handlers[sender.tag]?()
        }

        private func collectViewActions(
            in view: NSView,
            coordinateSpace: NSView,
            handledObjects: inout Set<ObjectIdentifier>,
            handledRects: inout [CGRect],
            into out: inout [CollectedAction]
        ) {
            guard !view.isHidden, view.alphaValue > 0.01 else { return }

            if let anchor = view as? ToolbarOverflowItemView {
                Self.markSubtreeHandled(anchor, into: &handledObjects)
                guard let title = Self.firstNonEmpty(anchor.itemTitle) else { return }
                let localRect = coordinateSpace.convert(anchor.bounds, from: anchor)
                if localRect.width > 0 {
                    handledRects.append(localRect)
                }
                let image = anchor.itemSystemImage.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
                if let submenuBuilder = anchor.itemSubmenuBuilder {
                    let entries = submenuBuilder().map {
                        (title: $0.title, isSeparator: $0.isSeparator, isEnabled: $0.isEnabled, state: $0.state, invoke: $0.invoke)
                    }
                    out.append(CollectedAction(
                        minX: localRect.minX,
                        order: out.count,
                        title: title,
                        image: image,
                        isEnabled: anchor.itemEnabled,
                        state: anchor.itemState,
                        submenuItems: entries,
                        invoke: nil
                    ))
                } else if let action = anchor.itemAction {
                    out.append(CollectedAction(
                        minX: localRect.minX,
                        order: out.count,
                        title: title,
                        image: image,
                        isEnabled: anchor.itemEnabled,
                        state: anchor.itemState,
                        submenuItems: nil,
                        invoke: action
                    ))
                }
                return
            }

            if view is NSTextField {
                Self.markSubtreeHandled(view, into: &handledObjects)
                let localRect = coordinateSpace.convert(view.bounds, from: view)
                if localRect.width > 0 { handledRects.append(localRect) }
                return
            }

            if let segmented = view as? NSSegmentedControl {
                Self.markSubtreeHandled(segmented, into: &handledObjects)
                let localRect = coordinateSpace.convert(segmented.bounds, from: segmented)
                if localRect.width > 0 { handledRects.append(localRect) }
                let axChildren = segmented.accessibilityChildren() ?? []
                for index in 0 ..< segmented.segmentCount {
                    let axChild = index < axChildren.count ? (axChildren[index] as AnyObject) : nil
                    let axLabel = axChild?.accessibilityLabel?()
                        ?? segmented.image(forSegment: index)?.accessibilityDescription
                    guard let title = Self.firstNonEmpty(
                        segmented.label(forSegment: index),
                        axLabel,
                        segmented.toolTip(forSegment: index)
                    ) else { continue }
                    let enabled = segmented.isEnabled && segmented.isEnabled(forSegment: index)
                    let state: NSControl.StateValue = (segmented.trackingMode == .selectOne && segmented.selectedSegment == index) ? .on : .off
                    out.append(CollectedAction(
                        minX: localRect.minX,
                        order: index,
                        title: title,
                        image: segmented.image(forSegment: index),
                        isEnabled: enabled,
                        state: state,
                        submenuItems: nil,
                        invoke: { [weak segmented, weak axChild] in
                            if axChild?.accessibilityPerformPress?() == true {
                                return
                            }
                            guard let segmented, index < segmented.segmentCount else { return }
                            segmented.selectedSegment = index
                            _ = segmented.sendAction(segmented.action, to: segmented.target)
                        }
                    ))
                }
                return
            }

            if let popUp = view as? NSPopUpButton, let popupMenu = popUp.menu {
                Self.markSubtreeHandled(popUp, into: &handledObjects)
                let localRect = coordinateSpace.convert(popUp.bounds, from: popUp)
                guard !Self.overlapsHandledRect(localRect, in: handledRects) else { return }
                if localRect.width > 0 { handledRects.append(localRect) }
                let title = Self.firstNonEmpty(popUp.title, popUp.accessibilityLabel(), popUp.toolTip) ?? String(localized: "More")
                out.append(CollectedAction(
                    minX: localRect.minX,
                    order: out.count,
                    title: title,
                    image: popUp.image,
                    isEnabled: popUp.isEnabled,
                    state: .off,
                    submenuItems: Self.forwardMenuItems(from: popupMenu),
                    invoke: nil
                ))
                return
            }

            if let button = view as? NSButton {
                Self.markSubtreeHandled(button, into: &handledObjects)
                guard button.bounds.width >= 20 else { return }
                let localRect = coordinateSpace.convert(button.bounds, from: button)
                guard !Self.overlapsHandledRect(localRect, in: handledRects) else { return }
                if localRect.width > 0 { handledRects.append(localRect) }
                guard let title = Self.firstNonEmpty(button.title, button.accessibilityLabel(), button.toolTip) else { return }
                if let buttonMenu = button.menu, !buttonMenu.items.isEmpty {
                    out.append(CollectedAction(
                        minX: localRect.minX,
                        order: out.count,
                        title: title,
                        image: button.image,
                        isEnabled: button.isEnabled,
                        state: .off,
                        submenuItems: Self.forwardMenuItems(from: buttonMenu),
                        invoke: nil
                    ))
                } else {
                    out.append(CollectedAction(
                        minX: localRect.minX,
                        order: out.count,
                        title: title,
                        image: button.image,
                        isEnabled: button.isEnabled,
                        state: .off,
                        submenuItems: nil,
                        invoke: { [weak button] in
                            button?.performClick(nil)
                        }
                    ))
                }
                return
            }

            for subview in view.subviews {
                collectViewActions(
                    in: subview,
                    coordinateSpace: coordinateSpace,
                    handledObjects: &handledObjects,
                    handledRects: &handledRects,
                    into: &out
                )
            }
        }

        /// Walks `NSHostingView`'s Accessibility hierarchy recursively (sorted
        /// left-to-right by `accessibilityFrame().minX`) to pick up SwiftUI-hosted
        /// `AXButton` / `AXPopUpButton` / `AXCheckBox` / `AXMenuButton` elements
        /// that have no AppKit `NSButton` view, deduplicating against `NSView`s.
        private func collectAccessibilityActions(
            from root: AnyObject,
            coordinateSpace: NSView,
            handledObjects: Set<ObjectIdentifier>,
            handledRects: inout [CGRect],
            into out: inout [CollectedAction]
        ) {
            guard !handledObjects.contains(ObjectIdentifier(root)) else { return }
            guard let rawChildren = root.accessibilityChildren?(), !rawChildren.isEmpty else { return }

            let children = rawChildren.map { $0 as AnyObject }.sorted { lhs, rhs in
                let lx = lhs.accessibilityFrame?().minX ?? 0
                let rx = rhs.accessibilityFrame?().minX ?? 0
                return lx < rx
            }

            for element in children {
                guard !handledObjects.contains(ObjectIdentifier(element)) else { continue }
                if let parent = element.accessibilityParent?() as AnyObject?,
                   handledObjects.contains(ObjectIdentifier(parent))
                {
                    continue
                }

                let role = element.accessibilityRole?()
                if role == .textField {
                    continue
                }

                if let role, Self.actionableAccessibilityRoles.contains(role) {
                    let axFrame = element.accessibilityFrame?() ?? .zero
                    let localRect = Self.convertAccessibilityRect(axFrame, to: coordinateSpace)
                    if localRect.width > 0, localRect.width < 18 || localRect.height < 16 {
                        continue
                    }
                    if localRect != .zero, Self.overlapsHandledRect(localRect, in: handledRects) {
                        continue
                    }
                    guard let title = Self.firstNonEmpty(
                        element.accessibilityLabel?(),
                        element.accessibilityTitle?(),
                        element.accessibilityHelp?()
                    ) else { continue }
                    let isEnabled = element.isAccessibilityEnabled?() ?? true
                    let isChecked = ((element as? any NSAccessibilityProtocol)?.accessibilityValue() as? NSNumber)?.intValue == 1
                    let state: NSControl.StateValue = isChecked ? .on : .off
                    if localRect != .zero {
                        handledRects.append(localRect)
                    }
                    out.append(CollectedAction(
                        minX: localRect.minX,
                        order: out.count,
                        title: title,
                        image: nil,
                        isEnabled: isEnabled,
                        state: state,
                        submenuItems: nil,
                        invoke: { [weak element] in
                            _ = element?.accessibilityPerformPress?()
                        }
                    ))
                    continue
                }

                collectAccessibilityActions(
                    from: element,
                    coordinateSpace: coordinateSpace,
                    handledObjects: handledObjects,
                    handledRects: &handledRects,
                    into: &out
                )
            }
        }

        private static let actionableAccessibilityRoles: Set<NSAccessibility.Role> = [
            .button,
            .popUpButton,
            .menuButton,
            .checkBox,
            .radioButton,
        ]

        private static func convertAccessibilityRect(_ axFrame: CGRect, to coordinateSpace: NSView) -> CGRect {
            guard axFrame != .zero else { return .zero }
            guard let window = coordinateSpace.window else { return axFrame }
            let windowRect = window.convertFromScreen(axFrame)
            return coordinateSpace.convert(windowRect, from: nil)
        }

        private static func overlapsHandledRect(_ candidate: CGRect, in rects: [CGRect]) -> Bool {
            guard candidate.width > 0 else { return false }
            let mid = CGPoint(x: candidate.midX, y: candidate.midY)
            return rects.contains { existing in
                guard existing.width > 0 else { return false }
                if existing.insetBy(dx: -2, dy: -4).contains(mid) { return true }
                let overlapX = min(existing.maxX, candidate.maxX) - max(existing.minX, candidate.minX)
                return overlapX > min(existing.width, candidate.width) * 0.5
            }
        }

        private static func markSubtreeHandled(_ view: NSView, into handledObjects: inout Set<ObjectIdentifier>) {
            handledObjects.insert(ObjectIdentifier(view))
            if let control = view as? NSControl, let cell = control.cell {
                handledObjects.insert(ObjectIdentifier(cell))
            }
            for child in view.accessibilityChildren() ?? [] {
                handledObjects.insert(ObjectIdentifier(child as AnyObject))
            }
            for subview in view.subviews {
                markSubtreeHandled(subview, into: &handledObjects)
            }
        }

        private static func forwardMenuItems(
            from sourceMenu: NSMenu
        ) -> [(title: String, isSeparator: Bool, isEnabled: Bool, state: NSControl.StateValue, invoke: () -> Void)] {
            sourceMenu.items.enumerated().compactMap { index, item in
                if item.isHidden { return nil }
                if item.isSeparatorItem {
                    return ("", true, false, .off, {})
                }
                return (
                    title: item.title,
                    isSeparator: false,
                    isEnabled: item.isEnabled,
                    state: item.state,
                    invoke: { [weak sourceMenu] in
                        sourceMenu?.performActionForItem(at: index)
                    }
                )
            }
        }

        private static func firstNonEmpty(_ candidates: String?...) -> String? {
            for candidate in candidates {
                if let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
                    return trimmed
                }
            }
            return nil
        }
    }

    private struct ToolbarSlotContent: View {
        let role: ToolbarSlotRole
        let state: DeckSlotState
        let deckStore: ShellDeckStore
        let onSizeInvalidated: () -> Void

        var body: some View {
            Group {
                switch role {
                case .leading:
                    ShellLeadingToolbar(route: state.route, deckStore: deckStore)
                case .trailing:
                    ShellTrailingToolbar(route: state.route, deckStore: deckStore)
                }
            }
            .fixedSize()
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { _ in
                onSizeInvalidated()
            }
        }
    }

    private struct ShellLeadingToolbar: View {
        let route: Route
        let deckStore: ShellDeckStore
        @ObservedObject private var terminals = TerminalManager.shared
        @ObservedObject private var transfers = FileTransferManager.shared

        var body: some View {
            switch route {
            case .servers:
                ServersLeadingToolbar()
            case .snippets:
                SnippetsLeadingToolbar(model: deckStore.snippets)
            case let .terminal(id):
                if let context = terminals.sessionContexts.first(where: { $0.id == id }) {
                    TerminalLeadingToolbar(context: context, model: deckStore.terminal)
                }
            case let .transfer(id):
                if let context = transfers.transfers.first(where: { $0.id == id }) {
                    FileTransferLeadingToolbar(context: context, browser: deckStore.fileBrowser(for: context))
                }
            default:
                Color.clear.frame(width: 1, height: 1)
            }
        }
    }

    struct PrincipalToolbarObserver: View {
        let deckStore: ShellDeckStore

        var body: some View {
            ShellPrincipalToolbar(route: deckStore.activeToolbarRoute)
        }
    }

    private struct ShellPrincipalToolbar: View {
        let route: Route
        @ObservedObject private var terminals = TerminalManager.shared
        @ObservedObject private var transfers = FileTransferManager.shared
        @ObservedObject private var editors = EditorCenter.shared
        @ObservedObject private var monitors = MonitorCenter.shared
        @ObservedObject private var desktops = RemoteDesktopManager.shared

        private var toolSwitch: ServerToolSwitch? {
            switch route {
            case let .terminal(id):
                guard let context = terminals.sessionContexts.first(where: { $0.id == id }),
                      context.remoteType == .machine
                else { return nil }
                return ServerToolSwitch(machine: context.machine.id, current: .terminal)
            case let .transfer(id):
                return transfers.transfers.first { $0.id == id }.map { ServerToolSwitch(machine: $0.machine.id, current: .files) }
            case let .editor(id):
                return editors.workspaces.first { $0.id == id }.map { ServerToolSwitch(machine: $0.context.machine.id, current: .editor) }
            case let .monitor(id):
                return monitors.sessions.first { $0.id == id }.map { ServerToolSwitch(machine: $0.machine.id, current: .monitor) }
            case let .desktop(id):
                return desktops.sessions.first { $0.id == id }.map { ServerToolSwitch(machine: $0.machine.id, current: .desktop) }
            default:
                return nil
            }
        }

        var body: some View {
            if let toolSwitch {
                ServerToolSwitcher(machine: toolSwitch.machine, current: toolSwitch.current)
            } else {
                Color.clear.frame(width: 1, height: 1)
            }
        }
    }

    private struct ShellTrailingToolbar: View {
        let route: Route
        let deckStore: ShellDeckStore
        @ObservedObject private var terminals = TerminalManager.shared
        @ObservedObject private var transfers = FileTransferManager.shared
        @ObservedObject private var editors = EditorCenter.shared
        @ObservedObject private var monitors = MonitorCenter.shared
        @ObservedObject private var desktops = RemoteDesktopManager.shared

        var body: some View {
            switch route {
            case .home, .dashboard:
                Color.clear.frame(width: 1, height: 1)
            case .servers:
                ServersTrailingToolbar(model: deckStore.servers)
            case .identities:
                IdentitiesTrailingToolbar(model: deckStore.identities)
            case .snippets:
                SnippetsTrailingToolbar(model: deckStore.snippets)
            case .portForward:
                PortForwardTrailingToolbar(model: deckStore.portForward)
            case .desktops:
                RemoteDesktopsTrailingToolbar(model: deckStore.desktops)
            case let .terminal(id):
                if let context = terminals.sessionContexts.first(where: { $0.id == id }) {
                    TerminalTrailingToolbar(context: context)
                }
            case let .transfer(id):
                if let context = transfers.transfers.first(where: { $0.id == id }) {
                    FileTransferTrailingToolbar(context: context, browser: deckStore.fileBrowser(for: context))
                }
            case let .editor(id):
                if let workspace = editors.workspaces.first(where: { $0.id == id }) {
                    EditorTrailingToolbar(workspace: workspace, model: deckStore.editorModel(for: id))
                }
            case let .monitor(id):
                if let session = monitors.sessions.first(where: { $0.id == id }) {
                    MonitorTrailingToolbar(session: session)
                }
            case let .desktop(id):
                if let session = desktops.sessions.first(where: { $0.id == id }) {
                    RemoteDesktopTrailingToolbar(session: session)
                }
            }
        }
    }

    struct ActiveRouteBackdropHost: View {
        @ObservedObject private var router = AppRouter.shared
        @AppSetting(AppSettings.animatesHome) private var animatesHome

        var body: some View {
            ZStack {
                if animatesHome, router.route == .home {
                    HomeBackdrop(isVisible: true)
                        .ignoresSafeArea()
                        .compositingGroup()
                        .transition(.opacity)
                }
            }
            .allowsHitTesting(false)
            .animation(.easeOut(duration: 0.18), value: router.route == .home)
        }
    }

    struct ActiveRouteChrome: View {
        let deckStore: ShellDeckStore
        @ObservedObject private var router = AppRouter.shared
        @ObservedObject private var terminals = TerminalManager.shared
        @ObservedObject private var transfers = FileTransferManager.shared
        @ObservedObject private var editors = EditorCenter.shared

        var body: some View {
            switch router.route {
            case .servers:
                ServersRouteChrome(model: deckStore.servers)
            case .identities:
                IdentitiesRouteChrome(model: deckStore.identities)
            case .portForward:
                PortForwardRouteChrome(model: deckStore.portForward)
            case let .terminal(id):
                if let context = terminals.sessionContexts.first(where: { $0.id == id }) {
                    TerminalRouteChrome(context: context, model: deckStore.terminal)
                }
            case let .transfer(id):
                if let context = transfers.transfers.first(where: { $0.id == id }) {
                    FileTransferRouteChrome(context: context, browser: deckStore.fileBrowser(for: context))
                }
            case let .editor(id):
                if let workspace = editors.workspaces.first(where: { $0.id == id }) {
                    EditorRouteChrome(workspace: workspace, model: deckStore.editorModel(for: id))
                }
            default:
                Color.clear
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            }
        }
    }

#endif
