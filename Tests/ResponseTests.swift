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

extension ResponseTests {
    func testOlderRecordsCannotSupplyReceiptsOrPromoteARead() throws {
        let json = #"{"facts":[{"source":"Clock","value":"Started a timer"}],"outcome":"observed","required":[]}"#
        let prior = try JSONDecoder().decode(PhoneResult.self,from:Data(json.utf8))
        XCTAssertNil(prior.receipt)
        var ledger = TaskEvidence()
        let timer = PhoneResult(.verified,[.init("Clock","10 minutes")],observedAt:instant,receipt:.timer)
        XCTAssertEqual(try JSONDecoder().decode(PhoneResult.self,from:JSONEncoder().encode(timer)),timer)
        ledger.record(timer)
        let read = PhoneResult.screen(.init(app:"Clock",rows:[.init("09:58")]),citing:[0])
        XCTAssertEqual(ledger.finishing(with:read).receipt,.screen)
        XCTAssertEqual(fares().receipt,.preview)
    }

    func testDifferentSubjectsCannotBorrowEachOthersTimes() throws {
        let result = PhoneResult(.observed,[
            .init("Gallery","08:00",subject:"North"),
            .init("Gallery","09:30",subject:"South")
        ],receipt:.screen)
        let citations = [1,2]
        let text = try XCTUnwrap(response("[[2]]\n[[1]]",citations:citations,against:result))
        XCTAssertTrue(text.contains("North · 08:00"))
        XCTAssertTrue(text.contains("South · 09:30"))
        for draft in ["North opens at 09:30 and South at 08:00.", "North opens at [[2]]\n[[1]]",
                      "South\n[[1]]\nNorth\n[[2]]", "[[1]]\n[[2]]\n09:30", "[[1]]\n[[1]]"] {
            XCTAssertNil(try response(draft,citations:citations,against:result),draft)
        }
        XCTAssertNil(try response("South opens at 08:00.",citations:[1],against:result))
        XCTAssertNil(try response("[[1]]\n[[2]]",citations:[1],against:result))
        let gallery = AgentPage(app:"Gallery",rows:[.init("North · 08:00"),.init("South · 09:30")])
        let screen = PhoneResult.screen(gallery,citing:[0,1])
        XCTAssertNil(try response("South\n[[1]]\nNorth\n[[2]]",citations:citations,against:screen))
        XCTAssertNotNil(try response("[[1]]\n[[2]]",citations:citations,against:screen))
    }

    func testMultiToolMeasurementsKeepRoutesUnitsAndStatusTogether() throws {
        var evidence = TaskEvidence()
        let trip = RouteInput(pickup:"River Pier",dropoff:"North Hall")
        evidence.record(.init(.verified,[.init("Maps","14 minutes",subject:"walk",route:trip)],receipt:.travel))
        let result = evidence.finishing(with:.init(.verified,[.init("Clock","2 hours",subject:"countdown")],receipt:.timer))
        let correct = try XCTUnwrap(response("[[1]]\n[[2]]",citations:[1,2],against:result))
        XCTAssertTrue(correct.contains("Clock · countdown · 2 hours"))
        XCTAssertTrue(correct.contains("River Pier → North Hall · Maps · walk · 14 minutes"))
        for invalid in ["The walk is 2 hours and the countdown is 14 minutes.",
                        "The countdown is 2 minutes and the walk is 14 hours.",
                        "North Hall → River Pier\n[[2]]\n[[1]]"] {
            XCTAssertNil(try response(invalid,citations:[1,2],against:result),invalid)
        }
        XCTAssertNil(try response("The walk from North Hall to River Pier takes 14 minutes.",citations:[2],against:result))
        let conversion = PhoneResult(.verified,[.init("Calculation","2.25 hours",subject:"duration")],receipt:.time)
        XCTAssertNil(try response("The duration is 2.25 minutes.",citations:[1],against:conversion))
        XCTAssertNotNil(try response("[[1]]",citations:[1],against:conversion))
    }

    func testTimerAndFutureTimeCannotTradeValuesOrLoseTheVerifiedInterval() throws {
        var ledger = TaskEvidence()
        ledger.record(.init(.verified,[.init("Clock","10 minutes")],required:["10 minutes"],receipt:.timer))
        let result = ledger.finishing(with:.init(.verified,[.init("Device time","11:30",subject:"In 30 minutes")],receipt:.time))
        XCTAssertNil(try response("Clock · 11:30. In 30 minutes · 10 minutes.",citations:[1,2],against:result))
        XCTAssertNil(try response("[[1]]",citations:[1],against:result))
        XCTAssertEqual(try response("[[2]]\n[[1]]",citations:[1,2],against:result),
                       "Clock · 10 minutes\nDevice time · In 30 minutes · 11:30")
    }

    func testUnrelatedTextValuesStayWithTheirSubjects() throws {
        let result = PhoneResult(.observed,[.init("North","Closed"),.init("South","Open")])
        XCTAssertNil(try response("North is open, South is closed.",citations:[1,2],against:result))
        XCTAssertNotNil(try response("[[1]]\n[[2]]",citations:[1,2],against:result))
    }

    func testRepeatedControlEvidenceKeepsOneRowReplyNatural() throws {
        let page = AgentPage(app:"Rail",rows:[.init("Oakland · 2 passengers · 08:25, 09:10")])
        let result = PhoneResult.screen(page,citing:[0],completed:[(.entry(nil,"Oakland"),instant),(.picker("Travelers",2),instant)])
        let text = "For 2 passengers, Oakland departures are at 08:25 and 09:10."
        XCTAssertEqual(try response(text,citations:[1,2,3],against:result),text)
        XCTAssertNotNil(try response("[[1]]",citations:[1],against:result))
        XCTAssertNil(try response(text,citations:[2,3],against:result))
    }
}
