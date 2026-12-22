//
//  TerminalAlertCenter+macOS.swift
//  Rayon
//
//  Tells the person what happened in a terminal they are not looking at: a
//  number on the Dock icon, a sound, a notification, as Settings ›
//  Notifications says for each event.
//

#if os(macOS)
    import AppKit
    import Combine
    import RayonModule
    import UserNotifications

    @MainActor
    final class TerminalAlertCenter: NSObject, UNUserNotificationCenterDelegate {
        static let shared = TerminalAlertCenter()

        /// The terminals counted on the Dock icon until they are seen.
        private var waiting: Set<TerminalContext.ID> = [] {
            didSet { if waiting != oldValue { updateBadge() } }
        }

        /// The terminals with a notification up.
        private var notified: Set<TerminalContext.ID> = []
        private var subscriptions: Set<AnyCancellable> = []

        func start() {
            UNUserNotificationCenter.current().delegate = self
            TerminalManager.shared.onEvent = { [weak self] in self?.tell(of: $1, in: $0, message: $2) }
            TerminalManager.shared.onSeen = { [weak self] in self?.forget([$0.id]) }
            // Anything that can bring a waiting terminal into sight, or end it.
            Publishers.Merge3(
                AppRouter.shared.$route.map { _ in () },
                TerminalManager.shared.$sessionContexts.map { _ in () },
                NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification).map { _ in () }
            )
            // Both publish before they change.
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in MainActor.assumeIsolated { self?.settle() } }
            .store(in: &subscriptions)
        }

        private var inSight: Set<TerminalContext.ID> {
            guard NSApp.isActive, MainWindow.ordinaryWindows.contains(where: \.isVisible),
                  let front = AppRouter.shared.terminalInFront else { return [] }
            return Set(TerminalManager.shared.visiblePanes(for: front).map(\.id))
        }

        private func settle() {
            let told = waiting.union(notified)
            guard !told.isEmpty else { return }
            forget(told.subtracting(TerminalManager.shared.sessionContexts.map(\.id)).union(told.intersection(inSight)))
        }

        private func forget(_ seen: Set<TerminalContext.ID>) {
            guard !seen.isDisjoint(with: waiting.union(notified)) else { return }
            waiting.subtract(seen)
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: notified.intersection(seen).map(\.uuidString))
            notified.subtract(seen)
        }

        private func tell(of event: TerminalEvent, in context: TerminalContext, message: String?) {
            // A closed terminal runs on for a moment, in case it is taken back.
            guard TerminalManager.shared.sessionContexts.contains(context), !inSight.contains(context.id) else { return }
            let alerts = AppSettings.alerts(for: event).value
            if alerts.contains(.dockBadge) { waiting.insert(context.id) }
            if alerts.contains(.sound) { Self.playSound() }
            if alerts.contains(.notification) { notify(context, event, message: message) }
        }

        /// The system's sounds, by the names NSSound knows them by.
        static let sounds: [String] = {
            let files = (try? FileManager.default.contentsOfDirectory(atPath: "/System/Library/Sounds")) ?? []
            return files.map { ($0 as NSString).deletingPathExtension }.sorted()
        }()

        static func playSound() {
            if let sound = NSSound(named: AppSettings.alertSound.value) {
                sound.play()
            } else {
                NSSound.beep()
            }
        }

        private func updateBadge() {
            NSApp.dockTile.badgeLabel = waiting.isEmpty ? nil : waiting.count.formatted()
        }

        /// One notification per terminal: a later one replaces it. The first
        /// ever asks macOS for the permission.
        private func notify(_ context: TerminalContext, _ event: TerminalEvent, message: String?) {
            let content = UNMutableNotificationContent()
            content.title = AppSettings.serverRedaction.value == .all ? "Rayon" : context.displayName
            let title = context.tabTitle(number: nil)
            content.body = switch event {
            case .bell: String(localized: "“\(title)” rang its bell.")
            case .commandFinished: String(localized: "A command in “\(title)” finished.")
            case .commandFailed: String(localized: "A command in “\(title)” failed.")
            case .message: message ?? title
            case .connectionLost: String(localized: "“\(title)” lost its connection.")
            }
            notified.insert(context.id)
            let request = UNNotificationRequest(identifier: context.id.uuidString, content: content, trigger: nil)
            Task {
                let center = UNUserNotificationCenter.current()
                guard (try? await center.requestAuthorization(options: [.alert])) == true else { return }
                try? await center.add(request)
            }
        }

        nonisolated func userNotificationCenter(_: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
            let id = UUID(uuidString: response.notification.request.identifier)
            await MainActor.run {
                MainWindow.show()
                if let id, TerminalManager.shared.sessionContexts.contains(where: { $0.id == id }) {
                    AppRouter.shared.route = .terminal(id)
                }
            }
        }

        /// Rayon in front, on another page: the notification still shows.
        nonisolated func userNotificationCenter(_: UNUserNotificationCenter, willPresent _: UNNotification) async -> UNNotificationPresentationOptions {
            .banner
        }
    }
#endif
