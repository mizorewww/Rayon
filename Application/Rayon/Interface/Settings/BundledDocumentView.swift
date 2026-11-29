//
//  BundledDocumentView.swift
//  Rayon
//
//  Shared bundled text document loader and view for LICENSE and EULA across
//  macOS and iOS.
//

import RayonDesign
import SwiftUI

enum AboutDocument: String, Identifiable {
    case license = "LICENSE"
    case agreement = "EULA"

    var id: String { rawValue }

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

struct BundledDocumentTextView: View {
    let document: AboutDocument
    @State private var text = ""

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.rxInkSecondary)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .task(id: document) {
                text = await document.loadText()
            }
    }
}

#if os(iOS)
    struct LicenseView: View {
        var body: some View {
            ScrollView {
                BundledDocumentTextView(document: .license)
                    .padding()
            }
            .background(RXBackdrop().ignoresSafeArea())
            .navigationTitle("License")
        }
    }
#endif
