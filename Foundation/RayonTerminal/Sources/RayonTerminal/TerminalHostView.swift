#if os(macOS)
    import AppKit
    import GhosttyTerminal
    import SwiftUI

    /// Where a page shows a terminal. A session has one native view, and two
    /// windows can both show its page: the view is in the one with the
    /// keyboard, and the other says so.
    public final class TerminalHostView: NSView {
        private let terminal: AppTerminalView
        /// The terminal came here from another window, whose page may have
        /// stopped it as it went.
        var didTakeOver: (() -> Void)?

        private lazy var note: NSTextField = {
            let note = NSTextField(labelWithString: String(localized: "Shown in another window", bundle: .module))
            note.isHidden = true
            note.translatesAutoresizingMaskIntoConstraints = false
            addSubview(note)
            NSLayoutConstraint.activate([
                note.centerXAnchor.constraint(equalTo: centerXAnchor),
                note.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            return note
        }()

        init(terminal: AppTerminalView) {
            self.terminal = terminal
            super.init(frame: .zero)
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(windowDidBecomeKey), name: NSWindow.didBecomeKeyNotification, object: nil)
            center.addObserver(self, selector: #selector(windowWillClose), name: NSWindow.willCloseNotification, object: nil)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { nil }

        override public func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            // Within a window the newest place has it: a split is made while
            // the page before it is still there.
            if terminal.window == nil || terminal.window === window || window.isKeyWindow { take() }
            needsLayout = true
        }

        override public func layout() {
            super.layout()
            if terminal.superview === self { terminal.frame = bounds }
            note.isHidden = terminal.window == nil || terminal.window === window
            let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            note.textColor = NSColor(TerminalSettings.shared.foregroundColor(dark: isDark)).withAlphaComponent(0.6)
        }

        override public func willRemoveSubview(_ subview: NSView) {
            super.willRemoveSubview(subview)
            if subview === terminal { needsLayout = true }
        }

        private func take() {
            guard terminal.superview !== self else { return }
            terminal.frame = bounds
            addSubview(terminal)
            needsLayout = true
        }

        private func takeOver() {
            guard let window, terminal.window !== window else { return }
            take()
            didTakeOver?()
        }

        @objc private func windowDidBecomeKey(_ note: Notification) {
            if note.object as? NSWindow === window { takeOver() }
        }

        /// The window that showed it is gone, and this one may not get the
        /// keyboard for a while.
        @objc private func windowWillClose(_ note: Notification) {
            guard let closing = note.object as? NSWindow, closing === terminal.window, closing !== window else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, window?.isVisible == true, terminal.window == nil || terminal.window === closing else { return }
                takeOver()
            }
        }
    }
#else
    import GhosttyTerminal
    import UIKit

    /// Where a page shows a terminal. A session has one native view, and its
    /// next place is made while the last is still there: the view goes to
    /// the newest, and the one that leaves takes nothing along.
    public final class TerminalHostView: UIView {
        private let terminal: UITerminalView

        init(terminal: UITerminalView) {
            self.terminal = terminal
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) { nil }

        override public func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, terminal.superview !== self else { return }
            terminal.frame = bounds
            addSubview(terminal)
        }

        override public func layoutSubviews() {
            super.layoutSubviews()
            if terminal.superview === self { terminal.frame = bounds }
        }
    }
#endif
