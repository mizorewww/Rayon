import Foundation

/// Coalesces rapid changes to one setting (a dragged slider, a held stepper)
/// into a single `UndoManager` group without installing global process-wide
/// `NotificationCenter` observers.
@MainActor
public final class SettingUndoRun {
    public static let shared = SettingUndoRun()

    private static let pause: Duration = .seconds(1)

    private weak var manager: UndoManager?
    private var key: String?
    private var last: ContinuousClock.Instant?
    private var start: (any Equatable)?
    private var alone = false
    private var registering = false
    private var activeObservers: [NSObjectProtocol] = []

    private init() {}

    public func record<Value: Equatable>(_ key: String, from old: Value, to new: Value, on manager: UndoManager, register: () -> Void) {
        let now = ContinuousClock.now
        let continues = !manager.isUndoing && !manager.isRedoing && manager.canUndo
            && manager === self.manager && key == self.key
            && last.map { now - $0 < Self.pause } ?? false
        if continues, alone, (start as? Value) == new, manager.groupingLevel == 0 {
            manager.undo()
            return
        }
        if !continues {
            end()
            alone = manager.groupingLevel == 0
            registering = true
            if alone {
                let groupsByEvent = manager.groupsByEvent
                manager.groupsByEvent = false
                manager.beginUndoGrouping()
                register()
                manager.endUndoGrouping()
                manager.groupsByEvent = groupsByEvent
            } else {
                register()
            }
            registering = false
            start = old
        }
        if manager.isUndoing || manager.isRedoing {
            end()
        } else {
            if self.manager !== manager {
                observe(manager)
            }
            self.manager = manager
            self.key = key
            last = now
        }
    }

    private func observe(_ target: UndoManager) {
        removeObservers()
        let names: [Notification.Name] = [.NSUndoManagerDidOpenUndoGroup, .NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange]
        activeObservers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: target, queue: nil) { [weak self] _ in
                guard Thread.isMainThread else { return }
                MainActor.assumeIsolated {
                    guard let self, !self.registering else { return }
                    self.end()
                }
            }
        }
    }

    private func removeObservers() {
        for observer in activeObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        activeObservers.removeAll()
    }

    /// Ends the current coalesced undo run and detaches any active `UndoManager` observer.
    public func end() {
        removeObservers()
        manager = nil
        key = nil
        last = nil
        start = nil
        alone = false
    }
}
