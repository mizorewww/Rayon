//
//  TerminalConnectionBanner.swift
//  Rayon
//
//  What a terminal says about its connection when it is not well: the
//  server stopped answering, the connection is being made again, or the
//  session is over. It lies over the terminal, whose size it leaves alone:
//  a resize would redraw whatever runs there. On the iPhone and iPad it
//  moves above it once the session is over, as it would hide the text.
//

import MachineStatusView
import RayonDesign
import RayonModule
import SwiftUI

struct TerminalConnectionBanner: View {
    @ObservedObject var target: TerminalContext
    @AppSetting(AppSettings.serverRedaction) private var redaction

    var body: some View {
        content
            .animation(.rxMove, value: target.phase)
            .animation(.rxMove, value: target.silentSince)
    }

    @ViewBuilder private var content: some View {
        switch target.phase {
        case .connecting:
            EmptyView()
        case .running:
            if let since = target.silentSince {
                CheckingCard(since: since)
            }
        case let .reconnecting(retry):
            // Another attempt within seconds; a tick each second counts down.
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                ConnectionCard("Connection lost", progress(of: retry, at: timeline.date)) {
                    ProgressView().controlSize(.small)
                } actions: {
                    Button("Stop") { target.stopReconnecting() }
                    Button("Try Now") { target.reconnectNow() }
                        .disabled(retry.begins == nil)
                }
            }
        case let .ended(ending):
            ConnectionCard(title(of: ending), explanation(of: ending)) {
                Image(systemName: "bolt.slash.fill")
                    .foregroundStyle(ending == .closed ? Color.rxInkSecondary : .rxWarning)
            } actions: {
                Button("Reconnect") { target.reconnect() }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private func progress(of retry: TerminalContext.Retry, at now: Date) -> LocalizedStringKey {
        let limit = AppSettings.reconnectLimit.value
        guard let begins = retry.begins, begins > now else {
            return limit == .never ? "Connecting. Attempt \(retry.attempt)." : "Connecting. Attempt \(retry.attempt), stops after \(limit.title)."
        }
        let seconds = Int(begins.timeIntervalSince(now).rounded(.up))
        return limit == .never
            ? "Trying again in \(seconds) s. Attempt \(retry.attempt)."
            : "Trying again in \(seconds) s. Attempt \(retry.attempt), stops after \(limit.title)."
    }

    private var host: String { target.hostName(shownBy: redaction) ?? RDMachine.hiddenName }

    private func title(of ending: TerminalContext.Ending) -> LocalizedStringKey {
        switch ending {
        case .closed: "The session ended"
        case .failed: "Could not connect to \(host)"
        case .lost: "Disconnected from \(host)"
        }
    }

    private func explanation(of ending: TerminalContext.Ending) -> LocalizedStringKey {
        switch ending {
        case .closed: "Its text stays until you close the terminal."
        case .failed: "The terminal below says why."
        case let .lost(lastAnswer): "Last answer at \(lastAnswer.formatted(date: .omitted, time: .shortened)). The text stays until you close the terminal."
        }
    }
}

/// The server stopped answering, and may answer again.
struct CheckingCard: View {
    let since: Date

    var body: some View {
        ConnectionCard("Checking the connection…", "No answer since \(since.formatted(date: .omitted, time: .shortened)). Nothing is closed until the check fails.") {
            ProgressView().controlSize(.small)
        } actions: {}
    }
}

extension View {
    /// Says above a monitor's figures that they are not of now.
    func checkingCard(of session: MonitorSession) -> some View {
        VStack(spacing: 0) {
            if case let .checking(since) = session.phase, session.hasFigures { CheckingCard(since: since) }
            // The figures change with the card's leaving: without a group of
            // their own they would fly to their places, apart from their labels.
            geometryGroup()
        }
        .animation(.rxMove, value: session.isChecking)
    }
}

/// A card over a session's page about its connection.
struct ConnectionCard<Symbol: View, Actions: View>: View {
    let title: LocalizedStringKey
    let explanation: LocalizedStringKey
    let symbol: Symbol
    let actions: Actions
    @ScaledMetric private var symbolWidth: CGFloat = 18
    /// The least that reads as text and not as a column of words.
    @ScaledMetric private var textWidth: CGFloat = 150

    init(
        _ title: LocalizedStringKey,
        _ explanation: LocalizedStringKey,
        @ViewBuilder symbol: () -> Symbol,
        @ViewBuilder actions: () -> Actions
    ) {
        self.title = title
        self.explanation = explanation
        self.symbol = symbol()
        self.actions = actions()
    }

    var body: some View {
        // In a narrow pane, or in the largest text sizes, the buttons go below;
        // in the narrowest the symbol goes above, which leaves the text all of
        // the width.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: RX.Space.s3) {
                message
                buttons
            }
            VStack(alignment: .leading, spacing: RX.Space.s2) {
                message
                buttons
            }
            VStack(alignment: .leading, spacing: RX.Space.s2) {
                symbol
                text
                ViewThatFits(in: .horizontal) {
                    buttons
                    VStack(alignment: .leading, spacing: RX.Space.s2) { styled(actions) }
                }
            }
        }
        .padding(.horizontal, RX.Space.s3)
        .padding(.vertical, RX.Space.s2)
        .frame(maxWidth: 560)
        .background {
            RoundedRectangle(cornerRadius: RX.Radius.md, style: .continuous)
                .fill(.background)
                .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        }
        .overlay {
            RoundedRectangle(cornerRadius: RX.Radius.md, style: .continuous)
                .strokeBorder(Color.rxHairline)
        }
        .padding(RX.Space.s3)
        .transition(.move(edge: .top).combined(with: .opacity))
        .accessibilityElement(children: .contain)
    }

    private var message: some View {
        HStack(spacing: RX.Space.s3) {
            symbol
                .frame(width: symbolWidth)
            text
        }
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.rxInk)
            Text(explanation)
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(.rxInkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(idealWidth: textWidth, maxWidth: .infinity, alignment: .leading)
    }

    private var buttons: some View {
        styled(HStack(spacing: RX.Space.s2) { actions })
    }

    private func styled(_ actions: some View) -> some View {
        actions
        #if os(iOS)
            // As on the Mac, where a button has a border by itself.
            .buttonStyle(.bordered)
        #endif
            .controlSize(.small)
            .fixedSize()
    }
}
