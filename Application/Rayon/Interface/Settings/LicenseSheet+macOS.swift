//
//  LicenseSheet+macOS.swift
//  Rayon
//
//  The license and the agreement sheets on macOS, backed by BundledDocumentView.
//

#if os(macOS)
    import AppKit
    import RayonDesign
    import RayonModule
    import SwiftUI

    struct LicenseSheet: View {
        let document: AboutDocument
        let close: () -> Void

        var body: some View {
            ScrollView {
                BundledDocumentTextView(document: document)
                    .padding(RX.Space.s4)
            }
            .scrollContentBackground(.hidden)
            .rxCardChrome(radius: RX.Radius.lg)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: close)
                }
            }
            .modalSheet(document.title, width: 580, height: 420)
        }
    }

    /// First launch: the license in a scroll card, the agree checkbox, Quit and Continue.
    struct AgreementSheet: View {
        @Environment(\.dismiss) private var dismiss
        @State private var agreed = false

        var body: some View {
            VStack(alignment: .leading, spacing: RX.Space.s3) {
                ScrollView {
                    BundledDocumentTextView(document: .agreement)
                        .padding(RX.Space.s4)
                }
                .scrollContentBackground(.hidden)
                .rxCardChrome(radius: RX.Radius.lg)
                Toggle("I have read and agree to the license", isOn: $agreed)
                    .rxCheckboxToggle()
                    .font(.rxBody)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Quit") { NSApp.terminate(nil) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Continue") {
                        RayonStore.shared.licenseAgreed = true
                        dismiss()
                    }
                    .disabled(!agreed)
                }
            }
            .modalSheet("Welcome to Rayon", width: 560, height: 400)
            .interactiveDismissDisabled()
        }
    }
#endif
