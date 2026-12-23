//
//  HomeAttention+macOS.swift
//  Rayon
//
//  The terminals that want to be looked at, on Home while there are any.
//

#if os(macOS)
    import Combine
    import RayonDesign
    import RayonModule
    import SwiftUI

    enum TerminalAttention: Hashable {
        /// Something happened in it while nobody looked.
        case event(TerminalEvent)
        case reconnecting
        case disconnected

        var isOfHost: Bool { self == .reconnecting || self == .disconnected }
    }

    extension TerminalContext {
        /// Why it needs attention, if it does; one that was closed does not.
        var attention: TerminalAttention? {
            if isReconnecting { return .reconnecting }
            if isDisconnected { return .disconnected }
            return unseen.map(TerminalAttention.event)
        }
    }

    /// Follows every open terminal, and publishes only when what needs
    /// attention changes: titles and sizes change far more often.
    @MainActor
    final class AttentionList: ObservableObject {
        struct Item: Identifiable, Equatable {
            /// The terminal a click shows.
            let id: TerminalContext.ID
            let attention: TerminalAttention
            /// The title of the terminal that rang.
            let title: String
            let owner: SessionOwner
            /// How many of its host's terminals it stands for.
            var count = 1
        }

        @Published private(set) var items: [Item] = []
        private var subscription: AnyCancellable?

        init() {
            subscription = TerminalManager.shared.$sessionContexts
                .map { contexts in
                    Publishers.MergeMany(contexts.map(\.objectWillChange)).prepend(()).map { contexts }
                }
                .switchToLatest()
                // A terminal says that it will change; it has by the next turn.
                .receive(on: DispatchQueue.main)
                .sink { [weak self] in self?.update($0) }
        }

        private func update(_ terminals: [TerminalContext]) {
            var found: [Item] = []
            for terminal in terminals {
                guard let attention = terminal.attention else { continue }
                // One connection carries all of a host's terminals: it drops
                // for all of them.
                if attention.isOfHost, let index = found.firstIndex(where: { $0.attention == attention && $0.owner == terminal.owner }) {
                    found[index].count += 1
                    continue
                }
                found.append(Item(id: terminal.id, attention: attention, title: terminal.tabTitle, owner: terminal.owner))
            }
            if items != found { items = found }
        }
    }

    struct AttentionSection: View {
        @StateObject private var list = AttentionList()

        var body: some View {
            if !list.items.isEmpty {
                VStack(alignment: .leading, spacing: RX.Space.s2) {
                    SectionTitle("Needs Attention")
                    RXFlowLayout(spacing: RX.Space.s2, alignment: .leading) {
                        ForEach(list.items) { AttentionChip(item: $0) }
                    }
                }
                .transition(.opacity)
            }
        }
    }

    private struct AttentionChip: View {
        let item: AttentionList.Item
        @AppSetting(AppSettings.serverRedaction) private var redaction
        @State private var isHovered = false

        var body: some View {
            Button { AppRouter.shared.route = .terminal(item.id) } label: {
                HStack(spacing: RX.Space.s2) {
                    switch item.attention {
                    case let .event(event):
                        Image(systemName: "bell.badge.fill")
                            .foregroundStyle(.orange)
                            .help(event.title)
                            .accessibilityLabel(event.title)
                        Text(item.title)
                            .foregroundStyle(.rxInk)
                        host.foregroundStyle(.rxInkSecondary)
                    case .reconnecting:
                        ProgressView()
                            .controlSize(.mini)
                        host.foregroundStyle(.rxInk)
                        Text("Reconnecting…")
                            .foregroundStyle(.rxInkSecondary)
                    case .disconnected:
                        Image(systemName: "bolt.slash")
                            .foregroundStyle(.orange)
                            .accessibilityHidden(true)
                        host.foregroundStyle(.rxInk)
                        // Of the terminals only: Files or the monitor may
                        // have the server back.
                        Text("\(item.count) terminals disconnected")
                            .foregroundStyle(.rxInkSecondary)
                    }
                }
                .font(.rxBody)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 12)
                .frame(height: 32)
                .cardSurface(isHovered: isHovered)
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
            .help("Show the terminal")
        }

        private var host: some View {
            RedactableText(item.owner.title, redacted: item.owner.isHidden(by: redaction))
        }
    }
#endif
