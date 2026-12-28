import Foundation

// Created by the observer, never decoded from a proposal. The snapshot and
// pixels stay transient. Row indices refer only to this particular snapshot.
struct ScreenObservation: Codable, Equatable, Sendable {
    let id:UUID, task:UUID
    let bundle:String
    let capturedAt:Date
    let hasImage:Bool

    func isContext(for current:Self) -> Bool {
        task == current.task && bundle == current.bundle && id != current.id &&
            (0...60).contains(current.capturedAt.timeIntervalSince(capturedAt))
    }
}

struct ScreenEvidence: Codable, Equatable, Sendable {
    let observation:ScreenObservation
    let subject:String, claim:String, value:String
    let rows:[Int], region:[Int]
    let uncertainties:[String]
    let product:String?, currency:String?, route:RouteInput?

    // Context is scoped to this visit. Store the observation and row
    // references, not previous screenshots or the full control labels.
    struct Reference: Codable, Equatable, Sendable {
        let observation:ScreenObservation
        let rows:[Int]
    }
    var context:[Reference]? = nil
    var access:QuoteClaim.Access? = nil

    static func validRegion(_ region:[Int]) -> Bool {
        region.count == 4 && region.allSatisfy({ (0...1000).contains($0) }) &&
            region[2] > 0 && region[3] > 0 && region[0]+region[2] <= 1000 && region[1]+region[3] <= 1000
    }
}

// These fields describe meaning. They carry no permissions, observation
// identifiers, verification flags or instructions for the driver.
struct QuoteClaim: Codable, Equatable, Sendable {
    enum Access:String, Codable, CaseIterable, Sendable { case none, walking, curbUnclear }
    let product:String, currency:String, pickup:String, dropoff:String
    let uncertainties:[String], region:[Int]
    var access:Access = .none

    var validQuoteFields:Bool {
        guard [product,currency,pickup,dropoff].allSatisfy({ (1...220).contains($0.count) }),
              uncertainties.count <= 4, uncertainties.allSatisfy({
            (1...180).contains($0.count) && FinalResponse.safeText($0)
        }) else { return false }
        return region.isEmpty || ScreenEvidence.validRegion(region)
    }
}

struct QuoteRequest: Codable, Equatable, Sendable {
    let product:String, currency:String, pickup:String, dropoff:String
    let pickupAliases:[String]
}

extension QuoteRequest {
    init(product:String,route:RoutePreview,catalog:PickupCatalog?) {
        self.init(product:product,currency:"USD",pickup:route.pickup.name,dropoff:route.dropoff.name,
                  pickupAliases:(catalog?.venue == route.pickup ? catalog?.entries.map(\.label) ?? [] : []) +
                    (route.pickup.entrance.map { [$0.title] } ?? []) +
                    (route.pickup.shortTitle.map { [$0] } ?? []) +
                    (route.usesCurrentPickup ? ["Current location","Your location"] : []))
    }

    // Keep contradictory native evidence even when the model cites only
    // one offer. Match duplicate descriptions after removing prices, without
    // assuming any order, position, vocabulary or provider. A detached value
    // cannot disambiguate two otherwise identical offers.
    private func conflictingOffers(_ rows:[AgentRow]) -> Bool {
        let money = #/[$][0-9]{1,4}[.][0-9]{2}/#
        var prices = [String:Set<String>]()
        var detached = Set<String>(), labels = Set<String>()
        for row in rows where row.struckText.isEmpty {
            let label = row.text.replacing(money,with:"").lowercased().split(whereSeparator: \.isWhitespace).joined(separator:" ")
            let amounts = row.text.matches(of:money).map { String($0.output) }
            if label.isEmpty { detached.formUnion(amounts); continue }
            guard IntentGate.containsWord(product,in:label) else { continue }
            if amounts.isEmpty { labels.insert(label) }
            if amounts.count == 1 { prices[label,default:[]].insert(amounts[0]) }
        }
        return prices.contains { label,values in
            values.count > 1 || (labels.contains(label) && !detached.subtracting(values).isEmpty)
        }
    }

    // The caller supplies the original observation and a new foreground
    // read. Do not refresh a timestamp or reuse a citation on a changed row.
    func read(_ claim:QuoteClaim, amount:String, observation:ScreenObservation, page:AgentPage,
              fresh:AgentPage, citing ids:[Int], singleProduct:Bool, now:Date) -> ScreenEvidence? {
        guard page.app == fresh.app, page.preview, fresh.preview,
              (0...60).contains(now.timeIntervalSince(observation.capturedAt)),
              !page.rows.contains(where:\.conflictingDefault), !fresh.rows.contains(where:\.conflictingDefault),
              !(page.rows + fresh.rows).contains(where:{ row in
                  row.struckText.contains(where:{ IntentGate.containsWord(amount,in:$0) })
              }),
              ids.count <= 6, Set(ids).count == ids.count, ids.allSatisfy({ i in
                  page.rows.indices.contains(i) && fresh.rows.indices.contains(i) &&
                  !page.rows[i].isScroll && page.rows[i] == fresh.rows[i]
              }),
              amount.range(of:#"^[$](?:0|[1-9][0-9]{0,3})[.][0-9]{2}\z"#,options:.regularExpression) != nil,
              amount != "$0.00", claim.product.caseInsensitiveCompare(product) == .orderedSame,
              claim.currency == currency, currency == "USD",
              ([pickup] + pickupAliases).contains(where:{ $0.caseInsensitiveCompare(claim.pickup) == .orderedSame }),
              claim.dropoff.caseInsensitiveCompare(dropoff) == .orderedSame,
              claim.validQuoteFields else { return nil }
        let box = claim.region
        guard box.isEmpty || observation.hasImage else { return nil }
        if box.isEmpty || claim.access == .curbUnclear {
            // Text-only observations must cite the actual tokens. Their
            // association and meaning are Sol's interpretation. When curb
            // labels disagree, also require citations for the current trip.
            let text = ids.map { page.rows[$0].text }.joined(separator:" ")
            guard [claim.pickup,dropoff,amount].allSatisfy({ IntentGate.containsWord($0,in:text) }),
                  singleProduct || IntentGate.containsWord(product,in:text) else { return nil }
        }
        var issues = claim.uncertainties
        if conflictingOffers(page.rows) || (page != fresh && conflictingOffers(fresh.rows)) {
            issues = ["Different prices appear for the same option."] + issues
        }
        return ScreenEvidence(observation:observation,subject:page.app,claim:"Fare estimate",value:amount,
                              rows:ids,region:box,uncertainties:issues,product:product,currency:currency,
                              route:RouteInput(pickup:pickup,dropoff:dropoff),access:claim.access)
    }
}

extension FareRow {
    // Old archives with no screen reference retain their original status.
    var isObservation:Bool { !verified && amount != nil && screen?.uncertainties.isEmpty == true }

    func eligible(for route:RoutePreview?,now:Date) -> Bool {
        guard let amount, (0...60).contains(now.timeIntervalSince(observed)) else { return false }
        guard let screen else { return verified }
        guard let route else { return false }
        return screen.observation.bundle == provider.bundle && screen.observation.capturedAt == observed &&
            screen.subject == provider.rawValue && screen.value == amount && screen.product == provider.standardProduct &&
            screen.currency == "USD" && screen.uncertainties.isEmpty &&
            screen.route == RouteInput(pickup:route.pickup.name,dropoff:route.dropoff.name) &&
            (!screen.rows.isEmpty || (screen.observation.hasImage && !screen.region.isEmpty))
    }

    static func assess(_ claim:QuoteClaim, amount:String, provider:PhoneApp, route:RoutePreview,
                       catalog:PickupCatalog?, task:UUID, observation:ScreenObservation, page:AgentPage,
                       fresh:AgentPage, citing ids:[Int], now:Date, supporting:[ScreenEvidence] = []) -> Self? {
        let request = QuoteRequest(product:provider.standardProduct,route:route,catalog:catalog)
        guard provider.ride, page.app == provider.rawValue, observation.task == task,
              observation.bundle == provider.bundle, route.pickup.valid, route.dropoff.valid,
              var evidence = request.read(claim,amount:amount,observation:observation,page:page,
                                          fresh:fresh,citing:ids,singleProduct:provider.singleProduct,now:now)
        else { return nil }
        let observed = observation.capturedAt
        if !supporting.isEmpty {
            guard supporting.allSatisfy({ $0.observation.isContext(for:observation) }) else { return nil }
            evidence.context = supporting.map { .init(observation:$0.observation,rows:$0.rows) }
        }
        if !evidence.uncertainties.isEmpty {
            let reason = evidence.uncertainties.first ?? ""
            let safe = reason.range(of:#"[$£€¥]|[0-9]{5,}|[\p{Cc}\p{Cf}]"#,options:.regularExpression) == nil
            return Self(provider:provider,amount:nil,verified:false,
                        note:safe ? "Uncertain · " + reason : "Fare or route unclear",observed:observed,screen:evidence)
        }
        // Optional corroboration from the same native snapshots. A reliable
        // contradictory reading vetoes the quote. Silence is not a conflict.
        let checks = [page,fresh].compactMap {
            RideReading.independentPrice(rows:$0.rows,route:route,product:provider.standardProduct,
                                         singleProduct:provider.singleProduct,catalog:catalog)
        }
        if checks.contains(where:{ $0 != amount }) {
            return Self(provider:provider,amount:nil,verified:false,note:"Screen prices disagree",observed:observed)
        }
        let verified = checks.count == 2
        var details = [String]()
        if claim.pickup.caseInsensitiveCompare(request.pickup) != .orderedSame,
           let site = catalog?.entries.first(where:{ $0.label.caseInsensitiveCompare(claim.pickup) == .orderedSame }) {
            details.append("Pickup at " + site.name + " · same address, about " + String(site.meters) + " m away")
        }
        switch claim.access {
        case .curbUnclear: details.append("Includes walking. Check the exact curb.")
        case .walking: details.append("Includes walking")
        case .none: break
        }
        return Self(provider:provider,amount:amount,verified:verified,note:details.joined(separator:" · "),observed:observed,screen:evidence)
    }
}
