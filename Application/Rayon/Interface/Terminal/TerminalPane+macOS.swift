//
//  TerminalPane+macOS.swift
//  Rayon
//
//  One terminal on the page, as a card. In a split each has a header, and
//  those the keyboard is not in are dimmed.
//

#if os(macOS)
    import RayonDesign
    import RayonModule
    import RayonTerminal
    import SwiftUI

    struct TerminalPane: View {
        @ObservedObject var context: TerminalContext
        /// The split it is in, or nil when it has the page to itself.
        let split: Split?
        let isFocused: Bool
        private var settings: TerminalSettings { .shared }
        @Environment(\.isPageVisible) private var isPageVisible
        @Environment(\.colorScheme) private var colorScheme
        @AppSetting(AppSettings.terminalFontSize) private var fontSize
        @AppSetting(AppSettings.inactivePaneOpacity) private var inactiveOpacity
        @AppSetting(AppSettings.serverRedaction) private var redaction

        struct Split {
            let orientation: TerminalManager.SplitOrientation
            let spansServers: Bool
            /// The last pane's header changes the layout of them all.
            let isLast: Bool
        }

        private var background: Color { settings.backgroundColor(dark: colorScheme == .dark) }
        private var foreground: Color { settings.foregroundColor(dark: colorScheme == .dark) }

        var body: some View {
            VStack(spacing: 0) {
                if let split {
                    header(split)
                    foreground.opacity(0.12).frame(height: 1)
                }
                terminal
            }
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                    .strokeBorder(Color.rxHairline, lineWidth: 1)
            )
        }

        private var takesKeyboard: Bool {
            isPageVisible && isFocused && AppRouter.shared.launcher == nil
        }

        private var terminal: some View {
            // onAppear inside the id: it must run again for each terminal shown here.
            context.termInterface
                .onTakeOver { context.setShown(isPageVisible, focus: takesKeyboard) }
                .onAppear {
                    context.termInterface.setTerminalFontSize(with: fontSize, preferConfigured: true)
                    context.setShown(isPageVisible, focus: takesKeyboard)
                }
                .id(context.id)
                // Toward the terminal's own background, as Ghostty dims its
                // splits: the window behind may be light.
                .overlay {
                    if split != nil, !isFocused {
                        background
                            .opacity(1 - inactiveOpacity)
                            .allowsHitTesting(false)
                    }
                }
                .simultaneousGesture(TapGesture().onEnded { show() })
                .overlay(alignment: .top) { TerminalConnectionBanner(target: context) }
        }

        private func header(_ split: Split) -> some View {
            // In a narrow pane the name stays readable: first the symbol goes,
            // then the buttons go into a menu.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: RX.Space.s1) {
                    Image(systemName: ServerTool.terminal.systemImage)
                        .font(.caption)
                        .padding(.trailing, 2)
                    name(split)
                    actions(split).labelStyle(HeaderButtonLabelStyle())
                }
                HStack(spacing: RX.Space.s1) {
                    name(split)
                    actions(split).labelStyle(HeaderButtonLabelStyle())
                }
                HStack(spacing: RX.Space.s1) {
                    name(split)
                    Menu { actions(split) } label: {
                        Label("More", systemImage: "ellipsis")
                            .labelStyle(HeaderButtonLabelStyle())
                    }
                    .menuStyle(.button)
                    .menuIndicator(.hidden)
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help("More")
                }
            }
            .foregroundStyle(foreground.opacity(isFocused ? 0.9 : 0.55))
            .padding(.leading, RX.Space.s3)
            .padding(.trailing, 6)
            .frame(height: 30)
            .contentShape(Rectangle())
            .onTapGesture { show() }
        }

        private func name(_ split: Split) -> some View {
            Text(title(namingServer: split.spansServers))
                .font(.subheadline)
                .lineLimit(1)
                .truncationMode(.middle)
                // As if each had the button only the last has, so that panes of
                // one width look alike.
                .frame(idealWidth: split.isLast ? 64 : 92, maxWidth: .infinity, alignment: .leading)
        }

        @ViewBuilder private func actions(_ split: Split) -> some View {
            if split.isLast {
                let next = split.orientation.next
                button("Lay Out as \(next.title)", systemImage: next.systemImage) {
                    TerminalManager.shared.setSplitOrientation(for: context.id, orientation: next)
                }
            }
            button("Show This Pane Only", systemImage: "arrow.up.left.and.arrow.down.right") {
                TerminalManager.shared.ungroupSession(context.id)
                show()
            }
            button("Close", systemImage: "xmark") { TerminalSessionActions.close(context) }
        }

        private func button(_ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) -> some View {
            Button {
                withAnimation(.rxMove, action)
            } label: {
                Label(title, systemImage: systemImage)
            }
            .buttonStyle(.plain)
            .help(title)
        }

        private struct HeaderButtonLabelStyle: LabelStyle {
            func makeBody(configuration: Configuration) -> some View {
                Label(configuration)
                    .labelStyle(.iconOnly)
                    .font(.caption.weight(.medium))
                    .frame(width: 24, height: 22)
                    .contentShape(Rectangle())
            }
        }

        /// Its title, with the server first when the split shows several.
        private func title(namingServer: Bool) -> String {
            let title = context.tabTitle
            guard namingServer, let host = context.hostName(shownBy: redaction), host != title else { return title }
            return "\(host) · \(title)"
        }

        private func show() {
            let route = Route.terminal(context.id)
            if AppRouter.shared.route != route { AppRouter.shared.route = route }
        }
    }

#endif
