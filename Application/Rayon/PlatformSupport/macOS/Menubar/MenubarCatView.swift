//
//  MenubarCatView.swift
//  Rayon
//

#if os(macOS)
    import AppKit

    /// The running cat of a menu bar item. Core Animation plays its steps: a
    /// new image of the button for each would have AppKit draw the whole item
    /// again, and once more for every other display's menu bar.
    final class MenubarCatView: NSView {
        private static let frames = (0 ... 4).compactMap { NSImage(named: "cat_frame_\($0)") }
        private static let lying = NSImage(named: "cat_frame_crash")
        static let size = frames.first?.size ?? .zero

        /// Seconds between the cat's steps; nil while the server does not
        /// answer, and the cat lies down.
        var stepInterval: TimeInterval? {
            didSet { if stepInterval != oldValue { run() } }
        }

        private let ink = CALayer()
        private let shape = CALayer()

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            layerContentsRedrawPolicy = .onSetNeedsDisplay
            ink.mask = shape
            layer?.addSublayer(ink)
            run()
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { nil }

        /// Seconds between the cat's steps for a CPU reading: the busier the
        /// server, the faster it runs.
        static func stepInterval(cpu: Double) -> TimeInterval {
            switch cpu {
            case ..<5: 1
            case ..<20: 0.5
            case ..<50: 0.25
            case ..<80: 0.1
            default: 0.05
            }
        }

        private func run() {
            shape.removeAllAnimations()
            shape.contents = (stepInterval == nil ? Self.lying : Self.frames.first)?.layerContents(forContentsScale: 2)
            guard let stepInterval else { return }
            let steps = CAKeyframeAnimation(keyPath: "contents")
            steps.values = Self.frames.map { $0.layerContents(forContentsScale: 2) }
            steps.calculationMode = .discrete
            steps.duration = stepInterval * Double(Self.frames.count)
            steps.repeatCount = .infinity
            steps.isRemovedOnCompletion = false
            shape.add(steps, forKey: "steps")
        }

        /// The clicks are the button's.
        override func hitTest(_: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            guard let button = superview as? NSButton, let cell = button.cell as? NSButtonCell else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            ink.frame = convert(cell.imageRect(forBounds: button.bounds), from: button)
            shape.frame = ink.bounds
            CATransaction.commit()
        }

        override var wantsUpdateLayer: Bool { true }

        /// Also as the menu bar turns light or dark.
        override func updateLayer() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            ink.backgroundColor = NSColor.labelColor.cgColor
            CATransaction.commit()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            needsDisplay = true
        }
    }

#endif
