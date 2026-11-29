//
//  SettingsWindow+macOS.swift
//  Rayon
//
//  Settings' own window, as System Settings and the Mac's other apps have
//  one: ⌘,, Settings… in the app menu and every way into Settings in Rayon
//  open it. The window keeps its size and place, and Settings its page.
//

#if os(macOS)
    import AppKit
    import RayonModule
    import SwiftUI

    struct SettingsWindow: Scene {
        static let id = "settings"

        var body: some Scene {
            Window("Settings", id: Self.id) {
                GeometryReader { proxy in
                    SettingsView()
                        .tint(.rxAccent)
                        .environment(RayonStore.shared)
                        .background(SettingsWindowConfigurator())
                        .frame(width: proxy.size.width, height: proxy.size.height)
                }
            }
            .windowToolbarStyle(.unified)
            .defaultSize(width: 860, height: 640)
            .restorationBehavior(.disabled)
            // Settings… in the app menu opens it; the Window menu need not list it too.
            .commandsRemoved()
        }

        /// Whether `window` is the Settings window, by the identifier
        /// SwiftUI gives its scene's window.
        @MainActor static func contains(_ window: NSWindow) -> Bool {
            window.identifier?.rawValue.hasPrefix(id) == true
        }
    }

    /// Enforces Settings window minimum size directly on `NSWindow` (avoiding
    /// `.windowResizability(.contentMinSize)` full-window `NSHostingView.minSize()`
    /// passes on field edits), reveals the first cold open only after toolbar and
    /// key-window state settle on 120 Hz displays, and hides (`orderOut`) on close
    /// so reopening Settings is instantaneous without sidebar icon flicker.
    private struct SettingsWindowConfigurator: NSViewRepresentable {
        @MainActor
        private final class CloseDelegateProxy: NSObject, NSWindowDelegate {
            weak var forwardedDelegate: (any NSWindowDelegate)?

            func windowShouldClose(_ sender: NSWindow) -> Bool {
                guard AppDelegate.shared?.terminating != true else {
                    return forwardedDelegate?.windowShouldClose?(sender) ?? true
                }
                sender.orderOut(nil)
                AppDelegate.shared?.updateActivationPolicy()
                return false
            }

            override func responds(to aSelector: Selector!) -> Bool {
                if aSelector == #selector(NSWindowDelegate.windowShouldClose(_:)) {
                    return true
                }
                return super.responds(to: aSelector) || (forwardedDelegate?.responds(to: aSelector) ?? false)
            }

            override func forwardingTarget(for aSelector: Selector!) -> Any? {
                if let forwardedDelegate, forwardedDelegate.responds(to: aSelector) {
                    return forwardedDelegate
                }
                return super.forwardingTarget(for: aSelector)
            }
        }

        final class ProbeView: NSView {
            private let closeProxy = CloseDelegateProxy()
            private var didFinishInitialReveal = false

            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                configureWindow(initialAttach: window != nil && !didFinishInitialReveal)
            }

            func configureWindow(initialAttach: Bool = false) {
                guard let window else { return }
                window.contentMinSize = NSSize(width: 720, height: 480)
                window.standardWindowButton(.zoomButton)?.isEnabled = false
                window.collectionBehavior.insert(.fullScreenNone)
                if window.delegate !== closeProxy {
                    closeProxy.forwardedDelegate = window.delegate
                    window.delegate = closeProxy
                }
                if initialAttach {
                    didFinishInitialReveal = true
                    window.alphaValue = 0
                    DispatchQueue.main.async { [weak window] in
                        guard let window else { return }
                        window.layoutIfNeeded()
                        window.makeKeyAndOrderFront(nil)
                        window.alphaValue = 1
                    }
                }
            }
        }

        func makeNSView(context _: Context) -> ProbeView { ProbeView() }
        func updateNSView(_ view: ProbeView, context _: Context) { view.configureWindow() }
    }
#endif
