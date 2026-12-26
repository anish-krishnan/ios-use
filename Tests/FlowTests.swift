import XCTest

final class FlowTests: XCTestCase {
    func testReadsResultBeforePassing() throws {
        var flow = Flow()
        var pad = Pad()
        for (key, expected) in zip(Key.allCases, ["0","1","12","12+","12+7"]) {
            XCTAssertEqual(try flow.next(Reading(display: expected)), key)
            pad.push(key)
        }
        XCTAssertFalse(flow.verified)
        XCTAssertEqual(pad.display, "19")
        XCTAssertNil(try flow.next(Reading(display: pad.display)))
        XCTAssertTrue(flow.verified)
        XCTAssertNil(try flow.next(Reading()))
    }

    func testExpressionDisplay() throws {
        var flow = Flow()
        for screen in ["0","1","12","12+","12+7","19"] { _ = try flow.next(Reading(display: screen)) }
        XCTAssertTrue(flow.verified)
    }

    func testInterruptionsLatchBeforeMoreInput() throws {
        for bad in [Reading(calculator: false), Reading(blocked: true), Reading(controls: [.two]),
                    Reading(controls: Key.allCases + [.two]), Reading(display: "19")] {
            var flow = Flow()
            _ = try flow.next(Reading())
            XCTAssertThrowsError(try flow.next(bad))
            XCTAssertThrowsError(try flow.next(Reading(display: "1")))
            XCTAssertEqual(flow.index, 1)
            XCTAssertFalse(flow.verified)
        }
    }

    func testCancelled() throws {
        var flow = Flow()
        flow.cancel()
        XCTAssertThrowsError(try flow.next(Reading()))
        XCTAssertEqual(flow.failure, .cancelled)
    }

    func testWrongResult() throws {
        var flow = Flow()
        for screen in ["0","1","12","12+","12+7"] { _ = try flow.next(Reading(display: screen)) }
        XCTAssertThrowsError(try flow.next(Reading(display: "18")))
        XCTAssertFalse(flow.verified)
    }

    func testOperatorMustBeVisibleBeforeContinuing() throws {
        for value in ["12","12×","12x","12−","7"] {
            var flow = Flow()
            for screen in ["0","1","12"] { _ = try flow.next(Reading(display: screen)) }
            XCTAssertThrowsError(try flow.next(Reading(display:value)))
            XCTAssertThrowsError(try flow.next(Reading(display:"12+")))
            XCTAssertEqual(flow.index,3)
        }
        var flow = Flow()
        for screen in ["0","1","12","12+"] { _ = try flow.next(Reading(display: screen)) }
        XCTAssertThrowsError(try flow.next(Reading(display:"7")))
        XCTAssertEqual(flow.index,4)
    }
}
