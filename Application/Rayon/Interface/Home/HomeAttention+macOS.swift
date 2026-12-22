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

    enum TerminalAttention {
        /// It rang while nobody looked.
        case bell
        case reconnecting
        case ended
    }

    extension TerminalContext {
        /// Whether, and why, it needs attention. `hasRun` tells a connection
        /// being made again from the first one.
        func attention(hasRun: Bool) -> TerminalAttention? {
            switch phase {
            case .connecting: hasRun ? .reconnecting : nil
            case .running: hasUnseenBell ? .bell : nil
            case .ended: .ended
            }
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
            let host: String
            let isLocal: Bool
            /// The terminals of the host this stands for.
            var count = 1
        }

        @Published private(set) var items: [Item] = []
        private var hasRun = Set<TerminalContext.ID>()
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
            hasRun.formUnion(terminals.lazy.filter { $0.phase == .running }.map(\.id))
            var found: [Item] = []
            for terminal in terminals {
                guard let attention = terminal.attention(hasRun: hasRun.contains(terminal.id)) else { continue }
                let host = terminal.remoteType == .local ? String(localized: "This Mac") : terminal.displayName
                // One connection carries all of a host's terminals: it drops for all of them.
                if attention != .bell, let index = found.firstIndex(where: { $0.attention == attention && $0.host == host }) {
                    found[index].count += 1
                } else {
                    found.append(Item(
                        id: terminal.id,
                        attention: attention,
                        title: terminal.tabTitle(number: nil),
                        host: host,
                        isLocal: terminal.remoteType == .local
                    ))
                }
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
                    case .bell:
                        Image(systemName: "bell.badge.fill")
                            .foregroundStyle(.orange)
                            .accessibilityLabel("Rang its bell")
                        Text(item.title)
                            .foregroundStyle(.rxInk)
                        host.foregroundStyle(.rxInkSecondary)
                    case .reconnecting:
                        ProgressView()
                            .controlSize(.mini)
                        host.foregroundStyle(.rxInk)
                        Text("Reconnecting…")
                            .foregroundStyle(.rxInkSecondary)
                    case .ended:
                        Image(systemName: "bolt.slash")
                            .foregroundStyle(.rxInkSecondary)
                            .accessibilityHidden(true)
                        host.foregroundStyle(.rxInk)
                        Text(item.count > 1 ? "\(item.count) terminals ended" : "Ended")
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
            RedactableText(item.host, redacted: !item.isLocal && redaction == .all)
        }
    }
#endif
