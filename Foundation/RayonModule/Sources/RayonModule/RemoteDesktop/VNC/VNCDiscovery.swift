//
//  VNCDiscovery.swift
//  RayonModule
//
//  Screen-sharing hosts on the local network: Bonjour's `_rfb._tcp`, which
//  macOS Screen Sharing and most VNC servers advertise. Each service is
//  resolved to its host name (`MacbookProM2.local`), which outlives the
//  address DHCP hands out.
//

import Foundation
import Network

/// One advertised screen-sharing service.
public struct VNCDiscoveredHost: Identifiable, Equatable, Sendable {
    /// The service name, unique on the network ("Macbook_Pro_M2").
    public var id: String { name }
    public var name: String
    /// The resolved host name without the trailing dot; empty until resolved.
    public var hostName: String
    public var port: Int

    public init(name: String, hostName: String, port: Int) {
        self.name = name
        self.hostName = hostName
        self.port = port
    }

    /// The same at every look, for a list whose other rows are servers.
    public var rowID: UUID { UUID(derivedFrom: "me.mizorewww.rayon.nearby.\(name)") }

    /// The service name as people write it: underscores read as spaces.
    public var displayName: String {
        name.replacingOccurrences(of: "_", with: " ")
    }

    /// Whether a saved server already points at this host.
    public func matches(_ machine: RDMachine) -> Bool {
        guard machine.remoteDesktopProtocol == .vnc, !hostName.isEmpty else { return false }
        let address = machine.remoteAddress.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return address == hostName.lowercased() && Int(machine.vncPortNumber) == port
    }

    /// A VNC server for this host. A Mac asks for an account (Apple
    /// authentication), so the user name and password are left to the editor.
    public func makeMachine() -> RDMachine {
        var machine = RDMachine(remoteAddress: hostName, remotePort: "22", name: displayName)
        machine.remoteDesktopProtocol = .vnc
        machine.vncPort = String(port)
        return machine
    }
}

/// Browses `_rfb._tcp` while something shows the result: an `NWBrowser`
/// lists the services, and each is resolved to its `.local` host name and
/// port with `NetService` without raw C callback pointer juggling.
@MainActor
public final class VNCDiscovery: ObservableObject {
    public static let shared = VNCDiscovery()

    /// `kDNSServiceErr_PolicyDenied` (-65570) from `NWError.dns`.
    private static let policyDeniedErrorCode: Int32 = -65570

    @Published public private(set) var hosts: [VNCDiscoveredHost] = []
    /// Why browsing stopped, e.g. local network access was refused.
    @Published public private(set) var failure: String?
    /// True for the first seconds of browsing, while nothing found yet
    /// means little.
    @Published public private(set) var isSearching = false

    private var browser: NWBrowser?
    private var resolutions: [String: BonjourResolution] = [:]
    private var searchTask: Task<Void, Never>?
    private var watchers = 0

    #if DEBUG
        /// Debug builds: hosts to show in place of browsing, so a preview
        /// neither asks for the local network nor shows what is on it.
        public var previewHosts: [VNCDiscoveredHost]?
    #endif

    /// Starts browsing for the first watcher.
    public func start() {
        watchers += 1
        #if DEBUG
            if let previewHosts {
                hosts = previewHosts
                return
            }
        #endif
        guard browser == nil else { return }
        failure = nil
        let browser = NWBrowser(for: .bonjour(type: "_rfb._tcp", domain: "local."), using: .tcp)
        browser.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated { self?.browserChanged(state) }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated { self?.resultsChanged(results) }
        }
        browser.start(queue: .main)
        self.browser = browser
        isSearching = true
        searchTask?.cancel()
        searchTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            self?.isSearching = false
        }
    }

    /// Stops once the last watcher is gone.
    public func stop() {
        watchers = max(0, watchers - 1)
        guard watchers == 0 else { return }
        searchTask?.cancel()
        searchTask = nil
        isSearching = false
        browser?.cancel()
        browser = nil
        resolutions.values.forEach { $0.cancel() }
        resolutions.removeAll()
        hosts.removeAll()
    }

    private func browserChanged(_ state: NWBrowser.State) {
        let denied = NWError.dns(Self.policyDeniedErrorCode)
        switch state {
        case .waiting(denied), .failed(denied):
            failure = String(localized: "Rayon may not look on the local network. Allow it in System Settings › Privacy & Security › Local Network.", bundle: .module)
        case let .failed(error):
            failure = String(localized: "Could not look for screen-sharing hosts (\(error.localizedDescription)).", bundle: .module)
        default:
            return
        }
        browser?.cancel()
        browser = nil
    }

    private func resultsChanged(_ results: Set<NWBrowser.Result>) {
        var services: [String: (type: String, domain: String)] = [:]
        for result in results {
            if case let .service(name, type, domain, _) = result.endpoint {
                services[name] = (type, domain)
            }
        }
        for name in Array(resolutions.keys) where services[name] == nil {
            resolutions.removeValue(forKey: name)?.cancel()
            hosts.removeAll { $0.name == name }
        }
        for (name, service) in services where resolutions[name] == nil {
            resolutions[name] = BonjourResolution(name: name, type: service.type, domain: service.domain) { [weak self] hostName, port in
                self?.resolved(name: name, hostName: hostName, port: port)
            }
        }
    }

    private func resolved(name: String, hostName: String, port: Int) {
        guard port > 0, !hostName.isEmpty else { return }
        let host = VNCDiscoveredHost(
            name: name,
            hostName: hostName.trimmingCharacters(in: CharacterSet(charactersIn: ".")),
            port: port
        )
        hosts.removeAll { $0.name == host.name }
        hosts.append(host)
        hosts.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// Resolves one Bonjour service to its target hostname and port on the main run loop.
@MainActor
private final class BonjourResolution: NSObject, @preconcurrency NetServiceDelegate {
    private let service: NetService
    private var onResolve: ((String, Int) -> Void)?

    init(name: String, type: String, domain: String, onResolve: @escaping @MainActor (String, Int) -> Void) {
        let normalizedType = type.hasSuffix(".") ? type : type + "."
        let normalizedDomain = domain.isEmpty ? "local." : (domain.hasSuffix(".") ? domain : domain + ".")
        self.service = NetService(domain: normalizedDomain, type: normalizedType, name: name)
        self.onResolve = onResolve
        super.init()
        service.delegate = self
        service.schedule(in: .main, forMode: .common)
        service.resolve(withTimeout: 10)
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard let hostName = sender.hostName, sender.port > 0 else { return }
        onResolve?(hostName, sender.port)
    }

    func cancel() {
        onResolve = nil
        service.delegate = nil
        service.stop()
    }
}
