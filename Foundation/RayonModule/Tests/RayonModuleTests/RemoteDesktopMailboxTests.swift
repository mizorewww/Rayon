//
//  RemoteDesktopMailboxTests.swift
//  RayonModuleTests
//
//  Frames and cursors from a driver's threads, on their way to the canvas.
//

@testable import RayonModule
import CoreGraphics
import CoreVideo
import IOSurface
import XCTest

final class RemoteDesktopMailboxTests: XCTestCase {
    private func picture() -> RemoteDesktopPicture {
        RemoteDesktopPicture(surface: IOSurface(properties: [.width: 2, .height: 2, .bytesPerElement: 4, .pixelFormat: kCVPixelFormatType_32BGRA])!)
    }

    func testFramesWaitingForTheMainActorCollapseToTheLatest() throws {
        let mailbox = RemoteDesktopMailbox()
        let first = picture()
        let latest = picture()
        XCTAssertTrue(mailbox.post(frame: first, size: CGSize(width: 2, height: 2), desktopName: "host"))
        XCTAssertFalse(mailbox.post(frame: latest, size: CGSize(width: 2, height: 2), desktopName: nil))
        // A size change without a picture keeps the waiting picture.
        XCTAssertFalse(mailbox.post(frame: nil, size: CGSize(width: 4, height: 4), desktopName: nil))
        XCTAssertFalse(mailbox.post(cursor: nil))
        let mail = mailbox.take()
        XCTAssertTrue(mail.frame?.picture === latest)
        XCTAssertEqual(mail.frame?.size, CGSize(width: 4, height: 4))
        XCTAssertEqual(mail.frame?.desktopName, "host")
        let cursorUpdate = try XCTUnwrap(mail.cursor, "a hidden cursor is news too")
        XCTAssertNil(cursorUpdate)
        XCTAssertEqual(mailbox.takeFrameCount(), 2)
        // Taken: the next post asks for a trip again.
        XCTAssertTrue(mailbox.post(cursor: nil))
        XCTAssertNil(mailbox.take().frame)
    }

    /// A picture holds its surface in use, so a pool does not draw into it
    /// while it is shown, and lets go when it goes.
    func testAPictureHoldsItsSurfaceInUse() {
        let surface = IOSurface(properties: [.width: 4, .height: 4, .bytesPerElement: 4, .pixelFormat: kCVPixelFormatType_32BGRA])!
        XCTAssertFalse(surface.isInUse)
        var picture: RemoteDesktopPicture? = RemoteDesktopPicture(surface: surface)
        XCTAssertTrue(surface.isInUse)
        withExtendedLifetime(picture) {}
        picture = nil
        XCTAssertFalse(surface.isInUse)
    }
}
