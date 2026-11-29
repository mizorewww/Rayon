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
    /// passes on field edits) and disables Zoom / full-screen per macOS HIG.
    private struct SettingsWindowConfigurator: NSViewRepresentable {
        final class ProbeView: NSView {
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                configureWindow()
            }

            func configureWindow() {
                guard let window else { return }
                window.contentMinSize = NSSize(width: 720, height: 480)
                window.standardWindowButton(.zoomButton)?.isEnabled = false
                window.collectionBehavior.insert(.fullScreenNone)
            }
        }

        func makeNSView(context _: Context) -> ProbeView { ProbeView() }
        func updateNSView(_ view: ProbeView, context _: Context) { view.configureWindow() }
    }
#endif
