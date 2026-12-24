//
//  LocalHostCard+macOS.swift
//  Rayon
//
//  The Mac that Rayon runs on, shown beside the servers as one of them: a
//  card on Home, a row above the list on Servers.
//

#if os(macOS)
    import RayonDesign
    import RayonModule
    import SwiftUI

    /// As high as a server's card; a click opens a terminal.
    struct LocalHostCard: View {
        var body: some View {
            LocalHostSurface { isOpen in
                VStack(alignment: .leading, spacing: 2) {
                    LocalHostName(isOpen: isOpen)
                    LocalHostAddress()
                    Spacer(minLength: 0)
                    HStack(spacing: RX.Space.s2) {
                        LocalHostSystem()
                        Spacer(minLength: 0)
                        NewLocalTerminalButton()
                            .padding(.trailing, -4)
                    }
                }
                .padding(.top, RX.Space.s3)
                .padding(.bottom, RX.Space.s2)
                .frame(height: ServerCard.height)
            }
        }
    }

    /// One line, over the list or the folders.
    struct LocalHostRow: View {
        var body: some View {
            LocalHostSurface { isOpen in
                HStack(spacing: RX.Space.s3) {
                    LocalHostName(isOpen: isOpen)
                        .fixedSize()
                    LocalHostAddress()
                    Spacer(minLength: 0)
                    LocalHostSystem()
                        .fixedSize()
                    NewLocalTerminalButton()
                }
                .frame(height: RX.tableRowHeight)
            }
        }
    }

    enum LocalHost {
        /// As ssh would write it.
        static var address: String { "\(NSUserName())@\(ProcessInfo.processInfo.localHostName)" }

        static func matches(search text: String) -> Bool {
            text.isEmpty || [String(localized: "This Mac"), address].contains { $0.localizedStandardContains(text) }
        }
    }

    private struct LocalHostSurface<Content: View>: View {
        /// Whether a terminal is open on it.
        @ViewBuilder let content: (_ isOpen: Bool) -> Content
        @ObservedObject private var terminals = TerminalManager.shared
        @State private var isHovered = false

        var body: some View {
            content(terminals.sessionContexts.contains { $0.owner == .local && !$0.closed })
                .padding(.horizontal, 14)
                .cardSurface(isHovered: isHovered)
                .onHover { isHovered = $0 }
                .onTapGesture { AppRouter.shared.openLocalTerminal() }
                .contextMenu {
                    Button("New Terminal", systemImage: ServerTool.terminal.systemImage) {
                        AppRouter.shared.openLocalTerminal(another: true)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isButton)
        }
    }

    private struct LocalHostName: View {
        let isOpen: Bool

        var body: some View {
            HStack(spacing: RX.Space.s2) {
                Image(systemName: "laptopcomputer")
                    .foregroundStyle(.rxAccent)
                    .accessibilityHidden(true)
                Text("This Mac")
                    .foregroundStyle(.rxInk)
                if isOpen {
                    StatusDot(.success, size: .small)
                        .help("A terminal is open")
                }
            }
            .font(.rxBodyStrong)
            .lineLimit(1)
        }
    }

    private struct LocalHostAddress: View {
        @AppSetting(AppSettings.serverRedaction) private var redaction

        var body: some View {
            RedactableText(LocalHost.address, redacted: redaction != .none)
                .font(.rxCode)
                .foregroundStyle(.rxInkSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private struct LocalHostSystem: View {
        var body: some View {
            let version = ProcessInfo.processInfo.operatingSystemVersion
            Text(verbatim: "macOS \(version.majorVersion).\(version.minorVersion)")
                .font(.rxHelp)
                .foregroundStyle(.rxInkTertiary)
        }
    }

    private struct NewLocalTerminalButton: View {
        var body: some View {
            Button { AppRouter.shared.openLocalTerminal(another: true) } label: {
                Label("New Terminal", systemImage: ServerTool.terminal.systemImage)
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.rxAccent)
                    .frame(width: 28, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(HoverIconButtonStyle())
            .help(.newLocalTerminal)
        }
    }
#endif
