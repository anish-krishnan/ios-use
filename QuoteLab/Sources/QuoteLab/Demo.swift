import Foundation

enum Samples {
    static var trip: Trip { Trip(pickup: "10 Example Street", destination: "20 Sample Road") }

    static func window(_ provider: Provider) -> Node {
        func card(_ service: String, _ price: String, _ eta: String?) -> Node {
            var fields = [Node(.text, "class", service), Node(.text, "currency", "USD"),
                          Node(.text, "price", price)]
            if let eta { fields.append(Node(.text, "pickup", eta)) }
            return Node(.group, "ride", "", fields)
        }
        var children = [Node(.text, "from", trip.pickup), Node(.text, "to", trip.destination)]
        switch provider {
        case .uber:
            children.append(card("Premium", "$32.00", "2 min pickup"))
            children.append(card("UberX", "$20.00–$23.50", "4 min pickup"))
        case .lyft:
            children.append(card("Lyft", "$18.25", "7 min pickup"))
            children.append(card("Shared", "$14.50", "10 min pickup"))
        case .waymo:
            children.append(card("Waymo", "$22.00", nil))
        }
        children.append(Node(.button, "book", "Request ride"))
        return Node(.window, "demo.\(provider.rawValue).offers", "", children)
    }

    static func screens(at time: Date) -> [Provider: Screen] {
        var screens = [Provider: Screen]()
        for (provider, age) in [(Provider.uber, 12.0), (.lyft, 6.0), (.waymo, 0.0)] {
            screens[provider] = try? window(provider).parse(provider: provider, observed: time.addingTimeInterval(-age))
        }
        return screens
    }
}

public func sampleComparison() -> String {
    let now = Date()
    let table = Comparison(trip: Samples.trip, observations: Samples.screens(at: now), now: now)
    var lines = ["SYNTHETIC DEMO • Fictional prices and times", Samples.trip.pickup + " → " + Samples.trip.destination]
    for provider in Provider.allCases {
        guard let result = table.results[provider] else { continue }
        switch result {
        case let .success(q):
            let eta = q.minutes.map { "\($0) min pickup" } ?? "Pickup ETA unknown"
            lines.append([provider.rawValue, provider.standard, q.fare.display, eta, q.observed.ISO8601Format()].joined(separator: "  |  "))
        case let .failure(error):
            lines.append(provider.rawValue + " unavailable • " + error.rawValue)
        }
    }
    lines.append(table.cheapest.map { "Lowest estimate • " + $0.rawValue } ?? "No clear lowest estimate")
    return lines.joined(separator: "\n")
}
