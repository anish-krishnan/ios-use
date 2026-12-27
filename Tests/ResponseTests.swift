import XCTest

final class ResponseTests: XCTestCase {
    private let instant = Date(timeIntervalSince1970:1_800_000_000)
    private let route = RoutePreview(
        pickup:MapPoint(name:"River Pier",address:"Pier Road",latitude:37,longitude:-122),
        dropoff:MapPoint(name:"North Hall",address:"Main Street",latitude:38,longitude:-122))
    private func fares(age: TimeInterval = 0) -> PhoneResult {
        let rows = [FareRow(provider:.uber,amount:"$12.50",verified:true,note:"Both stops verified",
                            observed:instant.addingTimeInterval(-age)),
                    FareRow(provider:.lyft,amount:"$16.50",verified:true,note:"Both stops verified",
                            observed:instant)]
        return .fares(rows,summary:"UberX is cheapest at $12.50, $4.00 less than Lyft Standard.",
                      complete:true,route:route,now:instant)
    }

    private func response(_ text: String, citations: [Int] = [1,2,3,4],
                          against result: PhoneResult, now: Date? = nil,
                          historical: Bool = false) throws -> String? {
        let data = try JSONSerialization.data(withJSONObject:[
            "outcome":result.outcome.rawValue, "citations":citations, "answer":text
        ])
        return FinalResponse.validate(data,against:result,historical:historical,now:now ?? instant)
    }

    func testFareAssociationIsIndivisible() throws {
        let result = fares()
        let reply = try XCTUnwrap(response("[[1]]\n[[3]]\n[[4]]\nNo ride booked.",against:result))
        XCTAssertEqual(reply.components(separatedBy:"River Pier → North Hall").count,2)
        XCTAssertTrue(reply.contains("UberX at $12.50"))
        XCTAssertTrue(reply.contains("Lyft Standard at $16.50"))
        XCTAssertEqual(result.facts[2].route,result.facts[3].route)
        XCTAssertFalse(reply.contains("[["))
        for invalid in [
            "UberX is $16.50 and Lyft Standard is $12.50. No ride booked.",
            "UberX is $4.00. No ride booked.",
            "[[1]] Lyft Standard was $12.50. No ride booked.",
            "North Hall → River Pier · [[1]] No ride booked.",
            "[[1]] UberX costs [[4]]. No ride booked.",
            "[[3]] and [[4]]. No ride booked.",
            "[[1]] [[2]] No ride booked.",
            "[[1]] [[3]] [[3]]. No ride booked.",
            "[[1]] [[3]] [[4]]."
        ] {
            XCTAssertNil(try response(invalid,against:result),invalid)
        }
        XCTAssertNil(try response("[[1]] [[4]]. No ride booked.",citations:[1,2,3],against:result))
    }

    func testFreshnessIncludesDelayWritingAnswerAndDoesNotRefreshArchive() throws {
        let result = fares(age:59)
        let saved = try JSONDecoder().decode(PhoneResult.self,from:JSONEncoder().encode(result))
        XCTAssertEqual(saved,result)
        let draft = "[[1]] [[3]]. No ride booked."
        XCTAssertNotNil(try response(draft,against:saved))
        let later = instant.addingTimeInterval(2)
        XCTAssertNil(try response(draft,against:saved,now:later))
        XCTAssertNotNil(try response("Previously, " + draft,against:saved,now:later,historical:true))
        let stale = fares(age:61)
        XCTAssertEqual(stale.outcome,.partial)
        XCTAssertFalse(stale.facts.contains { $0.value.contains("$12.50") || $0.value.contains("$4.00") })
        XCTAssertNil(try response(draft,against:stale))
    }

    func testMultiScreenAndToolResultsDoNotPromoteUncertainty() throws {
        var ledger = TaskEvidence()
        let first = PhoneResult(.observed,[.init("Ferry","07:30",subject:"North landing")],
                                observedAt:instant)
        let unavailable = PhoneResult(.unverified,[.init("Rail","Timing unknown.",subject:"Return")],
                                      required:["Timing unknown."],observedAt:instant)
        ledger.record(first)
        ledger.record(first)
        ledger.record(unavailable)
        let later = instant.addingTimeInterval(5)
        let last = PhoneResult(.verified,[.init("Maps","14 minutes",subject:"walk")],observedAt:later)
        let result = ledger.finishing(with:last)
        XCTAssertEqual(result.outcome,.partial)
        XCTAssertEqual(result.facts.map(\.verification),[.verified,.observed,.unverified])
        XCTAssertEqual(result.facts.map(\.observedAt),[later,instant,instant])
        XCTAssertEqual(result.facts.map(\.subject),["walk","North landing","Return"])
        XCTAssertNil(try response("The walk takes 14 minutes.",citations:[1],against:result))
        XCTAssertNotNil(try response("The walk takes 14 minutes. Timing unknown.",citations:[1,3],against:result))
    }

    func testHistoricalContextIsBoundedAndContainsNoToolData() throws {
        let turns = (0..<8).map { i in
            ChatTurn(id:UUID(),question:"Q\(i)" + String(repeating:"x",count:500),calls:["private call"],
                     answer:"A\(i)" + String(repeating:"y",count:500),details:["private details"],
                     fares:[],sources:[],mapResults:["private place"],date:instant)
        }
        let context = ChatTurn.recentContext(turns)
        XCTAssertEqual(context.count,2)
        XCTAssertTrue(context[0].question.hasPrefix("Q6"))
        XCTAssertTrue(context[1].answer.hasPrefix("A7"))
        XCTAssertTrue(context.allSatisfy { $0.historical && $0.question.count <= 320 && $0.answer.count <= 480 })
        let json = String(decoding:try JSONEncoder().encode(context),as:UTF8.self)
        XCTAssertFalse(json.contains("private"))
    }

    func testLegacyRecordDoesNotAcquireFreshTimestamps() throws {
        let json = #"{"outcome":"observed","facts":[{"source":"Clock","value":"09:10"}],"required":[]}"#
        let result = try JSONDecoder().decode(PhoneResult.self,from:Data(json.utf8))
        XCTAssertNil(result.observedAt)
        XCTAssertNil(result.facts.first?.observedAt)
        XCTAssertEqual(result.facts.first?.value,"09:10")
    }
}
