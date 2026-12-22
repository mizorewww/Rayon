//
//  SessionTitle+macOS.swift
//  Rayon
//
//  What a session page is, at the head of its toolbar: its name, then the
//  server it is on.
//

#if os(macOS)
    import MachineStatusView
    import RayonDesign
    import RayonModule
    import SwiftUI

    struct TerminalTitle: View {
        @ObservedObject var context: TerminalContext

        var body: some View {
            let title = context.numberedTitle
            switch context.remoteType {
            case .machine: SessionTitle(title: title, machine: context.machine)
            case .command: SessionTitle(title: title, address: context.command?.command)
            case .local: SessionTitle(title: title, detail: "This Mac")
            }
        }
    }

    extension TerminalContext {
        /// Its title, with its place among its server's terminals when there
        /// are several and the title would not tell them apart.
        var numberedTitle: String {
            let siblings = tabSiblings
            return tabTitle(number: siblings.count > 1 ? siblings.firstIndex(of: self).map { $0 + 1 } : nil)
        }
    }

    struct FilesTitle: View {
        @ObservedObject var context: FileTransferContext

        var body: some View {
            SessionTitle(
                title: context.folderTitle.map { ($0 as NSString).lastPathComponent } ?? String(localized: ServerTool.files.title),
                machine: context.machine
            )
        }
    }

    extension FileTransferContext {
        /// The folder shown, when that says more than "Files".
        var folderTitle: String? {
            connected && !currentDir.isEmpty && currentDir != "/" ? currentDir : nil
        }
    }

    struct EditorTitle: View {
        @ObservedObject var workspace: EditorWorkspace

        var body: some View {
            SessionTitle(title: workspace.current?.name ?? String(localized: "Editor"), machine: workspace.context.machine)
        }
    }

    extension SessionOwner {
        /// The host's name.
        @MainActor var title: String {
            switch self {
            case let .server(id): ActiveSessionDirectory.serverTitle(for: id)
            case .command: TerminalManager.shared.sessionContexts.first { $0.owner == self }?.displayName ?? String(localized: "Terminal")
            case .local: String(localized: "This Mac")
            }
        }

        /// Whether `redaction` hides that name: a Quick Connect's is an
        /// address.
        func isHidden(by redaction: RDMachine.RedactedLevel) -> Bool {
            switch self {
            case .server: redaction == .all
            case .command: redaction != .none
            case .local: false
            }
        }
    }

    extension Route {
        /// What an open session is called, and the tool it is; nil for the
        /// places of the Library.
        @MainActor var session: (title: String, tool: ServerTool)? {
            switch self {
            case let .terminal(id):
                TerminalManager.shared.sessionContexts.first { $0.id == id }.map { ($0.numberedTitle, .terminal) }
            case let .transfer(id):
                (FileTransferManager.shared.transfers.first { $0.id == id }?.folderTitle ?? String(localized: ServerTool.files.title), .files)
            case let .editor(id):
                (EditorCenter.shared.workspaces.first { $0.id == id }?.current?.name ?? String(localized: ServerTool.editor.title), .editor)
            case .monitor: (String(localized: ServerTool.monitor.title), .monitor)
            case .desktop: (String(localized: ServerTool.desktop.title), .desktop)
            default: nil
            }
        }
    }

    /// One line; the name is the last to be cut short.
    struct SessionTitle: View {
        let title: String
        var name: String?
        var address: String?
        var detail: LocalizedStringKey?
        @AppSetting(AppSettings.serverRedaction) private var redaction

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: RX.Space.s2) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.rxInk)
                    .truncationMode(.middle)
                    .layoutPriority(1)
                HStack(alignment: .firstTextBaseline, spacing: RX.Space.s1) {
                    if let name {
                        RedactableText(name, redacted: redaction == .all)
                    }
                    if name != nil, address != nil {
                        Text(verbatim: "·")
                    }
                    if let address {
                        RedactableText(address, redacted: redaction != .none)
                            .truncationMode(.middle)
                    }
                    if let detail { Text(detail) }
                }
                .font(.subheadline)
                .foregroundStyle(.rxInkSecondary)
            }
            .lineLimit(1)
            .accessibilityElement(children: .combine)
        }
    }

    extension SessionTitle {
        init(title: String, machine: RDMachine) {
            self.title = title
            name = machine.name
            address = machine.addressLabel
        }
    }

    extension RDMachine {
        /// user@host:port, or how else it is reached.
        var addressLabel: String {
            if isUURemoteDevice || remoteAddress.isEmpty { return "UU Remote" }
            // One that only has a remote desktop.
            if remotePort.isEmpty { return remoteAddress }
            return getCommand(insertLeadingSSH: false).replacingOccurrences(of: " -p ", with: ":")
        }
    }
#endif
