//
//  PreviewHooks+macOS.swift
//  Rayon
//
//  Debug builds read RAYON_PREVIEW_* from the environment at launch and open
//  the page, sample data or menu-bar item they name, for screenshots and QA
//  without input.
//

#if os(macOS) && DEBUG
    import AppKit
    import RayonModule
    import RayonTerminal
    import SwiftUI

    @MainActor private var previewFrame: NSRect?
    @MainActor private var placedWindows: Set<Int> = []

    @MainActor private func placePreviewWindow(_ window: NSWindow) {
        guard let previewFrame, window.windowNumber > 0, !placedWindows.contains(window.windowNumber) else { return }
        if MainWindow.ordinaryWindows.contains(window) {
            window.setFrame(previewFrame, display: true)
        } else if SettingsWindow.contains(window) {
            // RAYON_PREVIEW_SETTINGS_SIZE=720,480 for a size of its own.
            let size = ProcessInfo.processInfo.environment["RAYON_PREVIEW_SETTINGS_SIZE"]?.split(separator: ",").compactMap { Double($0) }
            if let size, size.count == 2 { window.setContentSize(NSSize(width: size[0], height: size[1])) }
            window.setFrameTopLeftPoint(NSPoint(x: previewFrame.minX, y: previewFrame.maxY))
        } else {
            return
        }
        placedWindows.insert(window.windowNumber)
    }

    extension AppDelegate {
        func runPreviewHooks() {
            PreviewSSH.seed()
            PreviewSample.seed()
            if ProcessInfo.processInfo.environment["RAYON_PREVIEW_TERMINAL"] != nil,
               let command = SSHCommandReader(command: "ssh demo@203.0.113.10")
            {
                AppRouter.shared.openTerminal(command: command)
                AppRouter.shared.route = .terminal(TerminalManager.shared.sessionContexts.last!.id)
            }
            // Tools to open on Preview SSH, in order: "terminal,terminal,files,local".
            for name in ProcessInfo.processInfo.environment["RAYON_PREVIEW_SESSIONS"]?.split(separator: ",") ?? [] {
                switch name {
                case "terminal": AppRouter.shared.openTerminal(machine: PreviewSSH.machineID, another: true)
                case "files": AppRouter.shared.openFileTransfer(machine: PreviewSSH.machineID)
                case "monitor": AppRouter.shared.openMonitor(machine: PreviewSSH.machineID)
                case "local": AppRouter.shared.openLocalTerminal(another: true)
                default: break
                }
            }
            // Text for the terminals opened above, in order, with "|" between two: "sleep 3; printf '\\a'|exit".
            if let input = ProcessInfo.processInfo.environment["RAYON_PREVIEW_INPUT"]?.split(separator: "|", omittingEmptySubsequences: false) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    for (context, text) in zip(TerminalManager.shared.sessionContexts, input) where !text.isEmpty { context.insertBuffer(text + "\n") }
                }
            }
            if let appearance = ProcessInfo.processInfo.environment["RAYON_PREVIEW_APPEARANCE"].flatMap(Appearance.init) {
                AppSettings.appearance.set(appearance)
            }
            if let categories = ProcessInfo.processInfo.environment["RAYON_PREVIEW_SETTINGS"]?.split(separator: ",").map(String.init) {
                for (index, category) in categories.enumerated() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1 + Double(index) * 2) {
                        if category == "@terminal", let session = TerminalManager.shared.sessionContexts.last {
                            AppRouter.shared.route = .terminal(session.id)
                        } else {
                            AppRouter.shared.openSettings(category)
                        }
                    }
                }
            }
            if let pair = ProcessInfo.processInfo.environment["RAYON_PREVIEW_EDIT"]?.split(separator: "=", maxSplits: 1).map(String.init), pair.count == 2 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                    let old = ConfigBenchmark.value(pair[0])
                    ConfigBenchmark.edit(pair[0], pair[1])
                    DispatchQueue.main.asyncAfter(deadline: .now() + 10) { ConfigBenchmark.edit(pair[0], old) }
                }
            }
            if ProcessInfo.processInfo.environment["RAYON_PREVIEW_MENUBAR"] != nil {
                MenubarTool.shared.showPreview()
            }
            Bench.runIfRequested()
            // "x,y,width,height" in screen points from the top left, for the
            // main window; Settings opens at the same corner.
            if let frame = ProcessInfo.processInfo.environment["RAYON_PREVIEW_FRAME"]?.split(separator: ",").compactMap({ Double($0) }), frame.count == 4 {
                previewFrame = NSRect(x: frame[0], y: (NSScreen.screens.first?.frame.maxY ?? 0) - frame[1] - frame[3], width: frame[2], height: frame[3])
                NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { _ in
                    MainActor.assumeIsolated { NSApp.windows.forEach(placePreviewWindow) }
                }
                NSApp.windows.forEach(placePreviewWindow)
            }
            if let page = ProcessInfo.processInfo.environment["RAYON_PREVIEW_ROUTE"] {
                let routes: [String: Route] = [
                    "servers": .servers, "desktops": .servers, "home": .home,
                    "identities": .identities, "snippets": .snippets, "forwards": .portForward,
                ]
                if page == "desktops" { ServersPageModel.shared.filter = .desktops }
                if let route = routes[page] { AppRouter.shared.route = route }
            }
            if let path = ProcessInfo.processInfo.environment["RAYON_PREVIEW_UU_SESSION"] {
                let open = ProcessInfo.processInfo.environment["RAYON_PREVIEW_OPEN"]?.split(separator: ":", maxSplits: 1).map(String.init)
                Task { @MainActor in
                    await UURemoteAccount.shared.adoptSessionForPreview(from: URL(fileURLWithPath: path))
                    guard let open, open.count == 2,
                          let machine = RayonStore.shared.machines.first(where: { machine in
                              machine.isUURemoteDevice && machine.name == open[1]
                                  && UURemoteAccount.shared.devices.contains { $0.deviceID == machine.uuDeviceID }
                          })
                    else { return }
                    if open[0] == "terminal" { AppRouter.shared.openTerminal(machine: machine.id) }
                    if open[0] == "desktop" { AppRouter.shared.openDesktop(machine: machine.id) }
                }
            }
            if ProcessInfo.processInfo.environment["RAYON_PREVIEW_UU_SIGNIN"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { FolderActions.linkUURemote() }
            }
            if ProcessInfo.processInfo.environment["RAYON_PREVIEW_FOLDERS"] != nil {
                let store = RayonStore.shared
                if store.folder(named: "Lab") == nil { store.createFolder(named: "Lab") }
                let folder = store.folders.first { $0.isLinked }
                    ?? store.createFolder(named: "UU Remote", source: .uuRemote(userID: "preview"))
                var devices: [UUDeviceInfo] = []
                for (id, alias, platform) in [("preview-mac", "Macbook_Pro_M2", 4), ("preview-pc", "Studio PC", 1)] {
                    var device = UUDeviceInfo()
                    device.deviceID = id
                    device.alias = alias
                    device.platform = platform
                    devices.append(device)
                }
                let changes = UURemoteFolderSync.changes(devices: devices, folder: folder.id, machines: store.machines)
                changes.save.forEach { store.save($0) }
                store.deleteMachines(changes.delete)
            }
            if ProcessInfo.processInfo.environment["RAYON_PREVIEW_EDITOR"] != nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { AppRouter.shared.showEditorPreview() }
            }
        }
    }
#endif
