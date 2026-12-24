//
//  ProcessInfo+LocalHostName.swift
//  RayonModule
//

import Foundation

public extension ProcessInfo {
    /// This device's name, as a shell prompt shows it. `hostName` asks the
    /// network's DNS for it, for which macOS asks the person for access to
    /// the local network.
    var localHostName: String {
        var name = [CChar](repeating: 0, count: Int(MAXHOSTNAMELEN) + 1)
        gethostname(&name, name.count - 1)
        return String(cString: name)
    }
}
