@testable import RayonSSH
import XCTest

final class SSHSilenceTests: XCTestCase {
    func testAListenerHearsHowThingsAreThenEachChangeThenTheEnd() async {
        let silence = SSHSilence()
        let since = Date(timeIntervalSince1970: 1000)
        silence.report(since: since)
        var updates = silence.updates().makeAsyncIterator()
        let first = await updates.next()
        XCTAssertEqual(first, .some(since))
        silence.report(since: nil)
        let second = await updates.next()
        XCTAssertEqual(second, .some(nil))
        silence.finish()
        let end = await updates.next()
        XCTAssertNil(end)
        // One who comes late hears that it is over.
        var late = silence.updates().makeAsyncIterator()
        _ = await late.next()
        let lateEnd = await late.next()
        XCTAssertNil(lateEnd)
    }
}
