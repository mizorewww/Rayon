//
//  Card.swift
//  RayonDesign
//

import SwiftUI

/// A semi-transparent layered card floating over the translucent window body,
/// with a top-lit specular glass edge and soft ambient drop shadow.
struct RXCardBackground: View {
    var radius: CGFloat = RX.Radius.card
    var fill: Color = .rxSurface
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let isDark = colorScheme == .dark
        #if os(macOS)
            shape
                .fill(fill)
                .shadow(color: .black.opacity(isDark ? 0.24 : 0.06), radius: 12, x: 0, y: 4)
        #else
            shape
                .fill(.ultraThinMaterial)
                .overlay(shape.fill(fill))
                .shadow(color: .black.opacity(isDark ? 0.22 : 0.05), radius: 10, x: 0, y: 3)
        #endif
    }
}

/// Top-lit specular glass border drawn above clipped card content so inner fills
/// never obscure the card's rim.
struct RXCardBorder: View {
    var radius: CGFloat = RX.Radius.card
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(
                LinearGradient(
                    colors: [
                        Color.white.opacity(isDark ? 0.18 : 0.76),
                        Color.rxHairline,
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 0.75
            )
            .allowsHitTesting(false)
    }
}

public extension View {
    /// Places the view on a semi-transparent `surface` card with `radius-card` and `shadow-card`.
    /// - Parameter padding: inner padding, `space-4` by default; pass 8 for flush lists.
    func rxCard(padding: CGFloat = RX.Space.s4) -> some View {
        self
            .padding(padding)
            .background(RXCardBackground())
            .overlay(RXCardBorder())
    }

    /// Card chrome without inner padding, clipped to the card shape.
    func rxCardChrome(radius: CGFloat = RX.Radius.card) -> some View {
        clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .background(RXCardBackground(radius: radius))
            .overlay(RXCardBorder(radius: radius))
    }
}

/// Uppercase `caption-caps` label in `ink-secondary`.
public struct CapsLabel: View {
    let text: Text
    var color: Color = .rxInkSecondary

    public init(_ text: LocalizedStringResource, color: Color = .rxInkSecondary) {
        self.text = Text(text)
        self.color = color
    }

    /// For text that is data, such as a count or a name.
    public init(verbatim text: String, color: Color = .rxInkSecondary) {
        self.text = Text(verbatim: text)
        self.color = color
    }

    public var body: some View {
        text
            .textCase(.uppercase)
            .font(.rxCaption)
            .tracking(rxCapsTracking)
            .foregroundStyle(color)
            .lineLimit(1)
            // Narrow columns, like the menu-bar popover's, shrink a label
            // rather than cut it to "SYST…".
            .minimumScaleFactor(0.7)
    }
}

/// A card's head row: caption on the left, at most one control on the right.
public struct CardHead<Trailing: View>: View {
    let title: LocalizedStringResource
    let trailing: Trailing

    public init(_ title: LocalizedStringResource, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: RX.Space.s2) {
            CapsLabel(title)
            Spacer(minLength: RX.Space.s2)
            trailing
        }
        .frame(minHeight: RX.controlHeight)
    }
}

public extension CardHead where Trailing == EmptyView {
    init(_ title: LocalizedStringResource) {
        self.init(title) { EmptyView() }
    }
}

/// Small scale or source hint (`axis` style, `ink-tertiary`).
public struct HintText: View {
    let text: LocalizedStringResource
    public init(_ text: LocalizedStringResource) { self.text = text }
    public var body: some View {
        Text(text)
            .font(.rxAxis)
            .foregroundStyle(.rxInkTertiary)
            .lineLimit(1)
    }
}

/// One-sentence help text (`ink-secondary`, 11pt); `danger` when `isError`.
public struct HelpText: View {
    let text: Text
    let isError: Bool
    public init(_ text: LocalizedStringResource, isError: Bool = false) {
        self.text = Text(text)
        self.isError = isError
    }

    /// For text that is data, such as an error's own description.
    public init(verbatim text: String, isError: Bool = false) {
        self.text = Text(verbatim: text)
        self.isError = isError
    }

    public var body: some View {
        text
            .font(.rxHelp)
            .foregroundStyle(isError ? Color.rxDanger : Color.rxInkSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// 1px `hairline` divider.
public struct Hairline: View {
    let vertical: Bool
    public init(vertical: Bool = false) { self.vertical = vertical }
    public var body: some View {
        Rectangle()
            .fill(Color.rxHairline)
            .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
    }
}

/// Key-cap hint such as `⌘↩`.
public struct KeyHint: View {
    let text: String
    public init(_ text: String) { self.text = text }
    public var body: some View {
        Text(text)
            .font(.rxCaption)
            .foregroundStyle(.rxInkSecondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.rxSurfaceSunken))
    }
}
