//
//  StatusItem.swift
//  Rayon
//
//  Native AppKit NSStatusItem + NSPopover + NSHostingController.
//

#if os(macOS)
    import AppKit
    import Combine
    import RayonModule
    import MachineStatus
    import MachineStatusView
    import SwiftUI

    @MainActor
    final class MenubarStatusItem: NSObject, Identifiable, NSPopoverDelegate {
        nonisolated let id: UUID = .init()

        let machine: RDMachine
        let session: MonitorSession

        var cancellables = Set<AnyCancellable>()

        private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        private let frames: [NSImage]
        private let idleFrame: NSImage?
        private var popover: NSPopover?
        /// What the popover shows. A closed popover would go on drawing the
        /// session's rounds, so they reach it only while it is open.
        private let presented: MonitorSession
        private var outsideClickMonitor: Any?

        private var frameIndex = 0
        private var stepTimer: Timer?

        static let frameNames = (0 ... 4).map { "cat_frame_\($0)" }
        static let crashFrameName = "cat_frame_crash"

        init(machine: RDMachine, session: MonitorSession) {
            self.machine = machine
            self.session = session
            presented = .mirror(of: session)
            frames = Self.frameNames.compactMap { name in
                guard let img = NSImage(named: name) else { return nil }
                img.isTemplate = true
                return img
            }
            if let crash = NSImage(named: Self.crashFrameName) {
                crash.isTemplate = true
                idleFrame = crash
            } else {
                idleFrame = nil
            }

            super.init()

            if let button = statusItem.button {
                button.target = self
                button.action = #selector(statusButtonClicked)
                button.sendAction(on: [.leftMouseUp, .rightMouseUp])
                button.imagePosition = .imageLeading
                button.image = idleFrame
                AppSettings.serverRedaction.publisher
                    .sink { button.toolTip = machine.name(shownBy: $0) }
                    .store(in: &cancellables)
            }

            observeSession()
        }

        @objc private func statusButtonClicked() {
            if NSApp.currentEvent?.type == .rightMouseUp || NSEvent.modifierFlags.contains(.control) {
                showContextMenu()
            } else {
                togglePopover()
            }
        }

        private func showContextMenu() {
            closePopover()
            let menu = NSMenu()
            menu.addItem(withTitle: String(localized: "Open Rayon"), action: #selector(openMainApp), keyEquivalent: "").target = self
            menu.addItem(.separator())
            menu.addItem(withTitle: String(localized: "Quit Rayon"), action: #selector(quitApp), keyEquivalent: "q").target = self
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        }

        @objc private func openMainApp() {
            MainWindow.show()
        }

        @objc private func quitApp() {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.terminate(nil)
        }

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

        /// Called once per monitor round. `cpu` is nil while the server does
        /// not answer: the cat lies down and its step timer stops. Otherwise
        /// the timer runs at the pace of the latest reading, replaced only
        /// when that pace changes.
        func updateDisplay(title: String, cpu: Double?) {
            guard let button = statusItem.button else { return }
            if title.isEmpty {
                button.attributedTitle = NSAttributedString(string: "")
            } else {
                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = .right
                paragraph.maximumLineHeight = 10
                paragraph.minimumLineHeight = 10
                button.attributedTitle = NSAttributedString(
                    string: title,
                    attributes: [
                        .font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium),
                        .paragraphStyle: paragraph,
                        .baselineOffset: -5,
                    ]
                )
            }
            guard let cpu, !frames.isEmpty else {
                stopStepping()
                button.image = idleFrame
                return
            }
            let interval = Self.stepInterval(cpu: cpu)
            guard stepTimer?.timeInterval != interval else { return }
            stopStepping()
            let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.step() }
            }
            // A tenth of slack lets the system coalesce the wakeups.
            timer.tolerance = interval / 10
            RunLoop.main.add(timer, forMode: .common)
            stepTimer = timer
            step()
        }

        private func step() {
            frameIndex = (frameIndex + 1) % frames.count
            statusItem.button?.image = frames[frameIndex]
        }

        private func stopStepping() {
            stepTimer?.invalidate()
            stepTimer = nil
        }

        func updatePopover() {
            if popover?.isShown == true { presented.syncPresentation(from: session) }
        }

        func togglePopover() {
            if let popover, popover.isShown {
                closePopover()
                return
            }
            if popover == nil {
                let content = MenubarPopoverView(session: presented) { [weak self] in
                    self?.closeThisItem()
                } dismiss: { [weak self] in
                    self?.closePopover()
                }

                let hosting = NSHostingController(rootView: content)
                let pop = NSPopover()
                pop.behavior = .transient
                pop.contentSize = NSSize(width: MenubarPopoverView.width, height: 610)
                pop.contentViewController = hosting
                pop.delegate = self
                popover = pop
            }
            guard let popover, let button = statusItem.button else { return }
            presented.syncPresentation(from: session)
            popover.appearance = NSApp.appearance
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .maxY)
            outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.closePopover()
                }
            }
        }

        func closePopover() {
            popover?.performClose(nil)
            stopWatchingOutsideClicks()
        }

        nonisolated func popoverDidShow(_: Notification) {
            MainActor.assumeIsolated {
                popover?.contentViewController?.view.window?.makeFirstResponder(nil)
            }
        }

        nonisolated func popoverDidClose(_: Notification) {
            MainActor.assumeIsolated {
                stopWatchingOutsideClicks()
            }
        }

        private func stopWatchingOutsideClicks() {
            if let outsideClickMonitor {
                NSEvent.removeMonitor(outsideClickMonitor)
                self.outsideClickMonitor = nil
            }
        }

        func closeThisItem() {
            stopStepping()
            closePopover()
            NSStatusBar.system.removeStatusItem(statusItem)
            MonitorCenter.shared.release(session)
            cancellables.removeAll()
            MenubarTool.shared.remove(menubarItem: id)
        }
    }

    struct MenubarPopoverView: View {
        @ObservedObject var session: MonitorSession
        @AppSetting(AppSettings.serverRedaction) private var redaction
        let remove: () -> Void
        let dismiss: () -> Void

        static let width: CGFloat = 380

        var body: some View {
            VStack(spacing: 0) {
                header
                    .padding(.horizontal, RX.Space.s4)
                    .padding(.vertical, RX.Space.s3)
                Hairline()
                ScrollView {
                    VStack(spacing: RX.Space.s3) {
                        if session.hasFigures {
                            SystemCard(session: session)
                            ProcessorCard(session: session)
                            MemoryCard(session: session)
                            HStack(spacing: RX.Space.s3) {
                                ThroughputCard(session: session, direction: .receive, height: 128)
                                ThroughputCard(session: session, direction: .transmit, height: 128)
                            }
                            NetworkCard(session: session)
                            DiskCard(session: session)
                            GraphicsCard(session: session)
                        } else {
                            MonitorPlaceholder(session: session)
                        }
                    }
                    .padding(RX.Space.s3)
                }
                .scrollContentBackground(.hidden)
                .frame(height: 560)
            }
            .frame(width: Self.width)
        }

        var header: some View {
            let system = session.status.system
            let hostname = redaction == .all || system.hostname == session.machine.name ? "" : system.hostname
            let facts = [hostname, system.releaseName, system.uptimeSec > 0 ? String(localized: "up \(RXFormat.duration(system.uptimeSec))") : ""]
                .filter { !$0.isEmpty }
            return HStack(alignment: .center, spacing: RX.Space.s2) {
                VStack(alignment: .leading, spacing: 2) {
                    RedactableText(session.machine.name, redacted: redaction == .all)
                        .font(.rxBodyStrong)
                        .foregroundStyle(.rxInk)
                        .lineLimit(1)
                    if !facts.isEmpty {
                        Text(facts.joined(separator: " · "))
                            .font(.rxHelp)
                            .foregroundStyle(.rxInkSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: RX.Space.s2)
                // The main window's tools, the desktop too, through the same
                // actions: a UU device's terminal and streams ride on its open
                // desktop's connection there as anywhere.
                ForEach(ServerTool.available(for: session.machine).filter { $0 != .editor }) { tool in
                    Button {
                        dismiss()
                        MainWindow.show()
                        tool.show(session.machine.id)
                    } label: {
                        Label(tool.help, systemImage: tool.systemImage)
                            .labelStyle(.iconOnly)
                    }
                    .buttonStyle(.borderless)
                    .focusEffectDisabled()
                    .help(tool.help)
                    .accessibilityLabel(tool.help)
                }
                Hairline(vertical: true)
                    .frame(height: 16)
                Button(action: remove) {
                    Label("Remove from Menu Bar", systemImage: "xmark")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .focusEffectDisabled()
                .help("Remove from Menu Bar")
                .accessibilityLabel("Remove from Menu Bar")
            }
        }
    }

#endif
