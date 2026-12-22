//
//  PageScaffold+macOS.swift
//  Rayon
//

#if os(macOS)
    import AppKit
    import RayonDesign
    import RayonModule
    import SwiftUI

    extension EnvironmentValues {
        /// Whether a keep-alive hosted page is currently on screen in the main window.
        /// Hidden pages pause background animations, terminal display links, and store
        /// subscriptions while retaining their warm AppKit view hierarchies.
        @Entry var isPageVisible = true
    }

    /// Holds the last rendered data snapshot of a keep-alive page so hidden pages
    /// return cached data without subscribing to `@Observable` store mutations.
    @MainActor
    final class PageSnapshotBox<Value> {
        private var value: Value?

        /// A fresh snapshot while `isVisible`, or the first time; the last one otherwise.
        func snapshot(isVisible: Bool, _ make: () -> Value) -> Value {
            if !isVisible, let value { return value }
            let fresh = make()
            value = fresh
            return fresh
        }
    }

    /// Computes exact flexible column counts from measured container width so card
    /// grids never mount at provisional widths or reflow columns after appearing.
    enum DeterministicGrid {
        static func columns(
            for availableWidth: CGFloat,
            minimum: CGFloat,
            maximum: CGFloat = .infinity,
            spacing: CGFloat,
            alignment: Alignment = .top
        ) -> [GridItem] {
            let count = max(1, Int((availableWidth + spacing) / (minimum + spacing)))
            return Array(
                repeating: GridItem(.flexible(minimum: 0, maximum: maximum), spacing: spacing, alignment: alignment),
                count: count
            )
        }
    }

    /// The scrollable or fixed content layout of a macOS page, hosted inside
    /// `KeepAliveDeck` while the active route's toolbar lives on the outer split detail.
    struct PageCanvas<Header: View, Content: View>: View {
        let scrolls: Bool
        let header: Header
        let content: Content

        init(
            scrolls: Bool = true,
            @ViewBuilder header: () -> Header,
            @ViewBuilder content: () -> Content
        ) {
            self.scrolls = scrolls
            self.header = header()
            self.content = content()
        }

        var body: some View {
            if scrolls {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        header
                        content
                            .padding(.top, Header.self == EmptyView.self ? 0 : RX.Space.s6)
                    }
                    .padding(.horizontal, RX.Space.s6)
                    .padding(.top, RX.Space.s3)
                    .padding(.bottom, RX.Space.s6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollContentBackground(.hidden)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    content
                        .padding(.top, Header.self == EmptyView.self ? 0 : RX.Space.s6)
                        .frame(maxHeight: .infinity, alignment: .top)
                }
                .padding(.horizontal, RX.Space.s6)
                .padding(.top, RX.Space.s3)
                .padding(.bottom, RX.Space.s6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    extension PageCanvas where Header == EmptyView {
        init(
            scrolls: Bool = true,
            @ViewBuilder content: () -> Content
        ) {
            self.init(scrolls: scrolls, header: { EmptyView() }, content: content)
        }
    }

    extension View {
        @ViewBuilder
        func rxToolbarButton() -> some View {
            if #available(macOS 26.0, *) {
                buttonStyle(.glass).tint(nil)
            } else {
                buttonStyle(.bordered).tint(nil)
            }
        }
    }

    struct ToolbarOverflowSubmenuEntry {
        let title: String
        let isSeparator: Bool
        let isEnabled: Bool
        let state: NSControl.StateValue
        let invoke: () -> Void

        static func item(
            _ title: LocalizedStringResource,
            isEnabled: Bool = true,
            isSelected: Bool = false,
            invoke: @escaping () -> Void
        ) -> Self {
            Self(
                title: String(localized: title),
                isSeparator: false,
                isEnabled: isEnabled,
                state: isSelected ? .on : .off,
                invoke: invoke
            )
        }
    }

    /// Zero-hit-test AppKit marker behind SwiftUI toolbar controls so
    /// `ToolbarOverflowMenuController` discovers every item with its live title,
    /// symbol, enabled state, and action even when `NSHostingView`'s lazy AX tree
    /// is unpopulated or `NSToolbar` detaches an overflowed item from its window.
    @MainActor
    final class ToolbarOverflowItemView: NSView {
        var itemTitle = ""
        var itemSystemImage: String?
        var itemEnabled = true
        var itemState: NSControl.StateValue = .off
        var itemSubmenuBuilder: (() -> [ToolbarOverflowSubmenuEntry])?
        var itemAction: (() -> Void)?

        override func hitTest(_: NSPoint) -> NSView? { nil }
        override func isAccessibilityElement() -> Bool { false }
    }

    struct ToolbarOverflowItemAnchor: NSViewRepresentable {
        let title: String
        var systemImage: String? = nil
        var isEnabled = true
        var state: NSControl.StateValue = .off
        var submenuBuilder: (() -> [ToolbarOverflowSubmenuEntry])? = nil
        var action: (() -> Void)? = nil

        func makeNSView(context _: Context) -> ToolbarOverflowItemView {
            let view = ToolbarOverflowItemView()
            apply(to: view)
            return view
        }

        func updateNSView(_ nsView: ToolbarOverflowItemView, context _: Context) {
            apply(to: nsView)
        }

        private func apply(to view: ToolbarOverflowItemView) {
            view.itemTitle = title
            view.itemSystemImage = systemImage
            view.itemEnabled = isEnabled
            view.itemState = state
            view.itemSubmenuBuilder = submenuBuilder
            view.itemAction = action
        }
    }

    struct ToolbarAction: View {
        let title: LocalizedStringResource
        let systemImage: String
        var primary = false
        var isEnabled = true
        var help: LocalizedStringResource?
        let action: () -> Void

        init(
            _ title: LocalizedStringResource,
            systemImage: String,
            primary: Bool = false,
            isEnabled: Bool = true,
            help: LocalizedStringResource? = nil,
            action: @escaping () -> Void
        ) {
            self.title = title
            self.systemImage = systemImage
            self.primary = primary
            self.isEnabled = isEnabled
            self.help = help
            self.action = action
        }

        var body: some View {
            let localizedTitle = String(localized: title)
            if primary {
                Button(action: action) {
                    Label(title, systemImage: systemImage)
                        .labelStyle(.iconOnly)
                }
                .rxPrimaryAction()
                .disabled(!isEnabled)
                .help(help ?? title)
                .accessibilityLabel(title)
                .background(
                    ToolbarOverflowItemAnchor(
                        title: localizedTitle,
                        systemImage: systemImage,
                        isEnabled: isEnabled,
                        action: action
                    )
                )
            } else {
                Button(action: action) {
                    Label(title, systemImage: systemImage)
                        .labelStyle(.iconOnly)
                }
                .rxToolbarButton()
                .disabled(!isEnabled)
                .help(help ?? title)
                .accessibilityLabel(title)
                .background(
                    ToolbarOverflowItemAnchor(
                        title: localizedTitle,
                        systemImage: systemImage,
                        isEnabled: isEnabled,
                        action: action
                    )
                )
            }
        }
    }

    /// Descriptor for one icon segment inside `ToolbarActionGroup`.
    struct ToolbarGroupItem {
        let title: String
        let systemImage: String
        var isEnabled: Bool
        let help: String
        let action: () -> Void

        init(
            _ title: LocalizedStringResource,
            systemImage: String,
            isEnabled: Bool = true,
            help: LocalizedStringResource? = nil,
            action: @escaping () -> Void
        ) {
            let localizedTitle = String(localized: title)
            self.title = localizedTitle
            self.systemImage = systemImage
            self.isEnabled = isEnabled
            self.help = help.map { String(localized: $0) } ?? localizedTitle
            self.action = action
        }
    }

    /// Compact Liquid Glass capsule group for related icon-only toolbar actions so
    /// multi-button session toolbars fit 940 pt windows without `NSToolbar` overflow,
    /// while exposing each button individually to Accessibility and overflow menus.
    struct ToolbarActionGroup: View {
        var itemWidth: CGFloat = 26
        let items: [ToolbarGroupItem]

        var body: some View {
            HStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    if index > 0 {
                        Divider()
                            .frame(height: 14)
                            .opacity(0.45)
                    }
                    Button(action: item.action) {
                        Image(systemName: item.systemImage)
                            .font(.system(size: 13, weight: .medium))
                            .frame(width: itemWidth, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.rxInk)
                    .disabled(!item.isEnabled)
                    .help(item.help)
                    .accessibilityLabel(item.title)
                    .background(
                        ToolbarOverflowItemAnchor(
                            title: item.title,
                            systemImage: item.systemImage,
                            isEnabled: item.isEnabled,
                            action: item.action
                        )
                    )
                }
            }
            .padding(.horizontal, 3)
            .frame(height: 30)
            .modifier(ToolbarGroupChrome())
        }
    }

    struct ToolbarGroupChrome: ViewModifier {
        func body(content: Content) -> some View {
            if #available(macOS 26.0, *) {
                content.glassEffect(.regular, in: .capsule)
            } else {
                content
                    .background(Capsule(style: .continuous).fill(Color.rxSurface))
                    .overlay(Capsule(style: .continuous).strokeBorder(Color.rxHairline, lineWidth: 0.75))
            }
        }
    }

    /// Persistent inline toolbar search capsule that swaps bindings in < 0.2 ms
    /// without inserting or removing an `NSSearchToolbarItem` on route changes.
    struct ToolbarSearchField: View {
        @Binding var text: String
        let prompt: LocalizedStringResource

        var body: some View {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.callout)
                    .foregroundStyle(.rxInkSecondary)
                    .accessibilityHidden(true)
                TextField(String(localized: prompt), text: $text, prompt: Text(prompt))
                    .textFieldStyle(.plain)
                    .font(.callout)
                if !text.isEmpty {
                    Button {
                        text = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.rxInkSecondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear")
                }
            }
            .padding(.horizontal, 10)
            .frame(width: 168, height: 28)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.rxSurface)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.rxHairline, lineWidth: 0.75)
            )
        }
    }

    extension View {
        /// Wraps a macOS `Table` in semi-transparent layered card chrome and clears
        /// AppKit's opaque `NSTableView.cornerView` above the vertical scroller.
        func rxTableCard() -> some View {
            scrollContentBackground(.hidden)
                .background(TableCornerCleaner())
                .rxCardChrome(radius: RX.Radius.lg)
        }
    }

    struct TableCornerCleaner: NSViewRepresentable {
        @MainActor
        static func clean(in view: NSView) {
            var unused = Set<ObjectIdentifier>()
            clean(in: view, observedClips: &unused, observer: nil)
        }

        @MainActor
        private static func clean(in view: NSView, observedClips: inout Set<ObjectIdentifier>, observer: ProbeView?) {
            if let table = view as? NSTableView, table.headerView != nil {
                table.cornerView = nil
                if table.columnAutoresizingStyle != .uniformColumnAutoresizingStyle {
                    table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
                }
                if let clipView = table.enclosingScrollView?.contentView {
                    if let observer {
                        let clipID = ObjectIdentifier(clipView)
                        if observedClips.insert(clipID).inserted {
                            clipView.postsFrameChangedNotifications = true
                            NotificationCenter.default.addObserver(
                                observer,
                                selector: #selector(ProbeView.clipViewFrameDidChange(_:)),
                                name: NSView.frameDidChangeNotification,
                                object: clipView
                            )
                        }
                    }
                    let clipWidth = clipView.bounds.width
                    if clipWidth > 0, table.bounds.width > clipWidth {
                        table.sizeToFit()
                    }
                }
            }
            for subview in view.subviews {
                clean(in: subview, observedClips: &observedClips, observer: observer)
            }
        }

        final class ProbeView: NSView {
            private var observedClips = Set<ObjectIdentifier>()

            deinit {
                NotificationCenter.default.removeObserver(self)
            }

            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                DispatchQueue.main.async { [weak self] in
                    self?.scanTables()
                }
            }

            @MainActor
            @objc func clipViewFrameDidChange(_ notification: Notification) {
                guard let clipView = notification.object as? NSClipView,
                      let table = clipView.documentView as? NSTableView,
                      table.headerView != nil
                else { return }
                let clipWidth = clipView.bounds.width
                if clipWidth > 0, table.bounds.width > clipWidth {
                    table.sizeToFit()
                }
            }

            @MainActor
            private func scanTables() {
                var root: NSView = self
                while let parent = root.superview, !(parent is NSSplitView) {
                    root = parent
                }
                TableCornerCleaner.clean(in: root, observedClips: &observedClips, observer: self)
            }
        }

        func makeNSView(context _: Context) -> ProbeView { ProbeView() }
        func updateNSView(_: ProbeView, context _: Context) {}
    }

#endif
