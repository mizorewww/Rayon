//
//  LicenseSheet+macOS.swift
//  Rayon
//
//  The license and the agreement, from Settings › About and at first launch.
//

#if os(macOS)
    import AppKit
    import RayonDesign
    import RayonModule
    import SwiftUI

    enum AboutDocument: String, Identifiable {
        case license = "LICENSE"
        case agreement = "EULA"

        var id: String {
            rawValue
        }

        var title: LocalizedStringResource {
            switch self {
            case .license: "License"
            case .agreement: "End User License Agreement"
            }
        }

        func loadText() async -> String {
            let name = rawValue
            return await Task.detached(priority: .userInitiated) {
                guard let url = Bundle.main.url(forResource: name, withExtension: nil),
                      let string = try? String(contentsOf: url, encoding: .utf8)
                else { return String(localized: "The text could not be loaded.") }
                return string
            }.value
        }
    }

    struct LicenseSheet: View {
        let document: AboutDocument
        let close: () -> Void
        @State private var text = ""

        var body: some View {
            ScrollView {
                Text(text)
                    .font(.callout)
                    .foregroundStyle(.rxInkSecondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(RX.Space.s4)
            }
            .background(Color.rxSurface)
            .clipShape(RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                    .strokeBorder(Color.rxHairline, lineWidth: 1)
            )
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: close)
                }
            }
            .modalSheet(document.title, width: 580, height: 420)
            .task(id: document) {
                text = await document.loadText()
            }
        }
    }

    /// First launch: the license in a scroll card, the agree checkbox, Quit and Continue.
    struct AgreementSheet: View {
        @Environment(\.dismiss) private var dismiss
        @State private var agreed = false
        @State private var text = ""

        var body: some View {
            VStack(alignment: .leading, spacing: RX.Space.s3) {
                ScrollView {
                    Text(text)
                        .font(.callout)
                        .foregroundStyle(.rxInkSecondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(RX.Space.s4)
                }
                .background(Color.rxSurface)
                .clipShape(RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                        .strokeBorder(Color.rxHairline, lineWidth: 1)
                )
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
            .task {
                if text.isEmpty {
                    text = await AboutDocument.agreement.loadText()
                }
            }
        }
    }
#endif
