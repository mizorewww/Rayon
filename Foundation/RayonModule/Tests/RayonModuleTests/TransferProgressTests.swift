//
//  TransferProgressTests.swift
//  RayonModuleTests
//

@testable import RayonModule
@testable import RayonSSH
import Testing

@Suite @MainActor
struct TransferProgressTests {
    @Test
    func oneFileCountsByItsBytes() {
        let transfer = FileTransferContext.TransferProgress()
        #expect(transfer.fraction == nil)
        transfer.begin(0, of: 1)
        #expect(transfer.fraction == nil)
        transfer.report(SFTPProgress(file: "a", completed: 25, total: 100, bytesPerSecond: 5))
        #expect(transfer.fraction == 0.25)
    }

    @Test
    func theFileUnderWayCountsAmongTheOthers() {
        let transfer = FileTransferContext.TransferProgress()
        transfer.begin(1, of: 4)
        #expect(transfer.fraction == 0.25)
        transfer.report(SFTPProgress(file: "b", completed: 50, total: 100, bytesPerSecond: 5))
        #expect(transfer.fraction == 0.375)
        transfer.begin(2, of: 4)
        #expect(transfer.fraction == 0.5)
    }
}
