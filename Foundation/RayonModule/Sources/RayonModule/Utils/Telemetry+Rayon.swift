//
//  Telemetry+Rayon.swift
//  RayonModule
//
//  Rayon's own types as telemetry enums: only the kind, never a value.
//

import Foundation
import RayonSSH

extension RDPortForward.ForwardOrientation {
    var telemetryKind: TelemetryReport.PortForwardKind {
        switch self {
        case .listenLocal: .local
        case .listenRemote: .remote
        case .dynamicSOCKS: .dynamic
        }
    }
}

public extension RDIdentity {
    var telemetryAuthMethod: TelemetryReport.AuthMethod {
        if useSSHAgent {
            return .agent
        }
        return privateKey.isEmpty ? .password : .publicKey
    }

    var telemetryKeyType: TelemetryReport.KeyType? {
        guard !useSSHAgent, !privateKey.isEmpty else { return nil }
        return TelemetryReport.KeyType.detect(publicKey: publicKey, privateKey: privateKey)
    }
}

extension TelemetryReport.KeyType {
    /// Reads the algorithm from the public key, a PEM header, or the unencrypted
    /// public-key header at the start of an OpenSSH private key.
    static func detect(publicKey: String, privateKey: String) -> Self? {
        if !publicKey.isEmpty, let match = matchHeader(String(publicKey.prefix(64))) {
            return match
        }
        guard !privateKey.isEmpty else { return nil }
        if let match = matchHeader(String(privateKey.prefix(64))) {
            return match
        }
        if let openSSH = openSSHHeaderText(privateKey), let match = matchOpenSSHType(openSSH) {
            return match
        }
        return nil
    }

    private static func matchHeader(_ header: String) -> Self? {
        if header.contains("ed25519") {
            return .ed25519
        }
        if header.contains("ecdsa") || header.contains("BEGIN EC ") {
            return .ecdsa
        }
        if header.contains("rsa") || header.contains("BEGIN RSA ") {
            return .rsa
        }
        return nil
    }

    private static func matchOpenSSHType(_ decoded: String) -> Self? {
        if decoded.contains("ssh-ed25519") {
            return .ed25519
        }
        if decoded.contains("ecdsa-sha2-") {
            return .ecdsa
        }
        if decoded.contains("ssh-rsa") {
            return .rsa
        }
        return nil
    }

    private static func openSSHHeaderText(_ privateKey: String) -> String? {
        guard let begin = privateKey.range(of: "-----BEGIN OPENSSH PRIVATE KEY-----")?.upperBound else { return nil }
        let rest = privateKey[begin...]
        let end = rest.range(of: "-----")?.lowerBound ?? rest.endIndex
        var base64 = ""
        base64.reserveCapacity(192)
        for scalar in rest[..<end].unicodeScalars where !CharacterSet.whitespacesAndNewlines.contains(scalar) {
            base64.unicodeScalars.append(scalar)
            if base64.count == 192 { break }
        }
        let alignedCount = base64.count - (base64.count % 4)
        guard alignedCount >= 4, let data = Data(base64Encoded: String(base64.prefix(alignedCount))) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }
}

extension TelemetryReport.ConnectionOutcome {
    init(_ cause: SSHConnectFailure) {
        self = switch cause {
        case .refused: .refused
        case .hostNotFound: .dnsFailed
        case .timedOut: .timeout
        case .closed: .closed
        case .negotiationFailed: .negotiationFailed
        case .other: .other
        }
    }
}

public extension RDMachine.Transport {
    var telemetryTransport: TelemetryReport.Transport {
        switch self {
        case .direct: .direct
        case .proxyJump: .proxyJump
        case .cloudflareAccess: .cloudflareAccess
        case .uuRemote: .uuRemote
        }
    }
}
