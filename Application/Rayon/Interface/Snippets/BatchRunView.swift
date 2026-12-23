//
//  BatchRunView.swift
//  Rayon
//
//  Unified cross-platform batch snippet execution sheet: per-server state and
//  elapsed duration beside (macOS & iPad) or above (iPhone) the live Ghostty
//  terminal output, overall progress bar, Stop and Done.
//

import Combine
import RayonDesign
import RayonModule
import RayonTerminal
import SwiftUI

struct BatchRunView: View {
    let snippet: RDSnippet
    let machines: [RDMachine.ID]
    var close: (() -> Void)?

    @StateObject private var context: BatchSnippetExecContext
    @State private var selection: RDMachine.ID?
    @AppSetting(AppSettings.serverRedaction) private var redaction
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    #if os(iOS)
        @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    init(snippet: RDSnippet, machines: [RDMachine.ID], close: (() -> Void)? = nil) {
        self.snippet = snippet
        self.machines = machines
        self.close = close
        _context = StateObject(wrappedValue: BatchSnippetExecContext(snippet: snippet, machines: machines))
        _selection = State(initialValue: machines.first)
    }

    private var completedCount: Int { context.completedCount }
    private var finished: Bool { context.isFinished }

    private var stacksVertically: Bool {
        #if os(iOS)
            horizontalSizeClass == .compact
        #else
            false
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: RX.Space.s3) {
            if stacksVertically {
                serverList
                    .frame(maxHeight: 180)
                output
            } else {
                HStack(alignment: .top, spacing: RX.Space.s3) {
                    serverList
                        .frame(width: 220)
                    output
                }
            }
            HStack(spacing: RX.Space.s3) {
                RXProgressBar(machines.isEmpty ? 1 : Double(completedCount) / Double(machines.count))
                Text("\(completedCount) of \(machines.count) finished")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
        }
        #if os(iOS)
        .padding(RX.Space.s4)
        #endif
        .toolbar {
            if !finished {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Stop") { context.stopAll() }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done", action: confirmDone)
            }
        }
        .modalSheet("Run \(snippet.name)", width: 780, height: 460)
        .onAppear { context.start() }
    }

    private func finishClose() {
        if let close { close() } else { dismiss() }
    }

    private func confirmDone() {
        if finished {
            finishClose()
            return
        }
        Indicator.confirm(
            message: "Stop running \(snippet.name)?",
            confirmTitle: "Stop and Close",
            destructive: true,
            skippable: true
        ) { confirmed in
            guard confirmed else { return }
            context.stopAll()
            finishClose()
        }
    }

    private var serverList: some View {
        List(machines, id: \.self, selection: $selection) { machine in
            let state = context.state(for: machine)
            HStack(spacing: RX.Space.s2) {
                stateIcon(state)
                    .frame(width: 18)
                RedactableText(context.names[machine] ?? String(localized: "Unknown server"), redacted: redaction == .all)
                    .font(.rxBody)
                    .lineLimit(1)
                Spacer()
                duration(state)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .tag(RDMachine.ID?.some(machine))
            .contextMenu {
                if !state.isFinished {
                    Button(role: .destructive) {
                        context.stop(machine: machine)
                    } label: {
                        Label("Stop", systemImage: "stop.circle")
                    }
                    .destructiveIcon()
                }
            }
        }
        .scrollContentBackground(.hidden)
        .rxCardChrome(radius: RX.Radius.lg)
    }

    @ViewBuilder
    private func stateIcon(_ state: BatchSnippetExecContext.MachineState) -> some View {
        switch state {
        case .waiting:
            Image(systemName: "clock")
                .foregroundStyle(.tertiary)
                .accessibilityLabel("Waiting")
        case .running:
            ProgressView().controlSize(.small)
        case .done:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.rxSuccess)
                .accessibilityLabel("Done")
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.rxDanger)
                .accessibilityLabel("Failed")
        case .notRun:
            Image(systemName: "minus.circle")
                .foregroundStyle(.secondary)
                .accessibilityLabel("Not run")
        }
    }

    @ViewBuilder
    private func duration(_ state: BatchSnippetExecContext.MachineState) -> some View {
        switch state {
        case .waiting, .notRun:
            EmptyView()
        case let .running(since):
            TimelineView(.periodic(from: since, by: 0.1)) { timeline in
                Text(Self.seconds(timeline.date.timeIntervalSince(since)))
            }
        case let .done(duration), let .failed(duration):
            Text(Self.seconds(duration))
        }
    }

    private static func seconds(_ seconds: TimeInterval) -> String {
        Duration.seconds(max(0, seconds))
            .formatted(.units(allowed: [.seconds], width: .abbreviated, fractionalPart: .show(length: 1)))
    }

    @ViewBuilder private var output: some View {
        ZStack {
            if let selection {
                BatchOutputView(machine: selection)
                    .id(selection)
            }
        }
        .padding(RX.Space.s2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: RX.Radius.md, style: .continuous)
                .fill(TerminalSettings.shared.backgroundColor(dark: colorScheme == .dark))
        )
        .environmentObject(context)
    }
}

private struct BatchOutputView: View {
    let machine: RDMachine.ID
    @EnvironmentObject var context: BatchSnippetExecContext

    @State private var terminalId = UUID()
    @State private var terminalView: RayonTerminalView = {
        let view = RayonTerminalView()
        view.setTerminalFontSize(with: AppSettings.terminalFontSize.value)
        return view
    }()

    private func flushPending() {
        let incoming = context.requestBufferData(for: terminalId, machine: machine)
        if !incoming.isEmpty {
            terminalView.write(incoming)
        }
    }

    var body: some View {
        terminalView
            .task {
                for await _ in context.outputChanges(for: machine).values {
                    flushPending()
                }
            }
    }
}
