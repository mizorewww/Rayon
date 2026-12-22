//
//  ToolbarSlot+macOS.swift
//  Rayon
//
//  The two toolbar slots, which stay in the toolbar while the pages change:
//  each keeps the controls of the pages visited, shows the current page's and
//  tells NSToolbar their size.
//

#if os(macOS)
    import AppKit
    import Combine
    import MachineStatusView
    import RayonModule
    import SwiftUI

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
        private let overflowMenu = ToolbarOverflowMenu()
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

        private var activeHostingView: NSView? {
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
            onNextRunLoopTurn { [weak self] in
                guard let self else { return }
                self.isMetadataReassertScheduled = false
                self.applyToolbarItemMetadata()
            }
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
            let menuItem = overflowMenu.menuItem(for: activeHostingView, title: label)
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
            onNextRunLoopTurn { [weak self] in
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

        private func enqueuePrune() {
            onNextRunLoopTurn { [weak self] in
                self?.pruneClosedSessions(activeKeys: DeckKey.activeSessionKeys())
            }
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
            onNextRunLoopTurn { [weak self] in
                guard let self else { return }
                self.isSizeRefreshScheduled = false
                self.refreshActiveSize()
            }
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
            onNextRunLoopTurn { [weak self] in
                guard let self else { return }
                self.isToolbarSyncScheduled = false
                self.syncToolbarState(route: nil)
            }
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

#endif
