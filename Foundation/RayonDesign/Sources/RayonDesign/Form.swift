//
//  Form.swift
//  RayonDesign
//
//  Grouped settings forms: caps group label above a `surface` card whose rows are
//  separated by `hairline` dividers.
//

import SwiftUI

/// Stacks its children with a divider between each pair.
public struct RXDividedStack<Content: View>: View {
    let inset: CGFloat
    let content: Content

    public init(inset: CGFloat = 0, @ViewBuilder content: () -> Content) {
        self.inset = inset
        self.content = content()
    }

    public var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { children in
                ForEach(children) { child in
                    child
                    if child.id != children.last?.id {
                        Hairline().padding(.leading, inset)
                    }
                }
            }
        }
    }
}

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
