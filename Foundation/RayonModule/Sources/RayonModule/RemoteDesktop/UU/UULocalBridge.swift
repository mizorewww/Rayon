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

#if os(macOS)
    import AppKit
    import Foundation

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

        /// Whether the official UU Remote app is installed.
        public static var officialAppInstalled: Bool {
            guard let url = URL(string: "uuremote://") else { return false }
            return NSWorkspace.shared.urlForApplication(toOpen: url) != nil
        }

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
    }
#endif
