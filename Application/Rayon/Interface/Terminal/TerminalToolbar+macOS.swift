//
//  TerminalToolbar+macOS.swift
//  Rayon
//
//  The one bar above a terminal: the server's load while its monitor is
//  open, its other tools, the splits, snippets, find, and the rest in ⋯.
//

#if os(macOS)
    import AppKit
    import MachineStatusView
    import RayonDesign
    import RayonModule
    import SwiftUI

    struct TerminalTrailingToolbar: View {
        @ObservedObject var context: TerminalContext
        let model: TerminalPageModel
        let showsLoad: Bool
        @ObservedObject private var monitors = MonitorCenter.shared
        @AppSetting(AppSettings.shortcuts) private var shortcuts

        /// The server's tools that open beside its terminals.
        private var tools: [ServerTool] {
            guard context.remoteType == .machine, let summary = ActiveSessionDirectory.machineSummary(for: context.machine.id) else { return [] }
            return ServerTool.available(for: summary).filter { [.files, .monitor, .desktop].contains($0) }
        }

        var body: some View {
            HStack(spacing: 6) {
                if showsLoad, context.phase == .running, context.remoteType == .machine, let session = monitors.session(for: context.machine.id) {
                    ServerLoad(session: session)
                        .padding(.trailing, RX.Space.s1)
                }
                if !tools.isEmpty {
                    ToolbarActionGroup(items: tools.map { tool in
                        ToolbarGroupItem(tool.title, systemImage: tool.systemImage, help: tool.help(for: context.machine)) {
                            tool.show(context.machine.id)
                        }
                    })
                }
                ToolbarActionGroup(items: [
                    ToolbarGroupItem(.splitRight, in: shortcuts, systemImage: "rectangle.split.2x1") {
                        TerminalPage.split(context, .horizontal)
                    },
                    ToolbarGroupItem(.splitDown, in: shortcuts, systemImage: "rectangle.split.1x2") {
                        TerminalPage.split(context, .vertical)
                    },
                ])
                ToolbarActionGroup(items: [
                    ToolbarGroupItem("Snippets", systemImage: "chevron.left.forwardslash.chevron.right") {
                        model.toggleSnippets()
                    },
                    ToolbarGroupItem(.findInTerminal, in: shortcuts, systemImage: "magnifyingglass") {
                        model.toggleFind()
                    },
                ])
                TerminalMoreMenu(context: context, model: model)
            }
        }
    }

    /// CPU, memory and what comes in, while the server's monitor is open.
    private struct ServerLoad: View {
        @ObservedObject var session: MonitorSession

        var body: some View {
            if session.status.hasData {
                HStack(spacing: RX.Space.s3) {
                    figure(processor(Double(session.status.processor.summary.sumUsed)), widest: [processor(100)])
                    figure(memory(session.status.memoryUsedPercent), widest: [memory(100)])
                    figure(received(session.status.totalReceivePerSecond), widest: [received(888), received(888_800_000)])
                }
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.rxInkSecondary)
                .lineLimit(1)
                .fixedSize()
            }
        }

        private func processor(_ percent: Double) -> Text { Text("CPU \(RXFormat.percent(percent))%") }
        private func memory(_ percent: Double) -> Text { Text("Mem \(RXFormat.percent(percent))%") }
        private func received(_ bytesPerSecond: Int) -> Text { Text(verbatim: "↓ " + RXFormat.rateString(Double(bytesPerSecond))) }

        /// Takes the room of the widest it can be: the toolbar is laid out
        /// again a moment after a figure grows, and cut until then.
        private func figure(_ text: Text, widest: [Text]) -> some View {
            ZStack(alignment: .leading) {
                ForEach(widest.indices, id: \.self) { widest[$0].hidden() }
                text
            }
        }
    }

    private struct TerminalMoreMenu: View {
        @ObservedObject var context: TerminalContext
        let model: TerminalPageModel
        @AppSetting(AppSettings.terminalFontSize) private var fontSize

        private struct Command: Identifiable {
            let title: LocalizedStringResource
            var isEnabled = true
            let run: () -> Void

            var id: String { title.key }
        }

        /// Between dividers.
        private var commands: [[Command]] {
            [
                [
                    Command(title: "Larger Text", isEnabled: fontSize < 30) { TerminalRouteChrome.setFontSize(fontSize + 1, for: context) },
                    Command(title: "Smaller Text", isEnabled: fontSize > 4) { TerminalRouteChrome.setFontSize(fontSize - 1, for: context) },
                    Command(title: "Actual Size", isEnabled: fontSize != AppSettings.terminalFontSize.defaultValue) {
                        TerminalRouteChrome.setFontSize(AppSettings.terminalFontSize.defaultValue, for: context)
                    },
                ],
                [
                    Command(title: "New Terminal") { AppRouter.shared.newTerminal() },
                    Command(title: "Split with Server…") { TerminalPage.splitWithServer(context: context) },
                ],
                [
                    Command(title: "Rename…") { model.renaming = context.id },
                    Command(title: "Copy SSH Command", isEnabled: sshCommand != nil) { if let sshCommand { Pasteboard.copy(sshCommand) } },
                    Command(title: "Reconnect", isEnabled: context.closed) { context.reconnect() },
                ],
                [
                    Command(title: "Close Terminal") { TerminalSessionActions.close(context) },
                ],
            ]
        }

        private var sshCommand: String? {
            switch context.remoteType {
            case .machine: context.machine.isUURemoteDevice ? nil : context.machine.getCommand()
            case .command: context.command?.command
            case .local: nil
            }
        }

        var body: some View {
            Menu {
                ForEach(Array(commands.enumerated()), id: \.offset) { _, group in
                    Section {
                        ForEach(group) { command in
                            Button(command.title, action: command.run)
                                .disabled(!command.isEnabled)
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.rxInk)
                    .frame(width: 26, height: 28)
            }
            .menuIndicator(.hidden)
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
            .padding(.horizontal, 3)
            .frame(height: 30)
            .modifier(ToolbarGroupChrome())
            .help("More")
            .accessibilityLabel("More")
            .toolbarOverflowMenu(String(localized: "More"), systemImage: "ellipsis") {
                commands.map { group in
                    group.map { NSMenuItem(verbatim: String(localized: $0.title), isEnabled: $0.isEnabled, run: $0.run) }
                }.joined(separator: [NSMenuItem.separator()]).map { $0 }
            }
        }
    }

#endif
