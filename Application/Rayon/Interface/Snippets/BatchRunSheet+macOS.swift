//
//  BatchRunSheet+macOS.swift
//  Rayon
//
//  Running one snippet on several servers: per-server state and time on the left
//  (Done `success`, Running `accent`, Failed `danger`), that server's output on the
//  right, overall progress, Stop and Done.
//

#if os(macOS)
    import Combine
    import RayonDesign
    import RayonModule
    import RayonTerminal
    import SwiftUI

    struct BatchRunSheet: View {
        let snippet: RDSnippet
        let machines: [RDMachine.ID]
        let close: () -> Void

        @StateObject private var context: BatchSnippetExecContext
        @State private var selection: RDMachine.ID?

        init(snippet: RDSnippet, machines: [RDMachine.ID], close: @escaping () -> Void) {
            self.snippet = snippet
            self.machines = machines
            self.close = close
            _context = StateObject(wrappedValue: BatchSnippetExecContext(snippet: snippet, machines: machines))
            _selection = State(initialValue: machines.first)
        }

        var completedCount: Int { context.completedCount }
        var finished: Bool { completedCount >= machines.count }

        var body: some View {
            VStack(alignment: .leading, spacing: RX.Space.s3) {
                HStack(alignment: .top, spacing: RX.Space.s3) {
                    serverList
                        .frame(width: 220)
                    output
                }
                HStack(spacing: RX.Space.s3) {
                    RXProgressBar(machines.isEmpty ? 1 : Double(completedCount) / Double(machines.count))
                    Text("\(completedCount) of \(machines.count) finished")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
            .toolbar {
                if !finished {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Stop") { context.stopAll() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        if finished {
                            close()
                        } else {
                            Indicator.confirm(
                                message: "Stop running \(snippet.name)?",
                                confirmTitle: "Stop and Close",
                                destructive: true,
                                skippable: true
                            ) { confirmed in
                                guard confirmed else { return }
                                context.stopAll()
                                close()
                            }
                        }
                    }
                }
            }
            .modalSheet("Run \(snippet.name)", width: 780, height: 460)
            .onAppear { context.start() }
        }

        var serverList: some View {
            List(machines, id: \.self, selection: $selection) { machine in
                let state = context.state(for: machine)
                HStack(spacing: RX.Space.s2) {
                    stateIcon(state)
                    Text(context.names[machine] ?? String(localized: "Unknown server"))
                        .font(.rxBody)
                        .lineLimit(1)
                    Spacer()
                    duration(state)
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .tag(RDMachine.ID?.some(machine))
            }
            .clipShape(RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                    .strokeBorder(Color.rxHairline, lineWidth: 1)
            )
        }

        @ViewBuilder
        func stateIcon(_ state: BatchSnippetExecContext.MachineState) -> some View {
            switch state {
            case .waiting:
                Image(systemName: "clock")
                    .foregroundStyle(.tertiary)
                    .accessibilityLabel("Waiting")
            case .running:
                ProgressView().controlSize(.mini)
            case .done:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.rxSuccess)
                    .accessibilityLabel("Done")
            case .failed:
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.rxDanger)
                    .accessibilityLabel("Failed")
            }
        }

        @ViewBuilder
        func duration(_ state: BatchSnippetExecContext.MachineState) -> some View {
            switch state {
            case .waiting:
                EmptyView()
            case let .running(since):
                TimelineView(.periodic(from: since, by: 0.1)) { timeline in
                    Text(Self.seconds(timeline.date.timeIntervalSince(since)))
                }
            case let .done(duration), let .failed(duration):
                Text(Self.seconds(duration))
            }
        }

        static func seconds(_ seconds: TimeInterval) -> String {
            Duration.seconds(max(0, seconds))
                .formatted(.units(allowed: [.seconds], width: .abbreviated, fractionalPart: .show(length: 1)))
        }

        @ViewBuilder var output: some View {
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
                    .fill(Color.rxTerminalBackground)
            )
            .environmentObject(context)
        }
    }

    /// One server's output in a terminal surface.
    private struct BatchOutputView: View {
        let machine: RDMachine.ID
        @EnvironmentObject var context: BatchSnippetExecContext

        @State private var terminalId = UUID()
        @State private var terminalView = RayonTerminalView()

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

#endif
