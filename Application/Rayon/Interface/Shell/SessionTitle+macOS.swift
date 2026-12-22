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
            let siblings = context.tabSiblings
            let title = context.tabTitle(number: siblings.count > 1 ? siblings.firstIndex(of: context).map { $0 + 1 } : nil)
            switch context.remoteType {
            case .machine: SessionTitle(title: title, machine: context.machine)
            case .command: SessionTitle(title: title, address: context.command?.command)
            case .local: SessionTitle(title: title, detail: "This Mac")
            }
        }
    }

    struct FilesTitle: View {
        @ObservedObject var context: FileTransferContext

        var body: some View {
            let folder = (context.currentDir as NSString).lastPathComponent
            SessionTitle(title: context.connected && !folder.isEmpty ? folder : String(localized: "Files"), machine: context.machine)
        }
    }

    struct EditorTitle: View {
        @ObservedObject var workspace: EditorWorkspace

        var body: some View {
            SessionTitle(title: workspace.current?.name ?? String(localized: "Editor"), machine: workspace.context.machine)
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
            isUURemoteDevice || remoteAddress.isEmpty
                ? "UU Remote"
                : getCommand(insertLeadingSSH: false).replacingOccurrences(of: " -p ", with: ":")
        }
    }
#endif
