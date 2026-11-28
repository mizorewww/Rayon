//
//  LicenseSheet+macOS.swift
//  Rayon
//
//  The license and the agreement, from Settings › About and at first launch.
//

#if os(macOS)
    import AppKit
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
            SheetScaffold(document.title) {
                ScrollView {
                    Text(text)
                        .font(.callout)
                        .foregroundStyle(.rxInkSecondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(RX.Space.s4)
                }
                .frame(height: 320)
                .clipShape(RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                        .strokeBorder(Color.rxHairline, lineWidth: 1)
                )
            } footer: {
                Spacer()
                Button("Done", action: close)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .frame(width: 600)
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
            SheetScaffold("Welcome to Rayon") {
                VStack(alignment: .leading, spacing: RX.Space.s3) {
                    ScrollView {
                        Text(text)
                            .font(.callout)
                            .foregroundStyle(.rxInkSecondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(RX.Space.s4)
                    }
                    .frame(height: 240)
                    .clipShape(RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                            .strokeBorder(Color.rxHairline, lineWidth: 1)
                    )
                    Toggle("I have read and agree to the license", isOn: $agreed)
                        .rxCheckboxToggle()
                        .font(.rxBody)
                }
            } footer: {
                Button("Quit") { NSApp.terminate(nil) }
                    .buttonStyle(.bordered)
                Spacer()
                Button("Continue") {
                    RayonStore.shared.licenseAgreed = true
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!agreed)
            }
            .frame(width: 560)
            .interactiveDismissDisabled()
            .task {
                if text.isEmpty {
                    text = await AboutDocument.agreement.loadText()
                }
            }
        }
    }
#endif
