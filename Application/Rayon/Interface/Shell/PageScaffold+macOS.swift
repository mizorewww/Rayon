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
        var value: Value?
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
            if primary {
                Button(action: action) {
                    Label(title, systemImage: systemImage)
                        .labelStyle(.iconOnly)
                }
                .rxPrimaryAction()
                .disabled(!isEnabled)
                .help(help ?? title)
                .accessibilityLabel(title)
            } else {
                Button(action: action) {
                    Label(title, systemImage: systemImage)
                        .labelStyle(.iconOnly)
                }
                .rxToolbarButton()
                .disabled(!isEnabled)
                .help(help ?? title)
                .accessibilityLabel(title)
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
                clean(in: subview)
            }
        }

        final class ProbeView: NSView {
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    var root: NSView = self
                    while let parent = root.superview, !(parent is NSSplitView) {
                        root = parent
                    }
                    TableCornerCleaner.clean(in: root)
                }
            }
        }

        func makeNSView(context _: Context) -> ProbeView { ProbeView() }
        func updateNSView(_: ProbeView, context _: Context) {}
    }

#endif
