import XCTest
final class RunLogTests: XCTestCase {
    private func make() -> CheckRun {
        CheckRun(id:UUID(), date:Date(), source:"Button", first:true, system:"27.3.1",
                 routes:[.cellular], seconds:5, result:"Verified 19", keys:5)
    }

    func testCellularQualification() {
        var item = make()
        XCTAssertTrue(item.cellularPass)
        item.routes = [.cellular,.wifi,.cellular]
        XCTAssertFalse(item.cellularPass)
        item.routes = [.offline]
        XCTAssertFalse(item.cellularPass)
        item = make()
        item.seconds = nil
        XCTAssertFalse(item.cellularPass)
        item = make()
        item.keys = 4
        XCTAssertFalse(item.cellularPass)
        for (source, first) in [("Mac",true),("Button",false)] {
            let run = CheckRun(id:UUID(), date:Date(), source:source, first:first, system:"27",
                            routes:[.cellular],seconds:6,result:"Verified 19",keys:5)
            XCTAssertFalse(run.cellularPass)
        }
    }
    func testRetentionAndInterruptedRun() throws {
        let file = FileManager.default.temporaryDirectory.appending(path:UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:file) }
        let log = RunLog(file:file)
        for _ in 0..<13 { try log.record(make()) }
        var run = make()
        run.seconds = nil
        run.result = "Reading"
        try log.record(run)
        XCTAssertTrue(log.read()[0].outcome.hasPrefix("Interrupted"))
        run.seconds = 4
        run.result = "Verified 19"
        try log.record(run)
        let saved = log.read()
        XCTAssertEqual(saved.count,12)
        XCTAssertEqual(saved.filter{$0.id == run.id}.count,1)
        XCTAssertTrue(saved[0].cellularPass)
    }
}
