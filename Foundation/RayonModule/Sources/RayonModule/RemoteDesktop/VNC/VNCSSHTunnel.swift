//
//  VNCSSHTunnel.swift
//  RayonModule
//
//  `vncOverSSH`: binds `127.0.0.1:0` via `SSHForwardListener.local` and
//  forwards connections over the server's pooled SSH connection to
//  `127.0.0.1:targetPort` on the remote host.
//

import Foundation
import RayonSSH
import Synchronization

final class VNCSSHTunnel: Sendable {
    private struct State {
        var opening: Task<UInt16, Error>?
        var forwarding: Task<Void, Never>?
        var listener: SSHForwardListener?
        var stopped = false
    }

    private let machine: RDMachine
    private let targetPort: UInt16
    private let state = Mutex(State())

    init(machine: RDMachine, targetPort: UInt16) {
        self.machine = machine
        self.targetPort = targetPort
    }

    /// Leases the server's SSH connection, binds a local ephemeral loopback
    /// port, starts forwarding to `127.0.0.1:targetPort` on the server, and
    /// returns the bound local port.
    func open() async throws -> UInt16 {
        let machine = machine
        let targetPort = Int(targetPort)
        let task = Task<UInt16, Error> { [self] in
            let lease: SSHLease
            do {
                lease = try await SSHConnectionPool.shared.lease(for: machine)
            } catch let error as CancellationError {
                throw error
            } catch {
                throw RemoteDesktopFailure(error.localizedDescription)
            }
            do {
                try Task.checkCancellation()
                let listener = try await SSHForwardListener.local(
                    port: 0,
                    targetHost: "127.0.0.1",
                    targetPort: targetPort
                )
                guard let bound = listener.localPort, let localPort = UInt16(exactly: bound) else {
                    await listener.close()
                    lease.release()
                    throw RemoteDesktopFailure(String(localized: "Could not bind a local loopback port for the SSH tunnel.", bundle: .module))
                }
                let forwardTask = Task {
                    defer { lease.release() }
                    try? await lease.connection.runForward(listener)
                }
                let active = state.withLock { state -> Bool in
                    guard !state.stopped else { return false }
                    state.listener = listener
                    state.forwarding = forwardTask
                    return true
                }
                guard active else {
                    forwardTask.cancel()
                    await listener.close()
                    throw CancellationError()
                }
                return localPort
            } catch let failure as RemoteDesktopFailure {
                throw failure
            } catch is CancellationError {
                lease.release()
                throw CancellationError()
            } catch {
                lease.release()
                throw RemoteDesktopFailure(String(localized: "The SSH server would not forward to VNC port \(String(targetPort)) (\(error.localizedDescription)).", bundle: .module))
            }
        }
        let cancelled = state.withLock { state -> Bool in
            if state.stopped { return true }
            state.opening = task
            return false
        }
        if cancelled {
            task.cancel()
            throw CancellationError()
        }
        return try await task.value
    }

    /// Cancels an opening or active SSH forward tunnel and releases its port.
    func stop() {
        let (opening, forwarding, listener) = state.withLock { state in
            state.stopped = true
            defer {
                state.opening = nil
                state.forwarding = nil
                state.listener = nil
            }
            return (state.opening, state.forwarding, state.listener)
        }
        opening?.cancel()
        forwarding?.cancel()
        if let listener {
            Task { await listener.close() }
        }
    }
}
