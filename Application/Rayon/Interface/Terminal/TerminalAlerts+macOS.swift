//
//  TerminalAlerts+macOS.swift
//  Rayon
//
//  Tells the person that a terminal they are not looking at rang its bell or
//  ended: a number on the Dock icon, a sound, a notification, as Settings ›
//  Notifications says.
//

#if os(macOS)
    import AppKit
    import Combine
    import RayonModule
    import UserNotifications

    @MainActor
    final class TerminalAlerts: NSObject, UNUserNotificationCenterDelegate {
        static let shared = TerminalAlerts()

        /// The terminals that asked for attention since they were last seen.
        private var waiting: Set<TerminalContext.ID> = [] {
            didSet { if waiting != oldValue { updateBadge() } }
        }

        private var subscriptions: Set<AnyCancellable> = []

        func start() {
            UNUserNotificationCenter.current().delegate = self
            TerminalManager.shared.onAlert = { [weak self] in self?.alert($0, $1) }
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
            AppSettings.alertsBadgeDock.publisher
                .sink { [weak self] _ in MainActor.assumeIsolated { self?.updateBadge() } }
                .store(in: &subscriptions)
        }

        private var inSight: Set<TerminalContext.ID> {
            guard NSApp.isActive, let front = AppRouter.shared.terminalInFront else { return [] }
            return Set(TerminalManager.shared.visiblePanes(for: front).map(\.id))
        }

        private func settle() {
            guard !waiting.isEmpty else { return }
            let seen = waiting.subtracting(TerminalManager.shared.sessionContexts.map(\.id)).union(waiting.intersection(inSight))
            guard !seen.isEmpty else { return }
            waiting.subtract(seen)
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: seen.map(\.uuidString))
        }

        private func alert(_ context: TerminalContext, _ alert: TerminalManager.Alert) {
            guard !inSight.contains(context.id) else { return }
            waiting.insert(context.id)
            if AppSettings.alertsPlaySound.value { NSSound.beep() }
            if AppSettings.alertsNotify.value { notify(context, alert) }
        }

        private func updateBadge() {
            NSApp.dockTile.badgeLabel = waiting.isEmpty || !AppSettings.alertsBadgeDock.value ? nil : waiting.count.formatted()
        }

        /// One notification per terminal: a later one replaces it.
        private func notify(_ context: TerminalContext, _ alert: TerminalManager.Alert) {
            let content = UNMutableNotificationContent()
            content.title = AppSettings.serverRedaction.value == .all ? "Rayon" : context.displayName
            let title = context.tabTitle(number: nil)
            content.body = switch alert {
            case .bell: String(localized: "“\(title)” rang its bell.")
            case .ended: String(localized: "“\(title)” ended.")
            }
            let request = UNNotificationRequest(identifier: context.id.uuidString, content: content, trigger: nil)
            Task { try? await UNUserNotificationCenter.current().add(request) }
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
