import Foundation

// Synthetic, structured observations. No bridge to iOS or general-purpose input API.
struct Screen {
    enum Page { case destination, suggestions, offers, unknown }
    enum Control: Equatable {
        case field(id: String)
        case suggestion(id: String, address: String)
        case other(id: String, text: String)

        var id: String {
            switch self {
            case let .field(id), let .suggestion(id, _), let .other(id, _): id
            }
        }
    }
    struct Layout: Equatable {
        var foreground: Provider?
        var page: Page
        var trip: Trip
        var prompt = false
        var controls: [Control] = []
        var offers: [Offer] = []
    }
    var layout: Layout
    var observed: Date

    func issue(provider: Provider, now: Date, age: TimeInterval) -> Stop? {
        guard (0...age).contains(now.timeIntervalSince(observed)) else { return .expired }
        guard layout.foreground == provider, !layout.prompt else { return .blocked }
        return nil
    }

    func quote(provider: Provider, trip: Trip, now: Date) -> Result<Quote, Stop> {
        if let error = issue(provider: provider, now: now, age: 60) { return .failure(error) }
        guard layout.page == .offers else { return .failure(.blocked) }
        guard trip.valid, layout.trip == trip else { return .failure(.wrongTrip) }
        let matches = layout.offers.filter { $0.service == provider.standard }
        guard matches.count == 1, let offer = matches.first else { return .failure(.ambiguous) }
        guard offer.currency == "USD", let fare = Fare(offer.price) else { return .failure(.unreadable) }
        return .success(Quote(provider: provider, fare: fare, minutes: offer.minutes, observed: observed))
    }
}

// One simulated session, starting after the owner has opened a provider.
// Only typed mock events are returned. No operation dispatches input.
struct DryRun {
    enum Event: Equatable {
        case fillDestination(id: String, value: String)
        case chooseDestination(id: String)
        case readOffers
        case stop(Stop)
    }
    let provider: Provider
    let trip: Trip
    private var next: Screen.Page? = .destination

    init(provider: Provider, trip: Trip) {
        self.provider = provider
        self.trip = trip
    }

    mutating func step(first: Screen, recheck: Screen, now: Date) -> Event {
        guard let expected = next else { return .stop(.ended) }
        next = nil  // Every refusal and offer screen is terminal.
        for sample in [first, recheck] {
            if let error = sample.issue(provider: provider, now: now, age: 2) { return .stop(error) }
        }
        let layout = recheck.layout
        guard first.observed < recheck.observed, first.layout == layout else { return .stop(.changed) }
        guard trip.valid, layout.trip.pickup == trip.pickup else { return .stop(.wrongTrip) }
        if layout.page == .offers {
            guard layout.trip == trip else { return .stop(.wrongTrip) }
            return .readOffers
        }
        guard layout.page == expected, layout.offers.isEmpty else { return .stop(.blocked) }
        let ids = layout.controls.map(\.id)
        guard !ids.contains(""), Set(ids).count == ids.count else { return .stop(.ambiguous) }
        switch expected {
        case .destination:
            guard layout.trip.destination.isEmpty else { return .stop(.wrongTrip) }
            let fields = layout.controls.compactMap { if case let .field(id) = $0 { id } else { nil } }
            guard fields.count == 1, let id = fields.first else { return .stop(.ambiguous) }
            next = .suggestions
            return .fillDestination(id: id, value: trip.destination)
        case .suggestions:
            guard layout.trip == trip else { return .stop(.wrongTrip) }
            let matches = layout.controls.compactMap { control -> String? in
                guard case let .suggestion(id, address) = control, address == trip.destination else { return nil }
                return id
            }
            guard matches.count == 1, let id = matches.first else { return .stop(.ambiguous) }
            next = .offers
            return .chooseDestination(id: id)
        default:
            return .stop(.blocked)
        }
    }
}
