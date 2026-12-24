//
//  TerminalLinks.swift
//  Rayon
//
//  Opens the links ⌘-clicked in a terminal. A web page opens at once; a link
//  that starts another app asks first, as Settings › Mouse & Clipboard says,
//  since the program that printed it chose what the link does.
//

import RayonModule
import RayonTerminal
import SwiftUI

@MainActor
enum TerminalLinks {
    static func start() {
        TerminalManager.shared.onLink = { open($1, from: $0) }
    }

    private static func open(_ address: String, from context: TerminalContext) {
        // A file link names a file of the machine the program runs on.
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(),
              scheme != "file" || context.remoteType == .local
        else { return }
        guard !["http", "https"].contains(scheme) else { return open(url) }
        switch AppSettings.terminalOpensLinks.value {
        case .allow: open(url)
        case .deny: break
        case .ask:
            Indicator.confirm(message: "Open this link in another app?", informative: "\(address)", confirmTitle: "Open Link") { confirmed in
                if confirmed { open(url) }
            }
        }
    }

    private static func open(_ url: URL) {
        #if os(macOS)
            NSWorkspace.shared.open(url)
        #else
            UIApplication.shared.open(url)
        #endif
    }
}
