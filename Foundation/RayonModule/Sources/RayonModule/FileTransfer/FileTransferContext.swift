//
//  FileTransferContext.swift
//  RayonModule
//
//  Shared SFTP session context across macOS and iOS.
//

import NIOCore
import Observation
import os
import RayonSSH
import SwiftUI
import Logger
import UniformTypeIdentifiers

/// The session's state lives on the main actor, like the interface showing
/// it; each operation awaits the SFTP session off it.
@MainActor
public class FileTransferContext: ObservableObject, Identifiable, Equatable {
    public nonisolated let id = UUID()

    public var navigationTitle: String {
        machine.name
    }

    @Published public var navigationSubtitle: String = ""

    public let machine: RDMachine
    public var firstConnect: Bool = true
    public var destroyedSession: Bool = false {
        didSet {
            if destroyedSession { disconnect() }
        }
    }

    /// The SFTP session and the operation running on it. Operations run one
    /// after another, each waiting for the one before.
    struct Session {
        var lease: SSHLease?
        var sftp: SFTPSession?
        var last: Task<Void, Never>?
        var current: Task<Void, Never>?
        /// Waits for the connection to close.
        var watch: Task<Void, Never>?
    }

    var session = Session()

    @Published public var connected: Bool = false
    @Published public var processConnection: Bool = false
    /// The connection was lost and is being made again; the folder stays.
    @Published public private(set) var isReconnecting = false

    /// Why there is no folder to show: the server could not be reached, or
    /// would not list it.
    @Published public private(set) var failure: String?

    @Published public var currentDir: String {
        didSet {
            navigationSubtitle = currentDir
            currentUrl = URL(fileURLWithPath: currentDir)
        }
    }

    @Published public var currentFileList: [RemoteFile] = []
    public private(set) var currentUrl: URL

    @Published public var isProgressRunning: Bool = true

    /// How far the running operation is, apart from the session: it changes
    /// up to 20 times a second, and only the card showing it is to redraw.
    @MainActor
    @Observable
    public final class TransferProgress {
        public fileprivate(set) var total = Progress()
        /// The file it is on, and how much of it is done.
        public fileprivate(set) var file = ""
        public fileprivate(set) var current = Progress()
        public fileprivate(set) var bytesPerSecond = 0
        public fileprivate(set) var isCancelable = false

        /// How much of it all is done, the current file's part included; nil
        /// while that cannot be told.
        public var fraction: Double? {
            let file = current.totalUnitCount > 0 ? current.fractionCompleted : nil
            guard total.totalUnitCount > 1 else { return file }
            return (Double(total.completedUnitCount) + (file ?? 0)) / Double(total.totalUnitCount)
        }

        func begin(_ index: Int, of count: Int) {
            total = Self.progress(Int64(index), of: Int64(count))
            current = Progress()
        }

        func report(_ progress: SFTPProgress) {
            file = progress.file
            current = Self.progress(progress.completed, of: max(progress.total, 1))
            bytesPerSecond = progress.bytesPerSecond
        }

        private static func progress(_ completed: Int64, of total: Int64) -> Progress {
            let progress = Progress(totalUnitCount: total)
            progress.completedUnitCount = completed
            return progress
        }

        fileprivate func reset() {
            total = Progress()
            file = ""
            current = Progress()
            bytesPerSecond = 0
            isCancelable = false
        }
    }

    public let transfer = TransferProgress()
    @Published public var currentHint: String = ""

    public var continueCurrentProgress = false {
        didSet {
            // Stopping a transfer cancels it between two chunks.
            if !continueCurrentProgress { session.current?.cancel() }
        }
    }

    public struct RemoteFile: Identifiable, Equatable, Hashable, Sendable {
        /// The file's path: a reload keeps a chosen file chosen while its
        /// size or date changes.
        public var id: URL { url }
        public let base: URL
        public let name: String
        public let url: URL
        /// The entry itself; for a link, the link.
        public let fstat: SFTPEntry
        /// What a link points to; nil for anything else, and for a link
        /// that is broken or loops.
        public let linkTarget: SFTPEntry?
        /// The kind as Finder names it, read once: sorting by kind compares
        /// it many times.
        public let kind: String

        public init(base: URL, name: String, fstat: SFTPEntry, linkTarget: SFTPEntry? = nil) {
            self.base = base
            self.name = name
            url = base.appendingPathComponent(name)
            self.fstat = fstat
            self.linkTarget = linkTarget
            let type: UTType = if fstat.isDirectory || linkTarget?.isDirectory == true {
                .folder
            } else if fstat.isLink, linkTarget == nil {
                .symbolicLink
            } else {
                UTType(filenameExtension: (name as NSString).pathExtension) ?? .data
            }
            // The system names kinds in lower case ("folder"); Finder's column starts them upper case.
            let description = type.localizedDescription ?? UTType.data.localizedDescription ?? ""
            kind = description.prefix(1).localizedUppercase + description.dropFirst()
        }

        /// A folder, or a link to one: it opens by browsing into it.
        public var isFolder: Bool { fstat.isDirectory || linkTarget?.isDirectory == true }
    }

    // MARK: SHELL CONTEXT -

    public init(machine: RDMachine) {
        self.machine = machine
        let loginPath = machine.fileTransferLoginPath
        currentDir = loginPath
        currentUrl = URL(fileURLWithPath: loginPath)
        navigationSubtitle = loginPath
        processBootstrap()
    }

    public nonisolated static func == (lhs: FileTransferContext, rhs: FileTransferContext) -> Bool {
        lhs.id == rhs.id
    }

    public func putInformation(_ str: String) {
        currentHint = str
    }

    public func processBootstrap() {
        if firstConnect {
            firstConnect = false
            if AppSettings.showsSessionOnConnect.value {
                FileTransferManager.shared.onAutoOpen?(self)
            }
        }
        enqueue(needsSession: false) { _ in
            await self.connect()
        }
    }

    private func connect() async {
        // Closed before its turn came.
        guard !destroyedSession else { return }
        putInformation(String(localized: "Connecting…", bundle: .module))
        processConnection = true
        failure = nil
        defer { processConnection = false }

        Logger.network.infoFile("sftp session \(id) connecting to \(machine.id)")
        let lease: SSHLease
        do {
            lease = try await SSHConnectionPool.shared.lease(for: machine) { [weak self] hint in
                Task { @MainActor in self?.putInformation(hint) }
            }
        } catch {
            endConnecting(error.localizedDescription)
            return
        }
        await open(on: lease)
    }

    private func open(on lease: SSHLease) async {
        let sftp: SFTPSession
        do {
            sftp = try await lease.connection.openSFTP()
        } catch {
            lease.release()
            endConnecting(String(localized: "Failed to setup file transfer protocol", bundle: .module))
            return
        }
        // Closed while connecting: nobody would close what this opened.
        guard !Task.isCancelled else {
            await sftp.close()
            lease.release()
            return
        }
        let replaced = (session.lease, session.sftp)
        session.lease = lease
        session.sftp = sftp
        await replaced.1?.close()
        replaced.0?.release()
        session.watch?.cancel()
        let closed = lease.connection.closed
        session.watch = Task { [weak self] in
            _ = try? await closed.get()
            if !Task.isCancelled { self?.connectionDropped() }
        }

        Logger.network.infoFile("sftp session \(id) connected")
        RayonStore.shared.noteConnected(machine.id, banner: lease.connection.serverVersion)
        connected = true
        loadCurrentFileList()
    }

    /// The connection, or only the SFTP session on it, is gone without
    /// anybody having closed it.
    private func connectionDropped() {
        guard connected else { return }
        connected = false
        isProgressRunning = false
        disconnect()
        putInformation(String(localized: "Connection Closed", bundle: .module))
        guard AppSettings.reconnects.value else { return }
        putInformation(String(localized: "Connecting…", bundle: .module))
        processConnection = true
        isReconnecting = true
        enqueue(needsSession: false) { _ in await self.connectAgain() }
    }

    private func connectAgain() async {
        defer {
            processConnection = false
            isReconnecting = false
            if !connected { putInformation(String(localized: "Connection Closed", bundle: .module)) }
        }
        let outage = Outage()
        while let delay = outage.nextDelay() {
            try? await Task.sleep(for: delay, clock: .suspending)
            guard !Task.isCancelled, !destroyedSession else { return }
            do {
                let lease = try await SSHConnectionPool.shared.lease(for: machine, background: true)
                return await open(on: lease)
            } catch let error as RDMachine.SSHFailure where error.unreachable {
                Logger.network.infoFile("sftp session \(id) attempt \(outage.attempts): server unreachable")
            } catch {
                return endConnecting(error.localizedDescription)
            }
        }
    }

    public func stopReconnecting() {
        if isReconnecting { session.current?.cancel() }
    }

    private func endConnecting(_ reason: String) {
        // One cancelled is one the person closed, which needs no reason.
        guard !Task.isCancelled else { return }
        processShutdown()
        failure = reason
    }

    public func processShutdown() {
        putInformation(String(localized: "Connection Closed", bundle: .module))
        connected = false
        currentFileList = []
        processConnection = false
        isProgressRunning = false
        failure = nil
        disconnect()
    }

    public func shutdown() {
        processShutdown()
        destroyedSession = true
    }

    private func disconnect() {
        let (lease, sftp, current) = (session.lease, session.sftp, session.current)
        session.lease = nil
        session.sftp = nil
        session.watch?.cancel()
        current?.cancel()
        Task {
            await sftp?.close()
            lease?.release()
        }
    }

    /// Runs `operation` after the ones queued before it. One that needs the
    /// SFTP session is skipped when it has dropped.
    func enqueue(
        needsSession: Bool = true,
        cleanup: (@MainActor () -> Void)? = nil,
        _ operation: @escaping @MainActor (SFTPSession?) async -> Void
    ) {
        let previous = session.last
        session.last = Task {
            defer { cleanup?() }
            await previous?.value
            let sftp = self.session.sftp
            if needsSession {
                guard let sftp, sftp.isActive else {
                    self.connectionDropped()
                    return
                }
            }
            let current = Task { await operation(sftp) }
            self.session.current = current
            await current.value
        }
    }

    /// Whether there is a live SFTP session; one that has dropped is made
    /// again.
    public func connectionAvailableCheckPassed() -> Bool {
        guard let sftp = session.sftp, sftp.isActive else {
            connectionDropped()
            return false
        }
        resetCurrentProgress()
        return true
    }

    func resetCurrentProgress() {
        transfer.reset()
        currentHint = ""
    }

    @discardableResult
    private func report(_ error: Error, _ fallback: String) -> String {
        let message = Self.describe(error, fallback)
        FileTransferManager.shared.onError(message)
        Logger.network.errorFile("sftp session \(id): \(error) \(private: message)")
        return message
    }

    nonisolated static func describe(_ error: Error) -> String {
        error is CancellationError ? String(localized: "Cancelled", bundle: .module) : SFTPSession.describe(error)
    }

    nonisolated static func describe(_ error: Error, _ fallback: String) -> String {
        error is CancellationError ? describe(error) : String(localized: "\(fallback): \(describe(error))", bundle: .module)
    }

    /// SFTP reports progress from its own threads, already throttled to 20 Hz.
    private nonisolated func reportProgress(_ progress: SFTPProgress) {
        Task { @MainActor in self.transfer.report(progress) }
    }

    public func loadCurrentFileList() {
        guard connectionAvailableCheckPassed() else { return }
        let currentDir = currentDir
        let currentUrl = currentUrl
        enqueue { [self] sftp in
            putInformation(String(localized: "Loading… \(currentDir)", bundle: .module))
            self.isProgressRunning = true
            var entries: [SFTPEntry] = []
            var failure: String?
            do {
                entries = try await sftp?.entries(at: currentDir) ?? []
            } catch {
                guard connected else { return }
                failure = report(error, String(localized: "Failed to list \(currentDir)", bundle: .module))
            }
            let targets = await Self.linkTargets(of: entries, in: currentDir, sftp: sftp)
            let builder = entries.map { RemoteFile(base: currentUrl, name: $0.name, fstat: $0, linkTarget: targets[$0.name]) }
            // Closed meanwhile, or on its way to another folder.
            guard connected, self.currentDir == currentDir else { return }
            putInformation(failure ?? String(localized: "Load Complete", bundle: .module))
            isProgressRunning = false
            self.failure = failure
            currentFileList = builder
        }
    }

    /// What each link in a listing points to, asked for all at once. A
    /// link that loops fails to resolve on the server and stays a link.
    private nonisolated static func linkTargets(of entries: [SFTPEntry], in directory: String, sftp: SFTPSession?) async -> [String: SFTPEntry] {
        guard let sftp else { return [:] }
        return await withTaskGroup(of: (String, SFTPEntry?).self) { group in
            for entry in entries where entry.isLink {
                let path = (directory as NSString).appendingPathComponent(entry.name)
                group.addTask { (entry.name, try? await sftp.entry(at: path)) }
            }
            var targets: [String: SFTPEntry] = [:]
            for await (name, target) in group {
                targets[name] = target
            }
            return targets
        }
    }

    public func createFolder(with name: String) {
        guard connectionAvailableCheckPassed() else { return }
        let url = currentUrl.appendingPathComponent(name)
        enqueue { [self] sftp in
            putInformation(String(localized: "Creating Folder \(url.path)…", bundle: .module))
            self.isProgressRunning = true
            do {
                try await sftp?.createDirectory(at: url.path)
                putInformation(String(localized: "Folder Created", bundle: .module))
            } catch {
                report(error, String(localized: "Failed to create folder", bundle: .module))
            }
            self.loadCurrentFileList()
        }
    }

    /// The folders shown before and after this one, for Back and Forward.
    @Published public private(set) var history = FolderHistory()

    public var canGoBack: Bool { history.canGoBack }
    public var canGoForward: Bool { history.canGoForward }

    public func navigate(path: String) {
        guard connectionAvailableCheckPassed() else { return }
        history.visit(from: currentDir, to: path)
        currentDir = path
        loadCurrentFileList()
    }

    /// Shows the folder shown before this one.
    public func goBack() {
        guard canGoBack, connectionAvailableCheckPassed(),
              let path = history.goBack(from: currentDir)
        else { return }
        currentDir = path
        loadCurrentFileList()
    }

    /// Shows the folder that Back left.
    public func goForward() {
        guard canGoForward, connectionAvailableCheckPassed(),
              let path = history.goForward(from: currentDir)
        else { return }
        currentDir = path
        loadCurrentFileList()
    }

    public func upload(urls: [URL]) {
        guard connectionAvailableCheckPassed() else { return }
        Telemetry.record(.feature(.fileTransfers))
        let base = currentUrl
        let scoped = urls.filter { $0.startAccessingSecurityScopedResource() }
        continueCurrentProgress = true
        enqueue(cleanup: { scoped.forEach { $0.stopAccessingSecurityScopedResource() } }) { [self] sftp in
            self.isProgressRunning = true
            self.transfer.isCancelable = true
            putInformation(String(localized: "Uploading…", bundle: .module))
            do {
                for (index, url) in urls.enumerated() {
                    try Task.checkCancellation()
                    transfer.begin(index, of: urls.count)
                    try await sftp?.upload(url, toDirectory: base.path) { [weak self] in self?.reportProgress($0) }
                }
                putInformation(String(localized: "Upload Completed", bundle: .module))
            } catch {
                report(error, String(localized: "Upload failed", bundle: .module))
            }
            self.loadCurrentFileList()
        }
    }

    public func rename(from: URL, to: URL) {
        guard connectionAvailableCheckPassed() else { return }
        enqueue { [self] sftp in
            putInformation(String(localized: "Renaming…", bundle: .module))
            self.isProgressRunning = true
            do {
                try await sftp?.rename(from.path, to: to.path)
                putInformation(String(localized: "Renamed Successfully", bundle: .module))
            } catch {
                report(error, String(localized: "Failed to rename", bundle: .module))
            }
            self.loadCurrentFileList()
        }
    }

    /// Deletes the items one after another, folders with all they hold;
    /// the first that fails stops the rest.
    public func delete(items: [URL]) {
        guard !items.isEmpty, connectionAvailableCheckPassed() else { return }
        continueCurrentProgress = true
        enqueue { [self] sftp in
            self.isProgressRunning = true
            self.transfer.isCancelable = true
            putInformation(String(localized: "Deleting…", bundle: .module))
            do {
                let lastReported = OSAllocatedUnfairLock<ContinuousClock.Instant?>(initialState: nil)
                for (index, item) in items.enumerated() {
                    try Task.checkCancellation()
                    transfer.begin(index, of: items.count)
                    transfer.file = item.path
                    try await sftp?.removeItem(at: item.path) { [weak self] file in
                        let shouldReport = lastReported.withLock { last -> Bool in
                            let now = ContinuousClock.now
                            if let last, now - last < .milliseconds(50) { return false }
                            last = now
                            return true
                        }
                        guard shouldReport else { return }
                        Task { @MainActor in self?.transfer.file = file }
                    }
                }
                putInformation(String(localized: "Delete Completed", bundle: .module))
            } catch {
                report(error, String(localized: "Delete failed", bundle: .module))
            }
            self.loadCurrentFileList()
        }
    }

    /// Downloads the items into `toDir`, each under a name not taken there.
    public func download(from items: [URL], toDir: URL) {
        guard !items.isEmpty else { return }
        Telemetry.record(.feature(.fileTransfers))
        guard connectionAvailableCheckPassed() else { return }
        continueCurrentProgress = true
        enqueue { [self] sftp in
            self.isProgressRunning = true
            self.transfer.isCancelable = true
            putInformation(String(localized: "Downloading…", bundle: .module))
            do {
                for (index, item) in items.enumerated() {
                    try Task.checkCancellation()
                    transfer.begin(index, of: items.count)
                    let destination = Self.freeDestination(for: item, in: toDir)
                    try await sftp?.download(item.path, to: destination) { [weak self] in self?.reportProgress($0) }
                }
                putInformation(String(localized: "Download Completed", bundle: .module))
                FileTransferManager.shared.onDownloadCompleted?()
            } catch {
                report(error, String(localized: "Download failed", bundle: .module))
            }
            self.loadCurrentFileList()
        }
    }

    /// `item`'s name in `folder`, or "name.2.ext", "name.3.ext"… when taken.
    nonisolated static func freeDestination(for item: URL, in folder: URL) -> URL {
        let base = folder.appendingPathComponent(item.lastPathComponent)
        let ext = base.pathExtension
        var candidate = base
        var duplicate = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            duplicate += 1
            var path = base.deletingPathExtension().path + ".\(duplicate)"
            if !ext.isEmpty { path += ".\(ext)" }
            candidate = URL(fileURLWithPath: path)
        }
        return candidate
    }
}
