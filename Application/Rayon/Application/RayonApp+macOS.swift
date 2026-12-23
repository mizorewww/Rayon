//
//  RayonApp+macOS.swift
//  Rayon
//

#if os(macOS)
    import AppKit
    import Combine
    import RayonModule
    import RayonTerminal
    import SwiftUI

    extension RayonApp {
        /// The Mac's answers to the dialogs RayonModule asks for.
        @MainActor static func installPlatformHandlers() {
            PortForwardBackend.shared.onError = { Indicator.error($0) }
            FileTransferManager.shared.onError = { Indicator.error($0) }
            FileTransferManager.shared.onConfirm = { message, completion in
                Indicator.confirm(message: "\(message)", confirmation: completion)
            }
            FileTransferManager.shared.onAutoOpen = { context in
                if AppRouter.shared.route != .editor(context.id) {
                    AppRouter.shared.route = .transfer(context.id)
                }
            }
            HostKeyTrust.prompt = { await Indicator.confirm($0) }
        }
    }

    /// The main window: the sidebar and the page it routes to.
    struct RootView: View {
        @Environment(\.openWindow) private var openWindow

        var body: some View {
            MainView()
                .onAppear {
                    AppRouter.shared.openWindow = openWindow
                    if let problem = RayonStore.shared.launchProblem { Indicator.error(problem) }
                }
        }
    }

    enum MainWindow {
        static let minimumSize = CGSize(width: 940, height: 600)

        /// The main windows: not Settings, popovers or the status bar's.
        @MainActor static var ordinaryWindows: [NSWindow] {
            NSApp.windows.filter { window in
                window.canBecomeMain && !window.className.contains("NSPopover") && !window.className.contains("NSStatusBar")
                    && !SettingsWindow.contains(window)
            }
        }

        /// A sheet, a modal panel or an alert is up: the window's own
        /// shortcuts wait for it.
        @MainActor static var isShowingSheetOrModal: Bool {
            if NSApp.modalWindow != nil { return true }
            return ordinaryWindows.contains { window in
                window.attachedSheet != nil || window.contentViewController?.presentedViewControllers?.isEmpty == false
            }
        }

        @MainActor static func show() {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            if let window = ordinaryWindows.first {
                window.makeKeyAndOrderFront(nil)
            }
        }
    }

    @MainActor
    class AppDelegate: NSObject, NSApplicationDelegate {
        private(set) static var shared: AppDelegate!
        private var shortcutMonitor: Any?
        private var windowObservers: [NSObjectProtocol] = []

        override init() {
            super.init()
            AppDelegate.shared = self
        }

        func applicationDidFinishLaunching(_: Notification) {
            SettingsEffects.start()
            TerminalAlertCenter.shared.start()
            installShortcutMonitor()
            installWindowPolicyObservers()
            MenubarTool.shared.restore()
            updateActivationPolicy()

            #if DEBUG
                runPreviewHooks()
            #endif
        }

        func applicationWillTerminate(_: Notification) {
            // A setting changed just before ⌘Q is still waiting out its pause.
            TerminalSettings.shared.flush()
            if relaunches {
                // Two instances must never share the store, CloudKit, the
                // status item or UU sessions, and this one is still running
                // here. The shell outlives it, waits for it to exit, and only
                // then opens the new one.
                let relaunch = Process()
                relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
                relaunch.arguments = [
                    "-c", #"while kill -0 "$1" 2>/dev/null; do sleep 0.1; done; exec /usr/bin/open -n "$2""#,
                    "sh", String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath,
                ]
                do { try relaunch.run() } catch { Logger.app.errorFile("relaunch failed: \(error)") }
            }
        }

        /// Whether the quit going ahead, or being asked about, opens Rayon
        /// again once this instance has exited. Each quit request that is
        /// not refused outright sets it, and declining clears it, so a
        /// restart never carries over to a later ⌘Q.
        private var relaunches = false
        /// True only while `restart()` asks to quit.
        private var restarting = false

        /// Quits, asking first as ⌘Q does, and opens Rayon again.
        func restart() {
            restarting = true
            NSApp.terminate(nil)
            restarting = false
        }

        private func installWindowPolicyObservers() {
            let names: [Notification.Name] = [
                NSWindow.didBecomeKeyNotification,
                NSWindow.willCloseNotification,
                NSWindow.didMiniaturizeNotification,
                NSWindow.didDeminiaturizeNotification,
            ]
            for name in names {
                windowObservers.append(
                    NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                        MainActor.assumeIsolated {
                            self?.updateActivationPolicy()
                        }
                    }
                )
            }
        }

        func updateActivationPolicy() {
            guard !terminating else { return }
            let hasVisibleWindow = (MainWindow.ordinaryWindows + NSApp.windows.filter(SettingsWindow.contains))
                .contains { $0.isVisible || $0.isMiniaturized }
            let accessory = !hasVisibleWindow && MenubarTool.shared.hasCat
            let policy: NSApplication.ActivationPolicy = accessory ? .accessory : .regular
            if NSApp.activationPolicy() != policy {
                NSApp.setActivationPolicy(policy)
            }
        }

        private func installShortcutMonitor() {
            guard shortcutMonitor == nil else { return }
            shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                self?.refreshMenus(for: event)
                guard let self, self.handleShortcut(event) else { return event }
                return nil
            }
        }

        /// SwiftUI brings a menu up to date when it opens, and no sooner:
        /// keys would still reach the items it had then, and ⌘1 go Home
        /// instead of to the terminal just opened.
        private func refreshMenus(for event: NSEvent) {
            guard !event.modifierFlags.isDisjoint(with: [.command, .control, .function]) else { return }
            for menu in NSApp.mainMenu?.items.compactMap(\.submenu) ?? [] {
                menu.delegate?.menuNeedsUpdate?(menu)
            }
        }

        /// Keys pressed in a main window or its sheet, before any view has them.
        private func handleShortcut(_ event: NSEvent) -> Bool {
            guard NSApp.modalWindow == nil, let menu = NSApp.mainMenu,
                  let window = event.window ?? NSApp.keyWindow,
                  // A sheet can have one of its own.
                  sequence(first: window, next: \.sheetParent).contains(where: MainWindow.ordinaryWindows.contains),
                  var keys = KeyCombination(event)
            else { return false }
            let shortcuts = AppSettings.shortcuts.value
            var event = event
            // + shares its key with =, and ⌘+ is pressed without Shift; a menu
            // item with + does not take that press.
            if keys == "super+=", shortcuts.commands(using: keys, on: .every, includingDefaults: true).isEmpty, let plus = event.typing("+") {
                event = plus
                keys = "super++"
            }
            // ⌘⌫ in a text field is for its text, not for what is chosen on
            // the page.
            if keys == shortcuts[.deleteSelection], let text = window.firstResponder as? NSTextView, text.isEditable {
                text.keyDown(with: event)
                return true
            }
            if keys == shortcuts[.newTerminal] || keys == shortcuts[.closeTab] {
                // A sheet keeps them from the page behind it, and holding
                // the keys down is still one press.
                if MainWindow.isShowingSheetOrModal || event.isARepeat { return true }
                if keys == shortcuts[.newTerminal] {
                    AppRouter.shared.newTerminal()
                } else if AppRouter.shared.launcher != nil {
                    AppRouter.shared.closeLauncher()
                } else {
                    AppRouter.shared.closeTabInFront()
                }
                return true
            }
            guard window.sheetParent == nil else { return false }
            // The terminal view sees key equivalents before the menu bar and
            // claims Ghostty's own bindings for them (⌘D splits, ⌘1 goes to a
            // tab, ⌘+ resizes one surface, ⌘, opens its config), which Rayon
            // does itself. The app menu's and the Terminal menu's shortcuts
            // get the first chance instead, and so do every command's keys,
            // which may have been changed to Ghostty's; Edit's stay with the
            // terminal.
            let isCommand = AppRouter.shared.terminalInFront != nil
                && !shortcuts.commands(using: keys, on: .terminal, includingDefaults: true).isEmpty
            let first = isCommand ? [menu] : [menu.items.first, menu.item(withTitle: String(localized: "Terminal"))].compactMap(\.?.submenu)
            return first.contains { $0.performKeyEquivalent(with: event) }
        }

        private var quitConfirmed = false
        private var quitAsked = false
        private(set) var terminating = false

        func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
            if quitConfirmed {
                terminating = true
                return .terminateNow
            }
            // Refused while the question is up: it stays the one asked,
            // restart or not, and its answer decides.
            if quitAsked, MainWindow.isShowingSheetOrModal {
                return .terminateCancel
            }
            quitAsked = false
            relaunches = restarting

            let terminals = !TerminalManager.shared.sessionContexts.isEmpty
            let kept = TerminalManager.shared.sessionContexts.filter(\.machine.isUURemoteDevice).count
            let terminalConsequence = switch kept {
            case 0: String(localized: "Open terminal sessions will be closed.")
            case TerminalManager.shared.sessionContexts.count: String(localized: "UU Remote sessions keep running on their devices, to resume next time.")
            default: String(localized: "SSH sessions will be closed; UU Remote sessions keep running on their devices, to resume next time.")
            }
            let unsaved = EditorCenter.shared.workspaces.contains(where: \.hasUnsavedChanges)
            Logger.app.infoFile("quit requested: terminals \(terminals), unsaved \(unsaved)")
            guard terminals || unsaved else {
                terminating = true
                return .terminateNow
            }
            if !AppSettings.confirmsClosingSession.value, !unsaved {
                terminating = true
                TerminalManager.shared.closeAll()
                return .terminateNow
            }
            let consequences = [
                unsaved ? String(localized: "Unsaved changes in the editor will be lost.") : nil,
                terminals ? terminalConsequence : nil,
            ]
            quitAsked = true
            Indicator.confirm(
                message: "Quit Rayon?",
                informative: "\(consequences.compactMap { $0 }.joined(separator: " "))",
                confirmTitle: unsaved ? "Discard Changes and Quit" : "Quit",
                destructive: true,
                skippable: !unsaved
            ) { confirmed in
                MainActor.assumeIsolated {
                    self.quitAsked = false
                    guard confirmed else {
                        self.relaunches = false
                        return
                    }
                    self.quitConfirmed = true
                    self.terminating = true
                    TerminalManager.shared.closeAll()
                    NSApp.terminate(nil)
                }
            }
            return .terminateCancel
        }
    }

    private extension NSEvent {
        /// The same press, were `character` on its key.
        func typing(_ character: String) -> NSEvent? {
            NSEvent.keyEvent(
                with: type, location: locationInWindow, modifierFlags: modifierFlags, timestamp: timestamp,
                windowNumber: windowNumber, context: nil, characters: character, charactersIgnoringModifiers: character,
                isARepeat: isARepeat, keyCode: keyCode
            )
        }
    }

#endif
