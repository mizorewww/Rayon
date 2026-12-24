//
//  Layout.swift
//  RayonDesign
//

import SwiftUI

#if os(macOS)
    import AppKit

    /// The translucent window backdrop: the desktop shows through, blurred.
    public struct RXWindowBackground: NSViewRepresentable {
        public init() {}

        public func makeNSView(context _: Context) -> NSVisualEffectView {
            let view = NSVisualEffectView()
            view.material = .underWindowBackground
            view.blendingMode = .behindWindow
            view.state = .followsWindowActiveState
            return view
        }

        public func updateNSView(_: NSVisualEffectView, context _: Context) {}
    }

#endif

/// Wraps children onto new lines (toggle chips, tags).
public struct RXFlowLayout: Layout {
    let spacing: CGFloat
    let alignment: HorizontalAlignment

    public init(spacing: CGFloat = 6, alignment: HorizontalAlignment = .leading) {
        self.spacing = spacing
        self.alignment = alignment
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    public func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x: CGFloat
            switch alignment {
            case .trailing: x = bounds.maxX - row.width
            case .center: x = bounds.minX + (bounds.width - row.width) / 2
            default: x = bounds.minX
            }
            for index in row.indices {
                let size = size(of: subviews[index], width: bounds.width)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    /// One wider than a whole row gets the row's width, and wraps its text.
    private func size(of subview: LayoutSubview, width: CGFloat) -> CGSize {
        let ideal = subview.sizeThatFits(.unspecified)
        return ideal.width > width ? subview.sizeThatFits(ProposedViewSize(width: width, height: nil)) : ideal
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = size(of: subviews[index], width: width)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if needed > width, !current.indices.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}

// MARK: - Lists

public extension View {
    /// Inset-grouped lists on `window`, rows on `surface` cards, `accent` tint.
    func rxGroupedList() -> some View {
        scrollContentBackground(.hidden)
            .background(RXBackdrop().ignoresSafeArea())
            .tint(.rxAccent)
    }

    /// A list row on a frosted semi-transparent `surface`.
    func rxListRow() -> some View {
        #if os(macOS)
            listRowBackground(Rectangle().fill(Color.rxSurface))
        #else
            listRowBackground(
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .overlay(Color.rxSurface)
            )
        #endif
    }

    /// For buttons that share a form's row with something else. On the iPhone
    /// and iPad a tap on the row would press every plain one in it, and a
    /// label the row measures without a width loses its title and swells it.
    @ViewBuilder func rxFormButtons() -> some View {
        #if os(iOS)
            buttonStyle(.bordered)
                .labelStyle(InlineLabelStyle())
        #else
            self
        #endif
    }
}

#if os(iOS)
    private struct InlineLabelStyle: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: RX.Space.s1) {
                configuration.icon
                configuration.title
            }
        }
    }
#endif

/// Caps section header for grouped lists.
public struct RXSectionHeader: View {
    let title: LocalizedStringResource
    public init(_ title: LocalizedStringResource) { self.title = title }
    public var body: some View {
        CapsLabel(title)
            .textCase(nil)
    }
}

/// The page backdrop: the translucent window on the Mac; on iOS, where the desktop
/// cannot show through, a soft tinted gradient that the frosted cards blur.
public struct RXBackdrop: View {
    public init() {}

    public var body: some View {
        #if os(macOS)
            RXWindowBackground()
        #else
            ZStack {
                Color.rxWindow
                LinearGradient(
                    colors: [Color.rxAccent.opacity(0.12), .clear, Color.rxSeries2.opacity(0.10)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        #endif
    }
}
