//
//  PortForwardEditor.swift
//  Rayon
//
//  Shared cross-platform New / Edit Port Forward form.
//

import RayonDesign
import RayonModule
import SwiftUI

struct PortForwardEditor: View {
    let forward: RDPortForward.ID?
    var onClose: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    private var store: RayonStore { .shared }
    @State private var draftID = UUID()
    @State private var orientation: RDPortForward.ForwardOrientation = .listenLocal
    @State private var bindPort = ""
    @State private var machine: RDMachine.ID?
    @State private var targetHost = "127.0.0.1"
    @State private var targetPort = ""

    private var draft: RDPortForward {
        if var existing = forward.flatMap({ store.portForward($0) }) {
            existing.forwardOrientation = orientation
            existing.bindPort = Int(bindPort) ?? 0
            existing.usingMachine = machine
            existing.targetHost = targetHost.trimmingCharacters(in: .whitespaces)
            existing.targetPort = Int(targetPort) ?? 0
            return existing
        }
        return RDPortForward(
            id: draftID,
            forwardOrientation: orientation,
            bindPort: Int(bindPort) ?? 0,
            targetHost: targetHost.trimmingCharacters(in: .whitespaces),
            targetPort: Int(targetPort) ?? 0,
            usingMachine: machine
        )
    }

    private var bindPortInvalid: Bool { !bindPort.isEmpty && UInt16(bindPort) == nil }
    private var targetPortInvalid: Bool { orientation != .dynamicSOCKS && !targetPort.isEmpty && UInt16(targetPort) == nil }

    private var deviceName: String {
        #if os(macOS)
            String(localized: "This Mac")
        #else
            String(localized: "This device")
        #endif
    }

    var body: some View {
        Form {
            Section {
                Picker("Orientation", selection: $orientation) {
                    Text("Local (-L)").tag(RDPortForward.ForwardOrientation.listenLocal)
                    Text("Remote (-R)").tag(RDPortForward.ForwardOrientation.listenRemote)
                    Text("SOCKS5 (-D)").tag(RDPortForward.ForwardOrientation.dynamicSOCKS)
                }
                .pickerStyle(.segmented)
                FormField("Bind port", text: $bindPort, prompt: Text(verbatim: orientation == .dynamicSOCKS ? "1080" : "5433"), code: true)
                Picker("Forward through", selection: $machine) {
                    Text("Choose a server").tag(RDMachine.ID?.none)
                    if let missing = machine, store.machine(missing) == nil {
                        Text("Choose a server").tag(RDMachine.ID?.some(missing))
                    }
                    ForEach(store.machines) { server in
                        Text(server.name).tag(RDMachine.ID?.some(server.id))
                    }
                }
            } footer: {
                if bindPortInvalid {
                    Text("Bind port must be between 1 and 65535.").foregroundStyle(.rxDanger)
                } else {
                    Text(orientation.flowDescription(device: deviceName))
                }
            }
            if orientation != .dynamicSOCKS {
                Section {
                    FormField("Target host", text: $targetHost, prompt: Text(verbatim: "127.0.0.1"), code: true)
                    FormField("Target port", text: $targetPort, prompt: Text(verbatim: "5432"), code: true)
                } header: {
                    Text("Target")
                } footer: {
                    if targetPortInvalid {
                        Text("Target port must be between 1 and 65535.").foregroundStyle(.rxDanger)
                    }
                }
            } else {
                Section {
                    Text("Runs a local SOCKS5 proxy on 127.0.0.1:\(bindPort.isEmpty ? "1080" : bindPort) that tunnels all connections through the selected server (ssh -D).")
                        .font(.rxHelp)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Equivalent command") {
                CodeBlock(draft.commandPreview)
                    .opacity(draft.isValid() ? 1 : 0.5)
            }
        }
        .formStyle(.grouped)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", action: close)
            }
            ToolbarItem(placement: .automatic) {
                Button("Save") {
                    store.save(draft)
                    close()
                }
                .disabled(!draft.isValid())
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save and Start") {
                    let saved = draft
                    store.save(saved)
                    PortForwardBackend.shared.createSession(withPortForwardID: saved.id)
                    close()
                }
                .disabled(!draft.isValid())
            }
        }
        .editorSheet(forward == nil ? "New Port Forward" : "Edit Port Forward", width: 500)
        .onAppear {
            guard let forward, let read = store.portForward(forward) else { return }
            orientation = read.forwardOrientation
            bindPort = read.bindPort > 0 ? String(read.bindPort) : ""
            machine = read.usingMachine
            targetHost = read.targetHost
            targetPort = read.targetPort > 0 ? String(read.targetPort) : ""
        }
    }

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }
}
