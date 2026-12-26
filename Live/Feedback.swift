import Foundation

enum LiveStep: Equatable {
    case wait, verified, partial, stop
}

struct Feedback {
    private(set) var attempts = 0
    private(set) var result = LiveStep.wait
    private(set) var stable = false
    private var previous: String?

    // A second observation can resolve loading. Never retry the actual action.
    mutating func accept(_ fact: String, confirmingPlace: Bool, checkingRoute: Bool = false, visualFallback: Bool = false) -> LiveStep {
        guard result == .wait else { return result }
        attempts += 1
        stable = previous == fact
        if ["focus","prompt","blocked","unreadable","complex","cancelled"].contains(fact) || fact.hasPrefix("!") {
            result = .stop
        } else if previous == fact && (!confirmingPlace || fact == "place") && (!checkingRoute || fact.hasPrefix("bound:")) {
            result = .verified
        } else if checkingRoute && visualFallback && stable && fact.hasPrefix("preview.") && fact.contains(".noAmount.") && !fact.contains(".airport.") {
            // An accessibility tree with no prices can stay identical indefinitely.
            // Hand off to independent visual verification instead of accepting it.
            result = .partial
        } else if attempts >= 5 {
            result = .partial
        }
        previous = fact
        return result
    }
}

enum PlaceDecision {
    static func directIndex(_ labels: [String], query: String) -> Int? {
        guard !labels.isEmpty else { return nil }
        let exact = labels.indices.filter { labels[$0].caseInsensitiveCompare(query) == .orderedSame }
        if exact.count == 1 { return exact[0] }
        let candidates = labels.indices.filter { IntentGate.containsWord(query,in:labels[$0]) }
        if candidates.count == 1 && candidates[0] == 0 { return 0 }
        if labels.count == 1 { return 0 }
        return nil
    }
}

// Separate the local, temporary display value from fixed diagnostic categories.
// An amount alone is never sufficient evidence for a route comparison.
struct RideReading {
    let category: String
    let amount: String?
    let matched: Bool
    init(_ raw: String, feedback: Feedback) {
        let parts = raw.components(separatedBy:"|")
        let bound = raw.hasPrefix("bound:")
        let price = bound ? String(raw.dropFirst(6)) : (parts.count == 2 ? parts[1] : "")
        matched = bound && feedback.result == .verified && feedback.stable
        category = matched ? "verified" : (raw.hasPrefix("preview.") ? parts[0] : "unconfirmed")
        let eligible = matched || (category.hasSuffix(".oneClassPrice") && feedback.result == .partial)
        if eligible && feedback.stable && price.range(of:#"^\$[0-9]{1,4}\.[0-9]{2}$"#,options:.regularExpression) != nil {
            amount = price
        } else {
            amount = nil
        }
    }
}

struct FareSample {
    let provider: PhoneApp
    let reading: RideReading
    let route: RoutePreview
    let time: TimeInterval

    static func cheapest(_ samples: [Self], for apps: [PhoneApp], now: TimeInterval) -> [PhoneApp] {
        guard let first = samples.first, apps.count > 1, Set(apps).count == apps.count,
              samples.count == apps.count, Set(samples.map(\.provider)) == Set(apps),
              apps.allSatisfy(\.ride), samples.allSatisfy({
                  $0.reading.matched && $0.route == first.route && $0.time <= now && now - $0.time <= 60
              }) else { return [] }
        let prices = samples.compactMap(\.cents)
        guard prices.count == samples.count, let minimum = prices.min(), minimum > 0 else { return [] }
        return samples.indices.filter { prices[$0] == minimum }.map { samples[$0].provider }
    }
}

extension PhoneApp {
    var fareTitle: String {
        switch self {
        case .uber: "UberX"
        case .lyft: "Lyft Standard"
        default: rawValue
        }
    }
}

struct FareRow: Identifiable, Codable, Sendable {
    let provider: PhoneApp
    let amount: String?
    let verified: Bool
    let note: String
    let observed: Date
    var lowest = false
    var id: String { provider.rawValue }
    var title: String { provider.fareTitle }
    var evidence: String {
        title + " • " + (amount ?? "No price") + " • " + note
    }
}

extension FareSample {
    struct Comparison {
        let winners: [PhoneApp]
        let summary: String
    }

    // Use the same fresh, complete set for the sentence and the highlighted rows.
    static func comparison(_ samples: [Self], for apps: [PhoneApp], now: TimeInterval) -> Comparison? {
        let winners = cheapest(samples, for: apps, now: now)
        guard !winners.isEmpty,
              let first = samples.first(where: { winners.contains($0.provider) }),
              let amount = first.reading.amount, let lowest = first.cents else { return nil }
        let names = winners.map(\.fareTitle).formatted(.list(type: .and))
        if winners.count > 1 {
            return Comparison(winners: winners, summary: "\(names) are tied for cheapest at \(amount).")
        }
        let rest = samples.filter { !winners.contains($0.provider) }
        guard let next = rest.compactMap(\.cents).min() else { return nil }
        let runners = rest.filter { $0.cents == next }.map { $0.provider.fareTitle }.formatted(.list(type: .and))
        let difference = next - lowest
        let savings = String(format: "$%d.%02d", difference / 100, difference % 100)
        return Comparison(winners: winners, summary: "\(names) is cheapest at \(amount), \(savings) less than \(runners).")
    }

    private var cents: Int? {
        guard let amount = reading.amount else { return nil }
        return Int(amount.dropFirst().replacingOccurrences(of: ".", with: ""))
    }

    // A partial comparison names the two providers explicitly. Never let
    // a missing third quote turn into a claim about the cheapest overall.
    static func pairSummary(_ samples:[Self], for apps:[PhoneApp], now:TimeInterval) -> String? {
        guard apps.count == 3, Set(apps).count == 3, apps.allSatisfy(\.ride) else { return nil }
        let pair = samples.filter { $0.reading.matched && $0.reading.amount != nil }
        let names = pair.map(\.provider)
        guard pair.count == 2, Set(names).isSubset(of:Set(apps)),
              !cheapest(pair,for:names,now:now).isEmpty,
              let missing = apps.first(where:{ !names.contains($0) }),
              let a = pair[0].cents, let b = pair[1].cents else { return nil }
        let excluded = " I couldn’t verify " + missing.rawValue + " for this route."
        if a == b { return names[0].rawValue + " and " + names[1].rawValue + " are tied." + excluded }
        let difference = String(format:"$%d.%02d",abs(a-b)/100,abs(a-b)%100)
        return names[a < b ? 0 : 1].rawValue + " is " + difference + " less than " + names[a < b ? 1 : 0].rawValue + "." + excluded
    }
}

extension RideReading {
    static func lyftHeader(_ first:String,_ second:String,route:RoutePreview,catalog:PickupCatalog? = nil) -> (reading:Self,site:PickupCatalog.Match?)? {
        guard first == second else { return nil }
        let parts = first.components(separatedBy:"|")
        guard parts.count == 2 else { return nil }
        let flags = parts[0].components(separatedBy:".")
        guard flags.count == 7, flags.first == "vision", flags[2] == "1", flags[4] == "1", flags[5] == "0" else { return nil }
        let site:PickupCatalog.Match?
        if flags[6] == "orderedStops", flags[1] == "1" {site=nil}
        else {
            guard let catalog,catalog.venue == route.pickup,flags[6].hasPrefix("site"),
                  let index=Int(flags[6].dropFirst(4)),catalog.entries.indices.contains(index),
                  flags[6]=="site"+String(index) else { return nil }
            site=catalog.entries[index]
        }
        var feedback = Feedback()
        for frame in [first,second] {
            guard let token = frame.components(separatedBy:"|").last else { return nil }
            _ = feedback.accept("bound:" + token,confirmingPlace:false,checkingRoute:true)
        }
        let reading = Self("bound:" + parts[1],feedback:feedback)
        guard reading.amount != nil else { return nil }
        return (reading,site)
    }
}
