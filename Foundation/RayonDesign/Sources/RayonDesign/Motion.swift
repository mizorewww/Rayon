//
//  Motion.swift
//  RayonDesign
//
//  Smooth, GPU-friendly motion curves and modifiers that never trigger layout
//  twitching or lazy-scroll re-entrance flicker.
//

import SwiftUI

public extension Animation {
    /// Crisp tactile feedback for hover, focus, pills and row highlights.
    static let rxQuick = Animation.snappy(duration: 0.16)
    /// Interactive layout shifts: tabs, split panes, drawers and list mutations.
    static let rxMove = Animation.spring(response: 0.28, dampingFraction: 0.86)
    /// Staggered card and section entrance on initial page presentation.
    static let rxArrive = Animation.snappy(duration: 0.22)
}

// MARK: - Scroll-Safe Entrance Stagger

/// Per-page gate that allows staggered `.rxRise` animations during initial mount
/// and closes once the entrance window elapses (or an index has already appeared),
/// ensuring cells materialized later while scrolling render immediately at rest.
@MainActor
public final class RXStaggerGate {
    private var seenIndices = Set<Int>()
    private(set) var isClosed = false

    public init() {}

    func allowsEntrance(for index: Int) -> Bool {
        !isClosed && !seenIndices.contains(index)
    }

    func markSeen(_ index: Int) {
        seenIndices.insert(index)
    }

    func close() {
        isClosed = true
    }
}

private struct RXStaggerGateKey: EnvironmentKey {
    static let defaultValue: RXStaggerGate? = nil
}

extension EnvironmentValues {
    var rxStaggerGate: RXStaggerGate? {
        get { self[RXStaggerGateKey.self] }
        set { self[RXStaggerGateKey.self] = newValue }
    }
}

private struct RXStaggerScope: ViewModifier {
    @State private var gate = RXStaggerGate()

    func body(content: Content) -> some View {
        content
            .environment(\.rxStaggerGate, gate)
            .task {
                try? await Task.sleep(for: .milliseconds(380))
                gate.close()
            }
    }
}

private struct RXRise: ViewModifier {
    private static let maxStaggeredItems = 6

    let index: Int
    @State private var shown = false
    @Environment(\.rxStaggerGate) private var gate
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let skipEntrance = reduceMotion || index >= Self.maxStaggeredItems || !(gate?.allowsEntrance(for: index) ?? true)
        let visible = shown || skipEntrance
        content
            .compositingGroup()
            .opacity(visible ? 1 : 0)
            .offset(y: visible ? 0 : 5)
            .onAppear {
                guard !shown else { return }
                if skipEntrance {
                    shown = true
                    return
                }
                gate?.markSeen(index)
                withAnimation(.rxArrive.delay(Double(max(index, 0)) * 0.018)) {
                    shown = true
                }
            }
    }
}

// MARK: - Route Arrival & Tactile Card Hover

private struct RXPageTransition: ViewModifier {
    let yOffset: CGFloat
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let settled = appeared || reduceMotion
        content
            .opacity(settled ? 1 : 0)
            .offset(y: settled ? 0 : yOffset)
            .onAppear {
                guard !appeared else { return }
                if reduceMotion {
                    appeared = true
                } else {
                    withAnimation(.easeOut(duration: 0.18)) {
                        appeared = true
                    }
                }
            }
    }
}

private struct RXCardHover: ViewModifier {
    let hovered: Bool
    let radius: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .overlay(
                shape
                    .strokeBorder(Color.rxAccent.opacity(hovered ? 0.42 : 0), lineWidth: 1)
                    .allowsHitTesting(false)
            )
            .shadow(color: Color.rxAccent.opacity(hovered ? 0.10 : 0), radius: 14, x: 0, y: 6)
            .offset(y: hovered && !reduceMotion ? -1.5 : 0)
            .animation(.spring(response: 0.22, dampingFraction: 0.84), value: hovered)
    }
}

public extension View {
    /// Scopes staggered `.rxRise` animations to initial page appearance so lazy
    /// cells created while scrolling never flicker or replay entrance motion.
    func rxStaggerScope() -> some View {
        modifier(RXStaggerScope())
    }

    /// Glides content in with a subtle fade and 6pt rise during page entrance.
    func rxRise(_ index: Int = 0) -> some View {
        modifier(RXRise(index: index))
    }

    /// Immediate appear-only route settle with zero outgoing empty gap.
    /// Pass `yOffset: 0` for pages backed by AppKit `Table` or `Form`.
    func rxPageTransition(yOffset: CGFloat = 4) -> some View {
        modifier(RXPageTransition(yOffset: yOffset))
    }

    /// Tactile card hover feedback: luminous accent border, soft shadow bloom,
    /// and a 1.5pt GPU projection lift that never alters neighboring layout frames.
    func rxCardHover(_ hovered: Bool, radius: CGFloat = RX.Radius.card) -> some View {
        modifier(RXCardHover(hovered: hovered, radius: radius))
    }
}
