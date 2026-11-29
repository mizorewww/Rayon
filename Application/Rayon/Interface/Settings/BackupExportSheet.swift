//
//  BackupExportSheet.swift
//  Rayon
//
//  Shared backup password form across macOS and iOS, plus the shared macOS
//  OpenSSH config open-panel helper.
//

import RayonDesign
import RayonModule
import SwiftUI

struct BackupExportSheet: View {
    /// Nil when cancelled; else whether passwords and keys go in, and the password.
    let onComplete: (Bool?, String?) -> Void

    @State private var includeSecrets = true
    @State private var password = ""
    @State private var confirmation = ""

    private var ready: Bool {
        !includeSecrets || (!password.isEmpty && password == confirmation)
    }

    var body: some View {
        Form {
            Section {
                Toggle("Include passwords and keys", isOn: $includeSecrets)
            } footer: {
                Text("Passwords and keys go in only with a password; without it, the file cannot be opened.")
            }
            if includeSecrets {
                Section {
                    FormField("Password", text: $password, secure: true)
                    FormField("Confirm password", text: $confirmation, secure: true)
                } footer: {
                    if !confirmation.isEmpty, password != confirmation {
                        Text("The passwords differ.").foregroundStyle(.rxDanger)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { onComplete(nil, nil) }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Export…") { onComplete(includeSecrets, includeSecrets ? password : nil) }
                    .disabled(!ready)
            }
        }
        .editorSheet("Export Backup", width: 440)
    }
}

#if os(macOS)
    @MainActor
    enum OpenSSHConfigFilePicker {
        static func importFromPanel(
            into store: RayonStore = .shared,
            onImported: ((URL, (importedServers: Int, importedIdentities: Int)) -> Void)? = nil
        ) {
            let sshDir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".ssh")
            OpenPanel.present(
                message: "Choose an OpenSSH config file (e.g. ~/.ssh/config)",
                prompt: "Import",
                directory: sshDir,
                canChooseFiles: true,
                canChooseDirectories: false,
                allowsMultipleSelection: false,
                canCreateDirectories: false,
                showsHiddenFiles: true
            ) { urls in
                guard let url = urls.first else { return }
                guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                    Indicator.error(String(localized: "Could not read \(url.lastPathComponent) as UTF-8 text."))
                    return
                }
                let result = store.importOpenSSHConfig(text, baseDirectory: url.deletingLastPathComponent())
                onImported?(url, result)
            }
        }
    }
#endif
