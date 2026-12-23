//
//  FileTransferContext+Editing.swift
//  RayonModule
//
//  Reading a remote file as text and writing it back in memory for the editor
//  over the session's SFTP connection.
//

import Foundation
import RayonSSH

public enum RemoteTextFileError: LocalizedError, Equatable {
    case notConnected
    case tooLarge(bytes: Int64, limit: Int64)
    case isFolder
    case notText
    case transfer(String)

    public var errorDescription: String? {
        switch self {
        case .notConnected:
            return String(localized: "Not connected to the server.", bundle: .module)
        case let .tooLarge(bytes, limit):
            let style = ByteCountFormatStyle(style: .file)
            return String(localized: "This file is \(style.format(bytes)); files up to \(style.format(limit)) open in the editor. Download it instead.", bundle: .module)
        case .isFolder:
            return String(localized: "This is a folder. Enter the path of a file in it.", bundle: .module)
        case .notText:
            return String(localized: "This file isn't UTF-8 text, so it can't be edited here. Download it instead.", bundle: .module)
        case let .transfer(message):
            return message
        }
    }
}

public extension FileTransferContext {
    /// Files larger than this are downloaded rather than opened in the editor.
    nonisolated static let editableSizeLimit: Int64 = 4 * 1024 * 1024

    /// Whether the editor opens `file` (a file, or a link to one, within
    /// the size limit).
    nonisolated static func isEditable(_ file: RemoteFile) -> Bool {
        !file.isFolder && ((file.linkTarget ?? file.fstat).size ?? 0) <= editableSizeLimit
    }

    /// Reads a remote file as UTF-8 text in memory, after the operations queued before.
    func readText(at remotePath: String) async throws -> String {
        try connectIfNeeded()
        let data = try await perform { sftp in
            do {
                return try await sftp.readBytes(at: remotePath, maxBytes: Self.editableSizeLimit)
            } catch is SFTPIsDirectory {
                throw RemoteTextFileError.isFolder
            } catch let error as SFTPByteLimitExceeded {
                throw RemoteTextFileError.tooLarge(bytes: error.bytes, limit: Self.editableSizeLimit)
            } catch {
                throw RemoteTextFileError.transfer(Self.describe(error, String(localized: "Couldn't read \(remotePath)", bundle: .module)))
            }
        }
        guard !data.contains(0), let text = String(data: data, encoding: .utf8) else {
            throw RemoteTextFileError.notText
        }
        return text
    }

    /// Replaces a remote file's contents with `text` (UTF-8) directly in
    /// memory, after the operations queued before.
    func writeText(_ text: String, to remotePath: String) async throws {
        try connectIfNeeded()
        let data = Data(text.utf8)
        try await perform { sftp in
            do {
                try await sftp.writeBytes(data, to: remotePath)
            } catch {
                throw RemoteTextFileError.transfer(Self.describe(error, String(localized: "Couldn't save \(remotePath)", bundle: .module)))
            }
        }
    }

    /// Queues a connect when there is no connection, so that what is queued
    /// next has one. While a lost one is tried again that could take as long
    /// as the server stays away.
    private func connectIfNeeded() throws {
        guard !connected else { return }
        if isReconnecting || destroyedSession { throw RemoteTextFileError.notConnected }
        if !processConnection { processBootstrap() }
    }

    /// Runs `work` in the session's queue and hands back how it ended.
    private func perform<T: Sendable>(_ work: @escaping @Sendable (SFTPSession) async throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            enqueue(needsSession: false) { sftp in
                guard let sftp, sftp.isActive else {
                    continuation.resume(throwing: self.failure.map(RemoteTextFileError.transfer) ?? .notConnected)
                    return
                }
                do {
                    continuation.resume(returning: try await work(sftp))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
