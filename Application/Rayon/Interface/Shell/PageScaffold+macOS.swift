//
//  PageScaffold+macOS.swift
//  Rayon
//

#if os(macOS)
    import AppKit
    import RayonDesign
    import RayonModule
    import SwiftUI

    @MainActor
    final class DeferredMountGate {
        private var workItem: DispatchWorkItem?

        func schedule(_ action: @escaping @MainActor () -> Void) {
            workItem?.cancel()
            let item = DispatchWorkItem {
                MainActor.assumeIsolated {
                    action()
                }
            }
            workItem = item
            DispatchQueue.main.async(execute: item)
        }

        func cancel() {
            workItem?.cancel()
            workItem = nil
        }
    }

    struct PageScaffold<Leading: View, Trailing: View, Header: View, Content: View>: View {
        let scrolls: Bool
        let defersContent: Bool
        let search: Binding<String>?
        let searchPrompt: LocalizedStringResource
        let primary: ToolbarAction?
        let leading: Leading
        let trailing: Trailing
        let header: Header
        let content: () -> Content

        @State private var isContentReady = false
        @State private var mountGate = DeferredMountGate()

        init(
            scrolls: Bool = true,
            defersContent: Bool = (Header.self != EmptyView.self),
            search: Binding<String>? = nil,
            searchPrompt: LocalizedStringResource = "Search",
            primary: ToolbarAction? = nil,
            @ViewBuilder leading: () -> Leading,
            @ViewBuilder trailing: () -> Trailing,
            @ViewBuilder header: () -> Header,
            @ViewBuilder content: @escaping () -> Content
        ) {
            self.scrolls = scrolls
            self.defersContent = defersContent
            self.search = search
            self.searchPrompt = searchPrompt
            self.primary = primary
            self.leading = leading()
            self.trailing = trailing()
            self.header = header()
            self.content = content
        }

        @ViewBuilder private var bodyContent: some View {
            if !defersContent || isContentReady {
                content()
            } else {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }

        var body: some View {
            Group {
                if scrolls {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            header
                            bodyContent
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
                        bodyContent
                            .padding(.top, Header.self == EmptyView.self ? 0 : RX.Space.s6)
                            .frame(maxHeight: .infinity, alignment: .top)
                    }
                    .padding(.horizontal, RX.Space.s6)
                    .padding(.top, RX.Space.s3)
                    .padding(.bottom, RX.Space.s6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .modifier(PageToolbar(leading: leading, trailing: trailing, primary: primary))
            .modifier(OptionalSearch(text: search, prompt: searchPrompt))
            .onAppear {
                if defersContent, !isContentReady {
                    mountGate.schedule { isContentReady = true }
                }
            }
            .onDisappear {
                mountGate.cancel()
            }
        }
    }

    extension PageScaffold where Header == EmptyView {
        init(
            scrolls: Bool = true,
            search: Binding<String>? = nil,
            searchPrompt: LocalizedStringResource = "Search",
            primary: ToolbarAction? = nil,
            @ViewBuilder leading: () -> Leading,
            @ViewBuilder trailing: () -> Trailing,
            @ViewBuilder content: @escaping () -> Content
        ) {
            self.init(
                scrolls: scrolls,
                defersContent: false,
                search: search,
                searchPrompt: searchPrompt,
                primary: primary,
                leading: leading,
                trailing: trailing,
                header: { EmptyView() },
                content: content
            )
        }
    }

    extension View {
        func pageToolbar<Leading: View, Trailing: View>(
            primary: ToolbarAction? = nil,
            @ViewBuilder leading: () -> Leading,
            @ViewBuilder trailing: () -> Trailing
        ) -> some View {
            modifier(PageToolbar(leading: leading(), trailing: trailing(), primary: primary))
        }
    }

    private struct PageToolbar<Leading: View, Trailing: View>: ViewModifier {
        let leading: Leading
        let trailing: Trailing
        let primary: ToolbarAction?
        @Environment(\.serverToolSwitch) private var toolSwitch

        func body(content: Content) -> some View {
            if #available(macOS 26.0, *) {
                content.toolbar {
                    if Leading.self != EmptyView.self {
                        ToolbarItemGroup(placement: .navigation) { leading }
                    }
                    if let toolSwitch {
                        ToolbarItem(placement: .principal) {
                            ServerToolSwitcher(machine: toolSwitch.machine, current: toolSwitch.current)
                        }
                    } else {
                        ToolbarSpacer(.flexible)
                    }
                    if Trailing.self != EmptyView.self {
                        ToolbarItemGroup(placement: .automatic) { trailing }
                    }
                    if Trailing.self != EmptyView.self, primary != nil {
                        ToolbarSpacer(.fixed)
                    }
                    if let primary {
                        ToolbarItem(placement: .primaryAction) {
                            primary
                        }
                    }
                }
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            } else {
                content.toolbar {
                    if Leading.self != EmptyView.self {
                        ToolbarItemGroup(placement: .navigation) { leading }
                    }
                    if let toolSwitch {
                        ToolbarItem(placement: .principal) {
                            ServerToolSwitcher(machine: toolSwitch.machine, current: toolSwitch.current)
                        }
                    } else {
                        ToolbarItem(placement: .principal) {
                            Spacer()
                        }
                    }
                    if Trailing.self != EmptyView.self {
                        ToolbarItemGroup(placement: .automatic) { trailing }
                    }
                    if let primary {
                        ToolbarItem(placement: .primaryAction) {
                            primary
                        }
                    }
                }
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            }
        }
    }

    private struct OptionalSearch: ViewModifier {
        let text: Binding<String>?
        let prompt: LocalizedStringResource

        func body(content: Content) -> some View {
            if let text {
                content.searchable(text: text, placement: .toolbar, prompt: Text(prompt))
            } else {
                content
            }
        }
    }

    struct ToolbarAction: View {
        let title: LocalizedStringResource
        let systemImage: String
        var primary = false
        var isEnabled = true
        let action: () -> Void

        init(_ title: LocalizedStringResource, systemImage: String, primary: Bool = false, isEnabled: Bool = true, action: @escaping () -> Void) {
            self.title = title
            self.systemImage = systemImage
            self.primary = primary
            self.isEnabled = isEnabled
            self.action = action
        }

        var body: some View {
            if primary {
                Button(action: action) {
                    Label(title, systemImage: systemImage)
                }
                .rxPrimaryAction()
                .disabled(!isEnabled)
                .help(title)
            } else {
                Button(action: action) {
                    Label(title, systemImage: systemImage)
                }
                .disabled(!isEnabled)
                .help(title)
            }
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

    private struct TableCornerCleaner: NSViewRepresentable {
        final class ProbeView: NSView {
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                DispatchQueue.main.async { [weak self] in
                    guard let root = self?.window?.contentView else { return }
                    Self.clearCorners(in: root)
                }
            }

            private static func clearCorners(in view: NSView) {
                if let table = view as? NSTableView, table.headerView != nil {
                    table.cornerView = nil
                    if table.columnAutoresizingStyle != .uniformColumnAutoresizingStyle {
                        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
                        if let clipWidth = table.enclosingScrollView?.contentSize.width, clipWidth > 0, table.bounds.width > clipWidth {
                            table.sizeToFit()
                        }
                    }
                }
                for subview in view.subviews {
                    clearCorners(in: subview)
                }
            }
        }

        func makeNSView(context _: Context) -> ProbeView { ProbeView() }
        func updateNSView(_: ProbeView, context _: Context) {}
    }

#endif
