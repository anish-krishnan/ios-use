import Foundation
import XCTest
@testable import QuoteLab

final class FixtureTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1000)

    func testReorderingWholeCardsPreservesPairing() throws {
        var window = Samples.window(.uber)
        window.children.reverse()
        let screen = try window.parse(provider: .uber, observed: now)
        let quote = try screen.quote(provider: .uber, trip: Samples.trip, now: now).get()
        XCTAssertEqual(quote.minutes, 4)
        XCTAssertEqual(quote.fare.low, 2000)
    }

    func testDoNotBorrowPriceFromNearbyCard() {
        var window = Samples.window(.uber)
        window.children[3].children.removeAll { $0.id == "price" }
        XCTAssertThrowsError(try window.parse(provider: .uber, observed: now))
    }

    func testTwoPricesInOneCardAreAmbiguous() {
        var window = Samples.window(.lyft)
        window.children[2].children.append(Node(.text, "price", "$0.01"))
        XCTAssertThrowsError(try window.parse(provider: .lyft, observed: now))
    }

    func testButtonWithPriceLabelCannotChangeFare() throws {
        var window = Samples.window(.waymo)
        window.children.append(Node(.button, "price", "$0.01"))
        let screen = try window.parse(provider: .waymo, observed: now)
        XCTAssertEqual(screen.layout.offers.first?.price, "$22.00")
        window.children[2].children[2] = Node(.button, "price", "$1.00")
        XCTAssertThrowsError(try window.parse(provider: .waymo, observed: now))
    }

    func testUnknownLayoutsAlertsAndWrongProviders() {
        var window = Samples.window(.lyft)
        XCTAssertThrowsError(try window.parse(provider: .uber, observed: now))
        window.children.append(Node(.group, "discounts"))
        XCTAssertThrowsError(try window.parse(provider: .lyft, observed: now))
        window.children.removeLast()
        window.children[2].children.append(Node(.alert, "login"))
        XCTAssertThrowsError(try window.parse(provider: .lyft, observed: now))
    }
}
