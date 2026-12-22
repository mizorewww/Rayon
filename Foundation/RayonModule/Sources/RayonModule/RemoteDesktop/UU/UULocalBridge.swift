//
//  UULocalBridge.swift
//  RayonModule
//
//  Optional local helpers: the official `uuremote://` URL scheme (iOS/Android
//  remote-control handoff) and the installed `uuyc-cli` command-line client at
//  /Applications/UURemote.app/Contents/Helpers/uuyc-cli. These wrap the
//  first-party integrations the user may already have; UURemoteKit is what
//  actually runs a session.
//

import Foundation

#if canImport(UIKit)
    import UIKit
#elseif canImport(AppKit)
    import AppKit
#endif

public enum UULocalBridge {
    /// Path of the official UU Remote command-line client on macOS.
    public static let uuCLIPath = "/Applications/UURemote.app/Contents/Helpers/uuyc-cli"

    /// `uuremote://external/device/authorize?callback=…&nonce=…` — asks the
    /// mobile app to authorize this device so it can be controlled. The
    /// app picks the device and calls back with `anonymous_device_id`.
    public static func authorizeURL(callback: String, nonce: String) -> URL? {
        var components = URLComponents(string: "uuremote://external/device/authorize")
        components?.queryItems = [
            URLQueryItem(name: "callback", value: callback),
            URLQueryItem(name: "nonce", value: nonce),
        ]
        return components?.url
    }

    /// `uuremote://external/device/control?anonymous_device_id=…&window_type=1`
    /// — opens remote control; `window_type=1` gives the floating-PiP
    /// layout. `anonymous_device_id` comes from an authorize callback.
    public static func controlURL(anonymousDeviceID: String, windowType: Int = 1, callback: String? = nil) -> URL? {
        var components = URLComponents(string: "uuremote://external/device/control")
        var items = [
            URLQueryItem(name: "anonymous_device_id", value: anonymousDeviceID),
            URLQueryItem(name: "window_type", value: "\(windowType)"),
        ]
        if let callback {
            items.append(URLQueryItem(name: "callback", value: callback))
        }
        components?.queryItems = items
        return components?.url
    }

    /// Whether the official UU Remote app is installed (iOS: via the
    /// `uuremote` query scheme the app's Info.plist must declare).
    public static var officialAppInstalled: Bool {
        guard let url = URL(string: "uuremote://") else { return false }
        #if canImport(UIKit)
            return UIApplication.shared.canOpenURL(url)
        #elseif canImport(AppKit)
            return NSWorkspace.shared.urlForApplication(toOpen: url) != nil
        #else
            return false
        #endif
    }

    /// The URL scheme this app registers for UU Remote callbacks.
    public static let callbackScheme = "rayon"

    #if os(iOS)
        /// Kicks the official app's authorize flow for a machine. The nonce is
        /// the machine's UUID so `handleCallback` can match the answer.
        @MainActor
        public static func openAuthorizeInOfficialApp(for machine: RDMachine) {
            guard let url = authorizeURL(
                callback: "\(callbackScheme)://uuremote-authorize",
                nonce: machine.id.uuidString
            ) else { return }
            UIApplication.shared.open(url)
        }

        /// Opens remote control in the official app: the `uuAnonymousDeviceID`
        /// stored by an earlier authorize drives `device/control`, or the
        /// authorize flow runs first.
        @MainActor
        public static func openControlInOfficialApp(for machine: RDMachine) {
            if machine.uuAnonymousDeviceID.isEmpty {
                openAuthorizeInOfficialApp(for: machine)
                return
            }
            guard let url = controlURL(
                anonymousDeviceID: machine.uuAnonymousDeviceID,
                windowType: 1,
                callback: "\(callbackScheme)://uuremote-control"
            ) else { return }
            UIApplication.shared.open(url)
        }

        /// Handles `Rayon://uuremote-…` callbacks from the official app:
        /// authorize answers store the encrypted `anonymous_device_id` on the
        /// machine (and immediately continue into control); control answers
        /// only need their status surfaced. Returns true when the URL was one
        /// of ours.
        @MainActor
        @discardableResult
        public static func handleCallback(_ url: URL) -> Bool {
            guard url.scheme == callbackScheme, let host = url.host else { return false }
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func value(_ name: String) -> String? { items.first(where: { $0.name == name })?.value }
            switch host {
            case "uuremote-authorize":
                guard value("status") == "success",
                      let anonymous = value("anonymous_device_id"), !anonymous.isEmpty,
                      let nonce = value("nonce"), let machineID = UUID(uuidString: nonce)
                else { return true }
                guard let machine = RayonStore.shared.updateMachine(machineID, { $0.uuAnonymousDeviceID = anonymous }) else { return true }
                openControlInOfficialApp(for: machine)
                return true
            case "uuremote-control":
                return true
            default:
                return false
            }
        }
    #elseif os(macOS)
        /// True when the official uuyc-cli binary is installed.
        public static var cliInstalled: Bool {
            FileManager.default.isExecutableFile(atPath: uuCLIPath)
        }

        /// Opens remote control in the official app. Its `uuremote://` endpoints
        /// are not implemented on macOS, so `uuyc-cli device connect` hands the
        /// device over when it is installed; otherwise the app just opens.
        @MainActor
        public static func openControlInOfficialApp(for machine: RDMachine) async throws {
            if cliInstalled {
                try await runCLI(["device", "connect", machine.uuDeviceID])
            } else if let url = URL(string: "uuremote://") {
                NSWorkspace.shared.open(url)
            }
        }

        /// `uuyc-cli term <device_id>` → opens a terminal session.
        public static func openTerminalInOfficialApp(for machine: RDMachine) async throws {
            try await runCLI(["term", machine.uuDeviceID])
        }

        /// Runs `uuyc-cli <arguments>` until it exits.
        private static func runCLI(_ arguments: [String]) async throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: uuCLIPath)
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            let status = try await withCheckedThrowingContinuation { (exit: CheckedContinuation<Int32, Error>) in
                process.terminationHandler = { exit.resume(returning: $0.terminationStatus) }
                do { try process.run() } catch { exit.resume(throwing: error) }
            }
            guard status == 0 else {
                throw CocoaError(.executableLoad, userInfo: [NSLocalizedDescriptionKey: String(localized: "uuyc-cli exited \(status)", bundle: .module)])
            }
        }
    #endif
}
