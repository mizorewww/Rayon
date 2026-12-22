//
//  ServersFilter+macOS.swift
//  Rayon
//
//  What the Servers page lists, and its two groups besides the folders: the
//  sign-in of UU Remote, and the hosts nearby that share their screen.
//

#if os(macOS)
    import RayonDesign
    import RayonModule
    import SwiftUI

    enum ServersFilter: String, CaseIterable, Identifiable {
        case all
        /// Reached at an address.
        case ssh
        /// With a VNC or UU Remote desktop.
        case desktops

        var id: Self { self }

        var title: LocalizedStringResource {
            switch self {
            case .all: "All"
            case .ssh: "SSH"
            case .desktops: "Desktops"
            }
        }

        /// What a double-click on a server opens.
        var primaryTool: ServerTool { self == .desktops ? .desktop : .terminal }

        func includes(_ machine: RDMachine) -> Bool {
            switch self {
            case .all: true
            case .ssh: !machine.isUURemoteDevice
            case .desktops: machine.hasRemoteDesktop
            }
        }

        /// The groups with the servers this filter lists, linked folders last.
        /// A folder without any is left out, except where it says something:
        /// among all servers, and an account's folder among the desktops.
        func apply(to groups: [ServerGroup]) -> [ServerGroup] {
            let listed = groups.compactMap { group -> ServerGroup? in
                let machines = group.machines.filter(includes)
                let isLinked = group.folder?.isLinked == true
                if machines.isEmpty, self == .ssh || (self == .desktops && !isLinked) { return nil }
                return ServerGroup(name: group.name, folder: group.folder, machines: machines)
            }
            return listed.filter { $0.folder?.isLinked != true } + listed.filter { $0.folder?.isLinked == true }
        }
    }

    // MARK: - Nearby

    /// A host found with Bonjour, as a row among the servers.
    struct NearbyServer: Identifiable {
        let host: VNCDiscoveredHost
        /// The server it is saved as, if it is.
        let saved: RDMachine?
        /// What stands for it in the list: the server it would become.
        let row: RDMachine

        var id: RDMachine.ID { row.id }

        init(host: VNCDiscoveredHost, among machines: [RDMachine]) {
            self.host = host
            saved = machines.first(where: host.matches)
            var row = host.makeMachine()
            row.id = host.rowID
            self.row = row
        }

        func matches(search: String) -> Bool {
            search.isEmpty || host.displayName.localizedStandardContains(search) || host.hostName.localizedStandardContains(search)
        }

        var address: String { "\(host.hostName):\(host.port)" }

        /// Whether it is saved, and under which name if that is another.
        func note(redacted: Bool) -> String? {
            guard let saved else { return nil }
            return redacted || saved.name == host.displayName
                ? String(localized: "Saved")
                : String(localized: "Saved as \(saved.name)")
        }
    }

    /// Connect, or Add for a host that is not saved yet.
    struct NearbyServerButton: View {
        let server: NearbyServer

        var body: some View {
            Group {
                if let saved = server.saved {
                    Button("Connect") { AppRouter.shared.openDesktop(machine: saved.id) }
                } else {
                    // A Mac asks for an account: the editor is where it goes.
                    Button("Add…") { ServerActions.create(from: server.host.makeMachine()) }
                        .help("Save as a VNC server and enter the Mac's user name and password")
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .tint(nil)
        }
    }

    /// What is known about the hosts nearby, beside the group's name.
    struct NearbyStatus: View {
        @ObservedObject private var nearby = VNCDiscovery.shared

        var body: some View {
            HStack(spacing: 6) {
                if let failure = nearby.failure {
                    Text(failure)
                        .foregroundStyle(.rxDanger)
                        .help(failure)
                } else if !nearby.hosts.isEmpty {
                    Text("Screen Sharing on this network")
                } else if nearby.isSearching {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Looking for Macs with Screen Sharing and VNC servers on this network…")
                } else {
                    Text("None found. On a Mac, turn on Screen Sharing in System Settings › General › Sharing.")
                }
            }
            .foregroundStyle(.rxInkSecondary)
            .lineLimit(1)
        }
    }

    // MARK: - UU Remote

    /// The way to the account: sign in, or its devices and sign-out.
    struct UUAccountButton: View {
        @ObservedObject private var account = UURemoteAccount.shared

        var body: some View {
            Button(account.isLoggedIn ? "Account…" : "Sign In…") { FolderActions.linkUURemote() }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(nil)
        }
    }

    // MARK: - Headers

    /// The header of a group that is no folder; laid out like `FolderHeader`.
    struct ServersGroupHeader<Detail: View, Trailing: View>: View {
        let title: LocalizedStringResource
        let systemImage: String
        @ViewBuilder let detail: Detail
        @ViewBuilder let trailing: Trailing

        var body: some View {
            HStack(spacing: RX.Space.s2) {
                Image(systemName: systemImage)
                    .foregroundStyle(.rxInkSecondary)
                    .accessibilityHidden(true)
                Text(title)
                    .foregroundStyle(.rxInk)
                detail
                    .fontWeight(.regular)
                Spacer(minLength: RX.Space.s1)
                trailing
            }
            .lineLimit(1)
            .padding(.vertical, 2)
            .padding(.horizontal, 4)
        }
    }
#endif
