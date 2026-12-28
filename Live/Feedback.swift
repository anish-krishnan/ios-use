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
    mutating func accept(_ fact: String, confirmingPlace: Bool, checkingRoute: Bool = false, stopOnEmpty: Bool = false) -> LiveStep {
        guard result == .wait else { return result }
        attempts += 1
        stable = previous == fact
        if ["focus","prompt","blocked","unreadable","complex","cancelled"].contains(fact) || fact.hasPrefix("!") {
            result = .stop
        } else if previous == fact && (!confirmingPlace || fact == "place") && (!checkingRoute || fact.hasPrefix("bound:")) {
            result = .verified
        } else if checkingRoute && stopOnEmpty && stable && fact.hasPrefix("preview.") && fact.contains(".noAmount.") && !fact.contains(".airport.") {
            // An accessibility tree with no prices can stay identical indefinitely.
            // Return partial evidence without accepting it.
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

    // Admit fresh evidence at the comparison boundary, including a
    // well-grounded observation even when native corroboration is absent.
    static func samples(_ rows:[FareRow], task:UUID, route:RoutePreview, now:Date) -> [Self] {
        rows.compactMap { row in
            guard row.eligible(for:route,now:now), let price = row.amount,
                  row.screen == nil || row.screen?.observation.task == task else { return nil }
            return Self(provider:row.provider,reading:RideReading(previewAmount:price,corroborated:row.verified),
                        route:route,time:row.observed.timeIntervalSinceReferenceDate)
        }
    }

    private var comparable:Bool { (reading.matched || reading.category == "observed") && reading.amount != nil }

    static func cheapest(_ samples: [Self], for apps: [PhoneApp], now: TimeInterval) -> [PhoneApp] {
        guard let first = samples.first, apps.count > 1, Set(apps).count == apps.count,
              samples.count == apps.count, Set(samples.map(\.provider)) == Set(apps),
              apps.allSatisfy(\.ride), samples.allSatisfy({
                  $0.comparable && $0.route == first.route && $0.time <= now && now - $0.time <= 60
              }) else { return [] }
        let prices = samples.compactMap(\.cents)
        guard prices.count == samples.count, let minimum = prices.min(), minimum > 0 else { return [] }
        return samples.indices.filter { prices[$0] == minimum }.map { samples[$0].provider }
    }
}

struct FareRow: Identifiable, Codable, Sendable {
    let provider: PhoneApp
    let amount: String?
    let verified: Bool
    let note: String
    let observed: Date
    var lowest = false
    var screen:ScreenEvidence? = nil

    static func screenAmount(_ data:Data) -> String? {
        struct Answer:Decodable { let fare:String? }
        guard let amount = try? JSONDecoder().decode(Answer.self,from:data).fare,
              amount.range(of:#"^[$][0-9]{1,4}\.[0-9]{2}\z"#,options:.regularExpression) != nil,
              amount != "$0.00" else { return nil }
        return amount
    }

    // A model reading cannot promote an unverified route or override a
    // conflicting price. It can fill a gap as a clearly labeled excerpt.
    func checked(against price:String) -> Self {
        if amount == price { return self }
        let conflict = amount != nil
        return Self(provider:provider,amount:conflict ? nil : price,verified:false,
                    note:conflict ? "Screen prices disagree" : "Sol screen reading · unverified",observed:observed)
    }
    var id: String { provider.rawValue }
    var title: String { provider.fareTitle }
    // Older chats included the evidence status in the trip notes.
    var tripNote: String {
        guard verified || isObservation else { return note }
        for status in ["Observed by Sol","Both stops and fare corroborated","Both stops verified","Landmarks verified"] {
            if note == status { return "" }
            let prefix = status + " · "
            if note.hasPrefix(prefix) { return String(note.dropFirst(prefix.count)) }
        }
        return note
    }
    var evidence: String {
        [title,amount ?? "No price",tripNote].filter { !$0.isEmpty }.joined(separator:" • ")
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
        let pair = samples.filter(\.comparable)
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
    fileprivate init(previewAmount:String,corroborated:Bool = true) {
        category = corroborated ? "verified" : "observed"
        amount = previewAmount
        matched = corroborated
    }

    // Try the existing conservative accessibility matcher without using
    // Sol's proposed price. This path can corroborate or contradict a claim.
    static func independentPrice(rows:[AgentRow],route:RoutePreview,product:String,singleProduct:Bool,
                                 catalog:PickupCatalog?) -> String? {
        let amounts = Set(rows.flatMap { row in
            row.text.matches(of:#/[$][0-9]{1,4}[.][0-9]{2}/#).map { String($0.output) }
        })
        guard amounts.count <= 12 else { return nil }
        let supported = amounts.filter {
            preview(rows:rows,route:route,product:product,singleProduct:singleProduct,amount:$0,catalog:catalog) != nil
        }
        return supported.count == 1 ? supported.first : nil
    }

    // One local observation. The caller must recheck the same route, site and
    // amount on a fresh, unblocked preview before including it in a comparison.
    static func preview(rows:[AgentRow], route:RoutePreview, product:String, singleProduct:Bool,
                        amount:String, catalog:PickupCatalog?) -> (reading:RideReading,site:PickupCatalog.Match?)? {
        func clean(_ text:String) -> String {
            text.lowercased().split(whereSeparator:\.isWhitespace).joined(separator:" ")
        }
        func matches(_ text:String,_ pattern:String) -> Bool {
            text.range(of:pattern,options:.regularExpression) != nil
        }
        let from = clean(route.pickup.name), to = clean(route.dropoff.name), name = clean(product)
        guard route.pickup.valid, route.dropoff.valid, from != to, !from.isEmpty, !to.isEmpty, !name.isEmpty,
              route.pickup.latitude != route.dropoff.latitude || route.pickup.longitude != route.dropoff.longitude,
              matches(amount,#"^[$](?:0|[1-9][0-9]{0,3})[.][0-9]{2}\z"#), amount != "$0.00",
              (1...180).contains(rows.count), !rows.contains(where:{ !$0.struckText.isEmpty }) else { return nil }
        let sites = (catalog?.venue == route.pickup ? catalog?.entries ?? [] : []).filter { $0.label != to }
        let origins = Set([from] + sites.map(\.label))
        var starts = Set<String>(), ends = Set<String>(), headers = [String]()
        var fareCount = 0, amountCount = 0

        // Group only fragments on a common baseline. AX frames are in points,
        // OCR centers in thousandths. Neither input order nor a fixed card
        // location establishes a relationship between a product and an amount.
        typealias Fragment = (text:String,x:Int,right:Int,y:Int)
        var parts = [Fragment]()
        let ocr = rows.first?.position?.count == 2
        for row in rows {
            guard let p = row.position, p.count == (ocr ? 2 : 4),
                  p.allSatisfy({ (0...(ocr ? 1000 : 10000)).contains($0) }),
                  ocr || (p[2] > 0 && p[3] > 0) else { return nil }
            let text = clean(row.text)
            if text.isEmpty { continue }
            parts.append((text,p[0],ocr ? p[0] : p[0]+p[2],ocr ? p[1] : p[1]+p[3]/2))
        }
        let escaped = NSRegularExpression.escapedPattern(for:name)
        let label = #"^"# + escaped + #"(?: [1-8])?(?: [0-9]{1,2} mins?)?$"#
        var rest = parts.sorted { $0.y < $1.y }[...]
        while let first = rest.first {
            let line = rest.prefix { $0.y-first.y <= (ocr ? 12 : 7) }.sorted { $0.x < $1.x }
            rest = rest.dropFirst(line.count)
            let text = line.map(\.text).joined(separator:" ")
            let separated = zip(line,line.dropFirst()).allSatisfy { $0.right + (ocr ? 45 : 0) <= $1.x }
            if matches(text,#"%|\b(?:promo|save|discount|average|avg|original|credit|balance|cheaper|expired|stale)\b"#) { return nil }
            if text.contains("$") {
                let prices = text.filter { $0 == "$" }.count
                amountCount += prices
                let prefix = String(text.prefix { $0 != "$" }).replacingOccurrences(of:#"[ ·,:]+"#,with:" ",options:.regularExpression)
                    .trimmingCharacters(in:.whitespaces)
                let target = matches(prefix,label) || (singleProduct && ["","total","fare","ride fare"].contains(prefix))
                if !target {
                    // Other products can have their own prices. A second loose
                    // amount or qualified version of our product is ambiguous.
                    if singleProduct || prefix.isEmpty || prefix.contains(name) || text.contains(amount) { return nil }
                    continue
                }
                guard separated, prices == 1, text.hasSuffix(amount) else { return nil }
                fareCount += 1
                continue
            }
            let start = #"^(?:pick[ -]?up(?: location| address)?|from|origin)\b[ ·,:]*"#
            let end = #"^(?:drop[ -]?off(?: location| address)?|destination|to)\b[ ·,:]*"#
            let pair = text.replacingOccurrences(of:#"\s*(?:→|->|>)\s*| to "#,with:"→",options:.regularExpression)
                .components(separatedBy:"→")
            if pair.count > 1 {
                guard pair.count == 2, separated else { return nil }
                starts.insert(pair[0].replacingOccurrences(of:start,with:"",options:.regularExpression))
                ends.insert(pair[1].replacingOccurrences(of:end,with:"",options:.regularExpression))
            } else if matches(text,start) {
                starts.insert(text.replacingOccurrences(of:start,with:"",options:.regularExpression))
            } else if matches(text,end) {
                ends.insert(text.replacingOccurrences(of:end,with:"",options:.regularExpression))
            } else if separated, line.count == 2, first.y <= (ocr ? 230 : 190), fareCount == 0 {
                if line[0].text == to, origins.contains(line[1].text) { return nil }
                if line[1].text == to, origins.contains(line[0].text) { headers.append(line[0].text) }
            }
        }
        guard fareCount == 1, !singleProduct || amountCount == 1 else { return nil }
        if starts.isEmpty && ends.isEmpty && headers.count == 1 {
            starts.insert(headers[0])
            ends.insert(to)
        }
        guard starts.count == 1, let origin = starts.first, origins.contains(origin), ends == [to] else { return nil }
        return (Self(previewAmount:amount),sites.first { $0.label == origin })
    }
}
