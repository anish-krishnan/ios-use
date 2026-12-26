import Foundation
import XCTest
@testable import QuoteLab

final class QuoteTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1000)
    let trip = Samples.trip
    var screens: [Provider: Screen] { Samples.screens(at: now) }
    func compare(_ samples: [Provider: Screen]) -> Comparison {
        Comparison(trip: trip, observations: samples, now: now)
    }

    func testThreeQuotesAndOptionalPickup() throws {
        let table = compare(screens)
        XCTAssertEqual(table.cheapest, .lyft)
        let uber = try XCTUnwrap(table.results[.uber]).get()
        XCTAssertEqual(uber.fare.low, 2000)
        XCTAssertEqual(uber.fare.high, 2350)
        XCTAssertEqual(uber.minutes, 4)
        XCTAssertEqual(uber.observed, now.addingTimeInterval(-12))
        let waymo = try XCTUnwrap(table.results[.waymo]).get()
        XCTAssertNil(waymo.minutes)
    }

    func testOverlappingPricesAndTie() {
        for price in ["$20.00", "$17.00–$21.00", "$22.00"] {
            var data = screens
            data[.lyft]?.layout.offers[0].price = price
            XCTAssertNil(compare(data).cheapest)
        }
    }

    func testUnclearPrice() {
        for text in ["$19", "from $19.00", "$2.099", "$12.00–$11.00", "$0.00",
                     "$10.00\nBook now", "$12.00 + fees", "$9.00–", "£12.00", "-$11.20"] {
            XCTAssertNil(Fare(text))
        }
    }

    func testArrivalTimeIsNotPickup() throws {
        var data = screens
        data[.uber]?.layout.offers[1].pickupTime = "15 min to destination"
        XCTAssertNil(try XCTUnwrap(compare(data).results[.uber]).get().minutes)
    }

    func testUnreliableScreensYieldPartialResults() throws {
        let cases: [(Stop, (inout Screen) -> Void)] = [
            (.expired, { $0.observed = self.now.addingTimeInterval(-61) }),
            (.expired, { $0.observed = self.now.addingTimeInterval(1) }),
            (.blocked, { $0.layout.foreground = .lyft }),
            (.blocked, { $0.layout.prompt = true }),
            (.blocked, { $0.layout.page = .unknown }),
            (.wrongTrip, { $0.layout.trip = Trip(pickup: "Wrong", destination: self.trip.destination) }),
            (.wrongTrip, { $0.layout.trip = Trip(pickup: self.trip.pickup, destination: "Wrong") }),
            (.unreadable, { $0.layout.offers[1].currency = "CAD" }),
            (.ambiguous, { $0.layout.offers += $0.layout.offers }),
            (.ambiguous, { $0.layout.offers[1].service = "Premium" }),
        ]
        for (reason, mutate) in cases {
            var data = screens
            mutate(&data[.uber]!)
            let table = compare(data)
            XCTAssertNil(table.cheapest)
            let result = try XCTUnwrap(table.results[.uber])
            XCTAssertThrowsError(try result.get()) { XCTAssertEqual($0 as? Stop, reason) }
            XCTAssertNoThrow(try XCTUnwrap(table.results[.lyft]).get())
        }
    }

    func testUnavailableProvider() {
        var data = screens
        data.removeValue(forKey: .waymo)
        XCTAssertNil(compare(data).cheapest)
    }
}
