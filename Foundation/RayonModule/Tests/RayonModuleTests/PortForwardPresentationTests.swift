//
//  PortForwardPresentationTests.swift
//  RayonModuleTests
//

import RayonDesign
@testable import RayonModule
import Testing

@Suite
struct PortForwardPresentationTests {
    typealias Lifecycle = PortForwardContext.Lifecycle

    enum ExpectedStatus: Sendable {
        case running, success, danger, off

        var rxStatus: RXStatus {
            switch self {
            case .running: .running
            case .success: .success
            case .danger: .danger
            case .off: .off
            }
        }
    }

    struct StateCase: Sendable {
        let state: Lifecycle?
        let running: Bool
        let status: ExpectedStatus
    }

    @Test(arguments: [
        StateCase(state: .awaitingConnect, running: true, status: .running),
        StateCase(state: .awaitingConnect, running: false, status: .running),
        StateCase(state: .openingChannel, running: true, status: .running),
        StateCase(state: .openingChannel, running: false, status: .running),
        StateCase(state: .forwardRunning, running: true, status: .success),
        StateCase(state: .forwardRunning, running: false, status: .off),
        StateCase(state: .failedConnect, running: true, status: .danger),
        StateCase(state: .failedConnect, running: false, status: .danger),
        StateCase(state: .failedAuthenticate, running: true, status: .danger),
        StateCase(state: .failedAuthenticate, running: false, status: .danger),
        StateCase(state: .portInUse, running: true, status: .danger),
        StateCase(state: .portInUse, running: false, status: .danger),
        StateCase(state: .forwardStopped, running: true, status: .danger),
        StateCase(state: .forwardStopped, running: false, status: .off),
        StateCase(state: .terminating, running: true, status: .running),
        StateCase(state: .terminating, running: false, status: .off),
        StateCase(state: .terminated, running: true, status: .running),
        StateCase(state: .terminated, running: false, status: .off),
        StateCase(state: nil, running: true, status: .running),
        StateCase(state: nil, running: false, status: .off),
    ])
    func statusFollowsLifecycleAndRunningFlag(_ item: StateCase) {
        let presentation = PortForwardPresentation(state: item.state, running: item.running)
        #expect(presentation.status == item.status.rxStatus)
        #expect(!presentation.text.isEmpty)
    }

    @Test(arguments: Lifecycle.allCases)
    func lifecycleRawValuesRoundTripAndProduceText(state: Lifecycle) {
        #expect(Lifecycle(rawValue: state.rawValue) == state)
        #expect(!PortForwardPresentation(state: state, running: true).text.isEmpty)
        #expect(!PortForwardPresentation(state: state, running: false).text.isEmpty)
    }

    @Test
    func commandPreviewFillsPlaceholdersUntilComplete() {
        #expect(RDPortForward(forwardOrientation: .dynamicSOCKS, bindPort: 0).commandPreview == "ssh -D 1080 <server>")
        #expect(RDPortForward(forwardOrientation: .listenLocal, bindPort: 8080, targetPort: 0).commandPreview == "ssh -L 8080:127.0.0.1:port <server>")
        #expect(RDPortForward(forwardOrientation: .listenRemote, bindPort: 0, targetHost: "db", targetPort: 5432).commandPreview == "ssh -R port:db:5432 <server>")
    }
}
