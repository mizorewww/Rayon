//
//  DeckEntrance+macOS.swift
//  Rayon
//
//  What a page visited for the first time shows until it is laid out: its
//  title and the outlines of its cards.
//

#if os(macOS)
    import MachineStatusView
    import RayonDesign
    import RayonModule
    import SwiftUI

    struct DeckEntranceHost: View {
        let state: DeckSlotState

        var body: some View {
            DeckEntranceView(route: state.route)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private struct DeckEntranceView: View {
        let route: Route
        @AppSetting(AppSettings.serverRedaction) private var redaction

        var body: some View {
            switch route {
            case .home:
                Color.clear
            case .dashboard:
                dashboardShell
            case .servers:
                titledCardShell { PageTitle("Servers") }
            case .identities:
                titledCardShell { PageTitle("Identities") }
            case .snippets:
                snippetsShell
            case .portForward:
                titledCardShell { PageTitle("Port Forward") }
            case .desktops:
                titledCardShell {
                    PageTitle("Remote Desktop", subtitle: "VNC, macOS Screen Sharing and NetEase UU Remote")
                }
            case .terminal:
                terminalShell
            case let .transfer(id):
                let context = FileTransferManager.shared.transfers.first { $0.id == id }
                let title = redaction == .all ? String(localized: "File Transfer") : (context?.machine.name ?? String(localized: "File Transfer"))
                let subtitle = redaction == .none ? (context?.machine.getCommand(insertLeadingSSH: false) ?? "") : ""
                titledCardShell {
                    PageTitle("\(title)", subtitle: "\(subtitle)")
                }
            case let .editor(id):
                let workspace = EditorCenter.shared.workspaces.first { $0.id == id }
                let title = redaction == .all ? String(localized: "Editor") : (workspace?.context.machine.name ?? String(localized: "Editor"))
                let subtitle = redaction == .none ? (workspace?.context.machine.getCommand(insertLeadingSSH: false) ?? "") : ""
                titledCardShell {
                    PageTitle("\(title)", subtitle: "\(subtitle)")
                }
            case let .monitor(id):
                let session = MonitorCenter.shared.session(withID: id)
                let title = redaction == .all ? String(localized: "Server") : (session?.machine.name ?? String(localized: "Server"))
                titledCardShell {
                    PageTitle("\(title)")
                }
            case .desktop:
                PageCanvas(scrolls: false) {
                    RoundedRectangle(cornerRadius: RX.Radius.md, style: .continuous)
                        .fill(Color.rxSurface.opacity(0.65))
                        .overlay(
                            RoundedRectangle(cornerRadius: RX.Radius.md, style: .continuous)
                                .strokeBorder(Color.rxHairline)
                        )
                }
            }
        }

        private var dashboardShell: some View {
            GeometryReader { proxy in
                if proxy.size.width > 0 {
                    let width = max(0, proxy.size.width - RX.Space.s6 * 2)
                    let count = RayonStore.shared.machineCount
                    VStack(alignment: .leading, spacing: RX.Space.s3) {
                        if count == 0 {
                            RoundedRectangle(cornerRadius: RX.Radius.card, style: .continuous)
                                .fill(Color.clear)
                                .frame(maxWidth: 640, minHeight: 180, maxHeight: 180)
                                .rxCardChrome(radius: RX.Radius.card)
                                .frame(maxWidth: .infinity)
                        } else {
                            SectionTitle("Servers")
                                .frame(maxWidth: .infinity, alignment: .leading)
                            let columns = DeterministicGrid.columns(
                                for: width,
                                minimum: DashboardView.minimumTileWidth,
                                spacing: RX.Space.s4
                            )
                            let tileCount = min(count + 1, columns.count * 2)
                            LazyVGrid(columns: columns, spacing: RX.Space.s4) {
                                ForEach(0 ..< tileCount, id: \.self) { _ in
                                    RoundedRectangle(cornerRadius: RX.Radius.card, style: .continuous)
                                        .fill(Color.clear)
                                        .frame(height: DashboardView.tileHeight)
                                        .rxCardChrome(radius: RX.Radius.card)
                                }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(RX.Space.s6)
                }
            }
        }

        private var snippetsShell: some View {
            GeometryReader { proxy in
                if proxy.size.width > 0 {
                    let width = max(0, proxy.size.width - RX.Space.s6 * 2)
                    let count = RayonStore.shared.snippetCount
                    PageCanvas(scrolls: false) {
                        PageTitle("Snippets")
                    } content: {
                        if count == 0 {
                            RoundedRectangle(cornerRadius: RX.Radius.card, style: .continuous)
                                .fill(Color.clear)
                                .frame(maxWidth: .infinity, minHeight: 180, maxHeight: 180)
                                .rxCardChrome(radius: RX.Radius.card)
                        } else {
                            let columns = DeterministicGrid.columns(for: width, minimum: 280, spacing: RX.Space.s4)
                            let tileCount = min(count, columns.count * 2)
                            LazyVGrid(columns: columns, spacing: RX.Space.s4) {
                                ForEach(0 ..< tileCount, id: \.self) { _ in
                                    RoundedRectangle(cornerRadius: RX.Radius.card, style: .continuous)
                                        .fill(Color.clear)
                                        .frame(height: 136)
                                        .rxCardChrome(radius: RX.Radius.card)
                                }
                            }
                        }
                    }
                }
            }
        }

        private var terminalShell: some View {
            VStack(spacing: 0) {
                RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                    .fill(Color.rxTerminalBackground.opacity(0.88))
                    .overlay(
                        RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                            .strokeBorder(Color.rxHairline, lineWidth: 1)
                    )
                    .padding(.horizontal, RX.Space.s6)
                Color.clear
                    .frame(height: 32)
            }
            .padding(.top, RX.Space.s3)
        }

        private func titledCardShell<Header: View>(@ViewBuilder header: () -> Header) -> some View {
            PageCanvas(scrolls: false, header: header) {
                RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                    .fill(Color.clear)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .rxCardChrome(radius: RX.Radius.lg)
            }
        }
    }

#endif
