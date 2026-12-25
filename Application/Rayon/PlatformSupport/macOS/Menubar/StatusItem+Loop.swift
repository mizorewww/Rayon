//
//  StatusItem+Loop.swift
//  Rayon
//

#if os(macOS)
    import Combine
    import MachineStatus
    import MachineStatusView
    import RayonModule
    import SwiftUI

    extension MenubarStatusItem {
        @MainActor func observeSession() {
            // One update per published round, phase or setting change; no polling.
            session.$snapshot
                .combineLatest(session.$phase, AppSettings.menuBarIcon.publisher, AppSettings.menuBarShowsTraffic.publisher)
                .receive(on: RunLoop.main)
                .sink { [weak self] snapshot, phase, icon, showsTraffic in
                    MainActor.assumeIsolated {
                        self?.refresh(status: snapshot.status, phase: phase, icon: icon, showsTraffic: showsTraffic)
                    }
                }
                .store(in: &cancellables)

            RayonStore.shared.machinesDeleted
                .receive(on: RunLoop.main)
                .sink { [weak self] removedIDs in
                    MainActor.assumeIsolated {
                        guard let self, removedIDs.contains(self.machine.id) else { return }
                        self.closeThisItem()
                    }
                }
                .store(in: &cancellables)
        }

        @MainActor func refresh(status: ServerStatus, phase: MonitorSession.Phase, icon: MenuBarIcon, showsTraffic: Bool) {
            let reachable = phase.hasFigures && status.hasData
            var title = ""
            if reachable, showsTraffic {
                let up = RXFormat.rateString(Double(status.totalTransmitPerSecond))
                let down = RXFormat.rateString(Double(status.totalReceivePerSecond))
                title = "↑ \(up)\n↓ \(down)"
            }
            updateDisplay(icon: icon, title: title, cpu: reachable ? Double(status.processor.summary.sumUsed) : nil)
            updatePopover()
        }
    }

#endif
