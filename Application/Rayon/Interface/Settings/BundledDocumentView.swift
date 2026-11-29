//
//  BundledDocumentView.swift
//  Rayon
//
//  Shared bundled text document loader and native TextKit scrollable text view
//  for LICENSE and EULA across macOS and iOS (tiling arbitrarily large files
//  such as the 5,800-line LICENSE without hitting Metal's 16,384 px texture cap).
//

#if os(macOS)
    import AppKit
#else
    import UIKit
#endif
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
        ReadOnlyDocumentTextView(
            text: text,
            monospaced: document == .license,
            accessibilityTitle: String(localized: document.title)
        )
        .task(id: document) {
            text = await document.loadText()
        }
    }
}

/// Native read-only scrollable TextKit view (`NSTextView` / `UITextView`) that
/// tiles arbitrarily long documents at 120 Hz with full text selection & copy.
struct ReadOnlyDocumentTextView: View {
    let text: String
    var monospaced = false
    var accessibilityTitle = ""

    var body: some View {
        Representable(
            text: text,
            monospaced: monospaced,
            accessibilityTitle: accessibilityTitle
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    #if os(macOS)
        private struct Representable: NSViewRepresentable {
            let text: String
            let monospaced: Bool
            let accessibilityTitle: String

            func makeNSView(context _: Context) -> NSScrollView {
                let scrollView = NSTextView.scrollableTextView()
                scrollView.drawsBackground = false
                scrollView.borderType = .noBorder
                scrollView.hasVerticalScroller = true
                scrollView.hasHorizontalScroller = false
                scrollView.autohidesScrollers = true

                if let textView = scrollView.documentView as? NSTextView {
                    textView.isEditable = false
                    textView.isSelectable = true
                    textView.isRichText = false
                    textView.importsGraphics = false
                    textView.drawsBackground = false
                    textView.textColor = .labelColor
                    textView.font = monospaced
                        ? NSFont.monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
                        : NSFont.preferredFont(forTextStyle: .callout)
                    textView.textContainerInset = NSSize(width: 16, height: 14)
                    textView.textContainer?.lineFragmentPadding = 0
                    textView.textContainer?.widthTracksTextView = true
                    textView.isHorizontallyResizable = false
                    textView.isVerticallyResizable = true
                    textView.autoresizingMask = [.width]
                    if !accessibilityTitle.isEmpty {
                        textView.setAccessibilityLabel(accessibilityTitle)
                    }
                    textView.string = text
                }
                return scrollView
            }

            func updateNSView(_ scrollView: NSScrollView, context _: Context) {
                guard let textView = scrollView.documentView as? NSTextView else { return }
                let targetFont = monospaced
                    ? NSFont.monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
                    : NSFont.preferredFont(forTextStyle: .callout)
                if textView.font != targetFont {
                    textView.font = targetFont
                }
                if !accessibilityTitle.isEmpty, textView.accessibilityLabel() != accessibilityTitle {
                    textView.setAccessibilityLabel(accessibilityTitle)
                }
                if textView.string != text {
                    textView.string = text
                }
            }
        }
    #else
        private struct Representable: UIViewRepresentable {
            let text: String
            let monospaced: Bool
            let accessibilityTitle: String

            func makeUIView(context _: Context) -> UITextView {
                let textView = UITextView()
                textView.isEditable = false
                textView.isSelectable = true
                textView.backgroundColor = .clear
                textView.textColor = .label
                textView.font = monospaced
                    ? UIFont.monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .footnote).pointSize, weight: .regular)
                    : UIFont.preferredFont(forTextStyle: .callout)
                textView.adjustsFontForContentSizeCategory = true
                textView.textContainerInset = UIEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
                textView.textContainer.lineFragmentPadding = 0
                if !accessibilityTitle.isEmpty {
                    textView.accessibilityLabel = accessibilityTitle
                }
                textView.text = text
                return textView
            }

            func updateUIView(_ textView: UITextView, context _: Context) {
                if !accessibilityTitle.isEmpty, textView.accessibilityLabel != accessibilityTitle {
                    textView.accessibilityLabel = accessibilityTitle
                }
                if textView.text != text {
                    textView.text = text
                }
            }
        }
    #endif
}

#if os(iOS)
    struct LicenseView: View {
        var body: some View {
            BundledDocumentTextView(document: .license)
                .background(RXBackdrop().ignoresSafeArea())
                .navigationTitle("License")
                .navigationBarTitleDisplayMode(.inline)
        }
    }
#endif
