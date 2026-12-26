import Foundation

enum Provider: String, CaseIterable {
    case uber = "Uber", lyft = "Lyft", waymo = "Waymo"
    var standard: String {
        switch self {
        case .uber: "UberX"
        case .lyft: "Lyft"
        case .waymo: "Waymo"
        }
    }
}

struct Trip: Equatable {
    let pickup: String
    let destination: String
    var valid: Bool {
        !pickup.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !destination.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        pickup != destination
    }
}

struct Fare: Equatable {
    let low: Int
    let high: Int

    // Deliberately accept only USD in the synthetic fixture format.
    init?(_ text: String) {
        let parts = text.components(separatedBy: "–")
        guard (1...2).contains(parts.count) else { return nil }
        var cents = [Int]()
        for part in parts {
            guard let match = part.wholeMatch(of: /\$([0-9]{1,4})\.([0-9]{2})/),
                  let dollars = Int(match.1), let fraction = Int(match.2) else { return nil }
            cents.append(dollars * 100 + fraction)
        }
        guard let first = cents.first, let last = cents.last, first > 0, first <= last else { return nil }
        low = first
        high = last
    }

    var display: String {
        func usd(_ cents: Int) -> String { String(format: "$%d.%02d", cents / 100, cents % 100) }
        return "USD " + (low == high ? usd(low) : usd(low) + "–" + usd(high))
    }
}

struct Offer: Equatable {
    var service: String
    var currency: String
    var price: String
    var pickupTime: String?

    var minutes: Int? {
        guard let match = pickupTime?.wholeMatch(of: /([1-9][0-9]?) min pickup/) else { return nil }
        return Int(match.1)
    }
}

struct Quote {
    let provider: Provider
    let fare: Fare
    let minutes: Int?
    let observed: Date
}

enum Stop: String, Error {
    case missing = "no observation"
    case changed = "screen changed"
    case blocked = "unexpected screen or prompt"
    case wrongTrip = "trip mismatch"
    case expired = "stale or future observation"
    case ambiguous = "missing or ambiguous match"
    case unreadable = "unclear fare or currency"
    case ended = "session ended"
}

struct Comparison {
    let results: [Provider: Result<Quote, Stop>]

    init(trip: Trip, observations: [Provider: Screen], now: Date) {
        results = Dictionary(uniqueKeysWithValues: Provider.allCases.map { provider in
            guard let screen = observations[provider] else {
                return (provider, Result<Quote, Stop>.failure(.missing))
            }
            return (provider, screen.quote(provider: provider, trip: trip, now: now))
        })
    }

    // A partial table or overlapping estimates cannot establish a unique winner.
    var cheapest: Provider? {
        let offers = results.values.compactMap { try? $0.get() }
        guard offers.count == Provider.allCases.count else { return nil }
        return offers.first { candidate in
            offers.allSatisfy { $0.provider == candidate.provider || candidate.fare.high < $0.fare.low }
        }?.provider
    }
}
