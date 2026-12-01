//
//  TelemetryMappingTests.swift
//  RayonModuleTests
//

@testable import RayonModule
import XCTest

final class TelemetryMappingTests: XCTestCase {
    func testTransportFailuresMapToTheirCause() {
        typealias Outcome = TelemetryReport.ConnectionOutcome
        XCTAssertEqual(Outcome(.refused), .refused)
        XCTAssertEqual(Outcome(.hostNotFound), .dnsFailed)
        XCTAssertEqual(Outcome(.timedOut), .timeout)
        XCTAssertEqual(Outcome(.closed), .closed)
        XCTAssertEqual(Outcome(.negotiationFailed), .negotiationFailed)
        XCTAssertEqual(Outcome(.other), .other)
    }

    func testIdentitiesNameTheirMethodAndKeyType() {
        var identity = RDIdentity()
        identity.password = "secret"
        XCTAssertEqual(identity.telemetryAuthMethod, .password)
        XCTAssertNil(identity.telemetryKeyType)
        identity.privateKey = "-----BEGIN OPENSSH PRIVATE KEY-----"
        identity.publicKey = "ssh-ed25519 AAAAC3Nza comment"
        XCTAssertEqual(identity.telemetryAuthMethod, .publicKey)
        XCTAssertEqual(identity.telemetryKeyType, .ed25519)
        identity.publicKey = "ecdsa-sha2-nistp256 AAAA"
        XCTAssertEqual(identity.telemetryKeyType, .ecdsa)
        identity.publicKey = "ssh-rsa AAAAB3NzaC1yc2E"
        XCTAssertEqual(identity.telemetryKeyType, .rsa)
        identity.useSSHAgent = true
        XCTAssertEqual(identity.telemetryAuthMethod, .agent)
        XCTAssertNil(identity.telemetryKeyType)
    }

    func testOpenSSHAndPEMPrivateKeysDetectAlgorithmWithoutPublicKey() {
        let openSSHEd25519 = """
        -----BEGIN OPENSSH PRIVATE KEY-----
        b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
        QyNTUxOQAAACCQI350dXHFYBbV3gapVtJNuZ2UKgHGKwP+QwJZ8u1ZMAAAAIhlCpQpZQqU
        KQAAAAtzc2gtZWQyNTUxOQAAACCQI350dXHFYBbV3gapVtJNuZ2UKgHGKwP+QwJZ8u1ZMA
        -----END OPENSSH PRIVATE KEY-----
        """
        let openSSHEd25519Encrypted = """
        -----BEGIN OPENSSH PRIVATE KEY-----
        b3BlbnNzaC1rZXktdjEAAAAACmFlczI1Ni1jdHIAAAAGYmNyeXB0AAAAGAAAABDFTdQbPD
        RIJRAuAtLKBujnAAAAGAAAAAEAAAAzAAAAC3NzaC1lZDI1NTE5AAAAIF3QhqAi6jW/cFE+
        gWWEfWXyREJT2cUhmgg8DSybRJhmAAAAkK30p9/vtUFvwVynQJXqQ2gToH62MKk7zOTunt
        -----END OPENSSH PRIVATE KEY-----
        """
        let openSSHECDSA = """
        -----BEGIN OPENSSH PRIVATE KEY-----
        b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAaAAAABNlY2RzYS
        1zaGEyLW5pc3RwMjU2AAAACG5pc3RwMjU2AAAAQQQm5+679/q8y6hYuslBtX3Je0FM4e2K
        GMzJWjdEgRqD17IZSxwhfhM3a0iV3GqjNZgYO5Pa1aMLygX6SuAxgW7DAAAAoNf0V87X9F
        -----END OPENSSH PRIVATE KEY-----
        """
        let openSSHRSA = """
        -----BEGIN OPENSSH PRIVATE KEY-----
        b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAABFwAAAAdzc2gtcn
        NhAAAAAwEAAQAAAQEApsGYIrN2OtrwbTF2Z/6/BrmiAG8Wi3YTJmQcZpy26rjz3EcxyIeS
        YkqHsjoC6+VMBS/UJFCtrFukrvb+nm2PdXzRULvWarOWrbm2kkXPfLFj2+SV3UxAxlIl/n
        -----END OPENSSH PRIVATE KEY-----
        """

        let edIdentity = RDIdentity(privateKey: openSSHEd25519)
        XCTAssertEqual(edIdentity.telemetryKeyType, .ed25519)
        XCTAssertEqual(edIdentity.keyAlgorithm, "ed25519")

        let encryptedEdIdentity = RDIdentity(password: "passphrase", privateKey: openSSHEd25519Encrypted)
        XCTAssertEqual(encryptedEdIdentity.telemetryKeyType, .ed25519)

        let ecdsaIdentity = RDIdentity(privateKey: openSSHECDSA)
        XCTAssertEqual(ecdsaIdentity.telemetryKeyType, .ecdsa)
        XCTAssertEqual(ecdsaIdentity.keyAlgorithm, "ecdsa")

        let rsaIdentity = RDIdentity(privateKey: openSSHRSA)
        XCTAssertEqual(rsaIdentity.telemetryKeyType, .rsa)
        XCTAssertEqual(rsaIdentity.keyAlgorithm, "rsa")

        XCTAssertEqual(RDIdentity(privateKey: "-----BEGIN EC PRIVATE KEY-----\n...").telemetryKeyType, .ecdsa)
        XCTAssertEqual(RDIdentity(privateKey: "-----BEGIN RSA PRIVATE KEY-----\n...").telemetryKeyType, .rsa)
    }
}

final class ConnectionOutcomeTests: XCTestCase {
    /// A refused port is counted as refused because of the error's type,
    /// whatever the message says.
    func testARefusedPortCountsAsRefused() async throws {
        let machine = RDMachine(remoteAddress: "127.0.0.1", remotePort: "1", name: "closed")
        do {
            _ = try await machine.connectSSH(identity: nil, autoIdentities: [], timeout: .seconds(2))
            XCTFail("connected to a closed port")
        } catch let failure as RDMachine.SSHFailure {
            XCTAssertTrue(failure.unreachable)
            XCTAssertEqual(failure.outcome, .refused)
        }
    }
}
