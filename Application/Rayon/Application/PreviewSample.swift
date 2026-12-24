//
//  PreviewSample.swift
//  Rayon
//
//  Debug builds: `RAYON_PREVIEW_SAMPLE` fills an empty store with servers,
//  identities, snippets and port forwards that lead nowhere (addresses kept
//  for documentation), so a page can be looked at with something on it;
//  `RAYON_PREVIEW_SAMPLE=empty` leaves the store empty. Either way the hosts
//  nearby are samples too. On the Mac, `RAYON_PREVIEW_UU` signs in to a
//  UU Remote account that does not exist, with two devices.
//

#if DEBUG
    import Foundation
    import RayonModule

    @MainActor
    enum PreviewSample {
        /// Whether what the pages show is made up, and no service should be asked for more.
        static let isActive = ProcessInfo.processInfo.environment["RAYON_PREVIEW_SAMPLE"] != nil

        static func seed() {
            guard isActive else { return }
            VNCDiscovery.shared.previewHosts = [
                VNCDiscoveredHost(name: "Living Room Mac", hostName: "living-room-mac.example", port: 5900),
                VNCDiscoveredHost(name: "Studio Mac", hostName: "studio-mac.example", port: 5900),
            ]
            #if os(macOS)
                if ProcessInfo.processInfo.environment["RAYON_PREVIEW_UU"] != nil { signInToUURemote() }
            #endif
            let store = RayonStore.shared
            guard ProcessInfo.processInfo.environment["RAYON_PREVIEW_SAMPLE"] != "empty", store.snippets.isEmpty else { return }
            let deploy = RDIdentity(username: "deploy", password: "sample")
            let dba = RDIdentity(username: "dba", password: "sample", authenticAutomatically: false)
            store.save(deploy)
            store.save(dba)
            let day: TimeInterval = 86400
            let servers = [
                RDMachine(remoteAddress: "192.0.2.12", remotePort: "22", name: "prod-web-01", lastConnection: Date(timeIntervalSinceNow: -600), associatedIdentity: deploy.id),
                RDMachine(remoteAddress: "192.0.2.13", remotePort: "22", name: "prod-web-02", lastConnection: Date(timeIntervalSinceNow: -day), associatedIdentity: deploy.id),
                RDMachine(remoteAddress: "192.0.2.20", remotePort: "2222", name: "db-primary", lastConnection: Date(timeIntervalSinceNow: -3 * day), comment: "Postgres 18, nightly dump at 03:00", associatedIdentity: dba.id),
            ]
            servers.forEach { store.save($0) }
            var desktop = RDMachine(remoteAddress: "studio-mac.example", remotePort: "", name: "studio-mac", lastConnection: Date(timeIntervalSinceNow: -7 * day))
            desktop.remoteDesktopProtocol = .vnc
            store.save(desktop)
            store.save(RDSnippet(name: "Restart nginx", code: "sudo systemctl restart nginx"))
            store.save(RDSnippet(name: "Disk usage", code: "df -h | sort -k5 -r"))
            store.save(RDSnippet(name: "Tail app log", group: "Logs", code: "journalctl -u app -f"))
            store.save(RDPortForward(bindPort: 5432, targetHost: "127.0.0.1", targetPort: 5432, usingMachine: servers[2].id))
            store.save(RDPortForward(bindPort: 3000, targetHost: "127.0.0.1", targetPort: 3000, usingMachine: servers[0].id))
        }

        #if os(macOS)
            private static func signInToUURemote() {
                var credentials = UUCredentials()
                credentials.userID = "preview"
                credentials.deviceID = "preview"
                credentials.clientID = "preview"
                credentials.systemID = "preview"
                credentials.token = "preview"
                credentials.csrf = "preview"
                let devices = [("preview-pc", "studio-pc", 1, "CONNECTED"), ("preview-imac", "office-imac", 4, "")].map { id, alias, platform, status in
                    var device = UUDeviceInfo()
                    device.deviceID = id
                    device.alias = alias
                    device.platform = platform
                    device.status = status
                    return device
                }
                Task {
                    await UURemoteAccount.shared.adopt(credentials, devices: devices)
                    UURemoteAccount.shared.syncFolder()
                }
            }
        #endif
    }
#endif
