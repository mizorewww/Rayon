//
//  Form.swift
//  RayonDesign
//
//  Grouped settings forms: caps group label above a `surface` card whose rows are
//  separated by `hairline` dividers.
//

import SwiftUI

/// Page-level section title with optional count and trailing controls.
public struct SectionTitle<Trailing: View>: View {
    let title: LocalizedStringResource
    let count: Int?
    let trailing: Trailing

    public init(_ title: LocalizedStringResource, count: Int? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.count = count
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: RX.Space.s2) {
            Text(title)
                .font(.rxSectionTitle)
                .foregroundStyle(.rxInk)
            if let count {
                CapsLabel(verbatim: count.formatted())
            }
            Spacer(minLength: 0)
            trailing
        }
        .frame(height: RX.controlHeight)
    }
}

public extension SectionTitle where Trailing == EmptyView {
    init(_ title: LocalizedStringResource, count: Int? = nil) {
        self.init(title, count: count) { EmptyView() }
    }
}

/// A text field with its label leading the row and its text left-aligned.
/// On macOS, `.roundedBorder` gives editable values inside grouped forms clear
/// field affordance; on iOS, the grouped row itself frames the field.
public struct FormField: View {
    private let title: LocalizedStringResource
    @Binding private var text: String
    private let prompt: Text?
    private let secure: Bool
    /// Commands, addresses and keys: monospaced, never corrected.
    private let code: Bool

    public init(_ title: LocalizedStringResource, text: Binding<String>, prompt: Text? = nil, secure: Bool = false, code: Bool = false) {
        self.title = title
        _text = text
        self.prompt = prompt
        self.secure = secure
        self.code = code
    }

    public var body: some View {
        LabeledContent {
            field
                .labelsHidden()
                .multilineTextAlignment(.leading)
            #if os(macOS)
                .textFieldStyle(.roundedBorder)
            #else
                .textInputAutocapitalization(code ? .never : nil)
            #endif
        } label: {
            Text(title)
        }
    }

    @ViewBuilder private var field: some View {
        Group {
            if secure {
                SecureField(text: $text, prompt: prompt) { Text(title) }
            } else {
                TextField(text: $text, prompt: prompt) { Text(title) }
            }
        }
        .font(code ? .rxCode : nil)
        .autocorrectionDisabled(code)
        // The row's label is a text beside the field: VoiceOver would read the
        // field by its prompt alone.
        .accessibilityLabel(Text(title))
    }
}
