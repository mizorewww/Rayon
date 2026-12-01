//
//  TelemetryReport+Detail.swift
//  Telemetry
//
//  Level 3: which OS family the monitored servers run.
//

import Foundation

public extension TelemetryReport {
    struct Detail: Codable, Equatable, Sendable {
        public var remoteOSFamily: [RemoteOSFamily: CountBucket]
    }

    enum RemoteOSFamily: String, Codable, CaseIterable, CodingKeyRepresentable, Sendable {
        case linux, darwin, bsd, other

        /// From `uname -s`, which never leaves the device itself.
        public init(unameKernel name: String) {
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            self = if name == "linux" {
                .linux
            } else if name == "darwin" {
                .darwin
            } else if name.hasSuffix("bsd") || name == "dragonfly" {
                .bsd
            } else {
                .other
            }
        }
    }
}
