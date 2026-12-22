//
//  TerminalManager+App.swift
//  Rayon
//

#if os(macOS)
    import RayonModule
    import Foundation

    extension TerminalManager {
        func createSession(
            withMachineObject machine: RDMachine,
            force: Bool,
            resuming uuSession: UInt32? = nil,
            completion: @escaping (TerminalContext) -> Void = { _ in }
        ) {
            let index = sessionContexts.firstIndex { $0.machine.id == machine.id }
            if index != nil, !force {
                Indicator.confirm(
                    message: "A terminal is already open on \(machine.nameInQuestions)",
                    confirmTitle: "Open Another",
                    skippable: true
                ) { confirmed in
                    if confirmed {
                        MainActor.assumeIsolated {
                            self.createSession(withMachineObject: machine, force: true, resuming: uuSession, completion: completion)
                        }
                    }
                }
                return
            }
            createSession(withMachineObject: machine, resuming: uuSession, completion: completion)
        }

        func createSession(
            withMachineID machineId: RDMachine.ID,
            force: Bool = false,
            resuming uuSession: UInt32? = nil,
            completion: @escaping (TerminalContext) -> Void = { _ in }
        ) {
            guard let machine = RayonStore.shared.machine(machineId) else {
                Indicator.error(String(localized: "This server's details could not be read."))
                return
            }
            createSession(withMachineObject: machine, force: force, resuming: uuSession, completion: completion)
        }
    }

#endif
