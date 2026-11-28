//
//  FileTransferManager.swift
//  RayonModule
//
//  Shared transfer session registry across macOS and iOS.
//

import Foundation
import Logger
import SwiftUI

/// The registry and its transfers are main-thread state, like the
/// interface showing them.
@MainActor
public class FileTransferManager: ObservableObject {
    public static let shared = FileTransferManager()

    private init() {}

    @Published public var transfers: [FileTransferContext] = []

    public var onError: (String) -> Void = { message in
        Logger.network.errorFile("file transfer: \(private: message)")
    }

    public var onConfirm: (String, @escaping (Bool) -> Void) -> Void = { _, completion in
        completion(true)
    }

    public var onAutoOpen: ((FileTransferContext) -> Void)?
    public var onDownloadCompleted: (() -> Void)?

    public func begin(for machineId: RDMachine.ID, force: Bool = false) {
        if !force {
            for transfer in transfers where transfer.machine.id == machineId {
                onConfirm(
                    String(localized: "Another file transfer for this machine is already running", bundle: .module)
                ) { confirmed in
                    guard confirmed else {
                        return
                    }
                    self.begin(for: machineId, force: true)
                }
                return
            }
        }
        guard let machine = RayonStore.shared.machine(machineId) else {
            onError(String(localized: "Unknown Bad Data", bundle: .module))
            return
        }
        let object = FileTransferContext(machine: machine)
        transfers.append(object)
        Telemetry.record(.feature(.sftpBrowsed))
    }

    public func end(for contextId: UUID) {
        guard let index = transfers.firstIndex(where: { $0.id == contextId }) else { return }
        let sftp = transfers.remove(at: index)
        sftp.shutdown()
    }
}
