import MapKit
import CoreLocation
import Foundation

struct RouteInput: Codable, Equatable, Sendable {
    let pickup: String
    let dropoff: String
    static func parse(_ request: String) -> RouteInput? {
        let clean = request.trimmingCharacters(in:.whitespacesAndNewlines.union(.init(charactersIn:"!?.")))
        guard let from = clean.range(of:" from ",options:.caseInsensitive),
              let to = clean.range(of:" to ",options:.caseInsensitive,range:from.upperBound..<clean.endIndex) else { return nil }
        let pickup = String(clean[from.upperBound..<to.lowerBound]).trimmingCharacters(in:.whitespaces)
        let dropoff = String(clean[to.upperBound...]).trimmingCharacters(in:.whitespaces)
        guard pickup.caseInsensitiveCompare(dropoff) != .orderedSame,
              [pickup,dropoff].allSatisfy({ value in
                  (2...100).contains(value.count) && ![" from "," to "," via "," then "," and "," or "].contains { value.lowercased().contains($0) }
              }) else { return nil }
        return RouteInput(pickup:pickup,dropoff:dropoff)
    }
}

struct MapPoint: Equatable, Sendable {
    let name: String
    let address: String
    let latitude: Double
    let longitude: Double
    var isAirport = false
    var city: String? = nil

    var valid: Bool {
        !name.isEmpty && (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }
    fileprivate func value() throws -> String {
        let object: [String:Any] = ["latitude":latitude, "longitude":longitude, "addressLine1":name, "addressLine2":address]
        return String(decoding:try JSONSerialization.data(withJSONObject:object,options:[.sortedKeys]),as:UTF8.self)
    }
}

struct RoutePreview: Equatable, Sendable {
    let pickup: MapPoint
    let dropoff: MapPoint
    func link() throws -> URL {
        guard pickup.valid, dropoff.valid, pickup.latitude != dropoff.latitude || pickup.longitude != dropoff.longitude else {
            throw LiveIssue("Choose two different valid locations.")
        }
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "m.uber.com"
        parts.path = "/looking"
        parts.queryItems = [try URLQueryItem(name:"pickup", value:pickup.value()),
                            try URLQueryItem(name:"drop[0]", value:dropoff.value())]
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")
        guard let url = parts.url else { throw LiveIssue("Unable to prepare the route link.") }
        return url
    }
}

extension MapPoint {
    #if DEBUG || os(macOS)
    // Public-route diagnostics can reject an unexpected Maps result.
    var isSanFranciscoCityHall: Bool {
        abs(latitude - 37.77927) < 0.0015 && abs(longitude + 122.41925) < 0.0015 &&
        name.caseInsensitiveCompare("San Francisco City Hall") == .orderedSame
    }
    var isFerryBuilding: Bool {
        abs(latitude - 37.79544) < 0.0015 && abs(longitude + 122.39362) < 0.0015 &&
        name.caseInsensitiveCompare("Ferry Building") == .orderedSame
    }
    var isSFOTerminalCenter: Bool {
        abs(latitude - 37.6282) < 0.003 && abs(longitude + 122.4012) < 0.003 &&
        name.localizedCaseInsensitiveContains("rental car center")
    }
    #endif

    // A hint only narrows unresolved, unqualified names. Never substitute
    // a city for a missing endpoint, or rely on proximity or result order.
    static func contextualMatch(_ query: String, candidates: [MapPoint], city: String) -> MapPoint? {
        let locality = city.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let words = query.lowercased().split(whereSeparator: \.isWhitespace)
        let title = (words.first == "the" ? words.dropFirst() : words[...]).joined(separator: " ")
        guard facilityCode(query) == nil, !query.contains(","), !locality.isEmpty, title.count >= 4,
              !IntentGate.containsWord(locality,in:title),
              !title.contains(" near ") else { return nil }
        let matches = candidates.filter { candidate in
            guard candidate.valid, candidate.city?.lowercased() == locality else { return false }
            let name = candidate.name.lowercased()
            return name == title || name == locality + " " + title
        }
        return matches.count == 1 ? matches[0] : nil
    }

    // A code-qualified facility needs an independent airport result. An
    // exact-name business across town must not win through ordinary lookup.
    static func facilityCode(_ query:String) -> String? {
        let words = query.lowercased().split(separator:",",maxSplits:1).first?.split(whereSeparator:\.isWhitespace) ?? []
        let title = words.first == "the" ? words.dropFirst() : words[...]
        guard let code = title.first, code.range(of:"^[a-z]{3}$",options:.regularExpression) != nil,
              title.dropFirst().joined(separator:" ").range(
                 of:#"^(?:rental car cent(?:er|re)|car rental cent(?:er|re)|terminal [a-z0-9]{1,3})$"#,
                 options:.regularExpression) != nil else { return nil }
        return code.uppercased()
    }

    static func resolve(_ query: String, candidates: [MapPoint], airports:[MapPoint] = []) -> MapPoint? {
        let parts = query.components(separatedBy:",").map { $0.trimmingCharacters(in:.whitespaces) }
        guard let landmark = parts.first, !landmark.isEmpty else { return nil }
        let eligible = candidates.filter { point in
            point.valid && parts.dropFirst().allSatisfy { IntentGate.containsWord($0,in:point.address + " " + point.name) }
        }
        if let code = facilityCode(query) {
            let anchors = airports.filter { $0.valid && $0.isAirport &&
                IntentGate.containsWord(code,in:$0.name + " " + $0.address) }
            guard anchors.count == 1, let airport = anchors.first else { return nil }
            let center = CLLocation(latitude:airport.latitude,longitude:airport.longitude)
            let facility = landmark.lowercased().split(whereSeparator:\.isWhitespace)
                .drop(while:{ $0 == "the" || $0 == code.lowercased() }).joined(separator:" ")
            let full = airport.name.lowercased().replacingOccurrences(of:"("+code.lowercased()+")",with:"")
                .trimmingCharacters(in:.whitespaces)
            let prefixes = Set([code.lowercased(), full, full.replacingOccurrences(of:" international airport",with:" airport")])
            let matches = eligible.filter { point in
                let name = point.name.lowercased()
                let site = CLLocation(latitude:point.latitude,longitude:point.longitude)
                guard site.distance(from:center) <= 5000 else { return false }
                let titles = [facility,facility + " station"]
                if titles.contains(name) { return IntentGate.containsWord(code,in:point.address) }
                return prefixes.contains { prefix in titles.contains { name == prefix + " " + $0 } }
            }
            return matches.count == 1 ? matches.first : nil
        }
        let exact = eligible.filter { $0.name.caseInsensitiveCompare(landmark) == .orderedSame ||
            $0.address.caseInsensitiveCompare(query) == .orderedSame }
        if !exact.isEmpty { return exact.count == 1 ? exact[0] : nil }
        // Keep literal names first. Recognize conversational forms only
        // when the entire resulting landmark name matches a unique place.
        let words = landmark.lowercased().split(whereSeparator: \.isWhitespace)
        let title = words.first == "the" ? words.dropFirst() : words[...]
        guard let initial = title.first else { return nil }
        let normalized = title.joined(separator: " ")
        var recognizedInitials = false
        let alternatives = eligible.filter { point in
            let name = point.name.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if name == normalized { return true }
            // Expand leading initials using this result's address, never
            // an alias table or a prefix of an unrelated business name.
            guard title.count > 1, (2...4).contains(initial.count), initial.allSatisfy(\.isLetter) else { return false }
            let suffix = title.dropFirst().joined(separator: " ")
            guard let city = point.city else { return false }
            let locality = city.lowercased().split(whereSeparator: \.isWhitespace)
            guard locality.count == initial.count,
                  String(locality.compactMap(\.first)) == String(initial) else { return false }
            recognizedInitials = true
            return name == locality.joined(separator: " ") + " " + suffix
        }
        if !alternatives.isEmpty { return alternatives.count == 1 ? alternatives[0] : nil }
        if recognizedInitials || words.first == "the" { return nil }
        let matches = eligible.filter { IntentGate.containsWord(landmark,in:$0.name) }
        if matches.count == 1 { return matches[0] }
        if landmark.range(of: "^[A-Za-z]{3}$",options:.regularExpression) != nil, eligible.count == 1,
           let airport = eligible.first, airport.isAirport { return airport }
        return nil
    }
}

extension RoutePreview {
    // Only an associated app may open this link. Never fall through to Safari.
    func lyftLink() throws -> URL {
        guard pickup.valid, dropoff.valid, pickup.latitude != dropoff.latitude || pickup.longitude != dropoff.longitude else {
            throw LiveIssue("Choose two different valid locations.")
        }
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "ride.lyft.com"
        parts.path = "/ride"
        parts.queryItems = [URLQueryItem(name:"id",value:"lyft")] + [("pickup",pickup),("destination",dropoff)].flatMap { key, point in
            [URLQueryItem(name:key+"[latitude]",value:String(point.latitude)),
             URLQueryItem(name:key+"[longitude]",value:String(point.longitude))]
        }
        guard let url = parts.url else { throw LiveIssue("Unable to prepare the Lyft link.") }
        return url
    }
}

enum TravelMode: String, CaseIterable, Sendable, Codable {
    case transit, walking, driving
    static func parse(_ request: String) -> Self? {
        guard let from = request.range(of:" from ",options:.caseInsensitive) else { return nil }
        let prefix = String(request[..<from.lowerBound])
        let methods: [(Self,[String])] = [(.transit,["transit","public transportation","bus","train"]),
                                         (.walking,["walk","walking","on foot"]),
                                         (.driving,["drive","driving","by car"])]
        let matches = methods.filter { $0.1.contains { IntentGate.containsWord($0,in:prefix) } }
        return matches.count == 1 ? matches[0].0 : nil
    }
}

// A catalog is scoped to the user's resolved venue and retained for one run.
// Screen text never becomes a search query.
struct PickupCatalog: Sendable {
    struct Match: Sendable {
        let label:String
        let name:String
        let meters:Int
    }
    let venue:MapPoint
    let entries:[Match]
    static let radius = 95.0

    private static func normalized(_ s:String) -> String {
        s.lowercased().split(whereSeparator: \.isWhitespace).joined(separator:" ")
    }
    private static func parts(_ point:MapPoint) -> [String] {
        point.address.components(separatedBy:",").map(normalized)
    }
    static func supports(_ venue:MapPoint) -> Bool {
        let address = parts(venue)
        guard venue.valid, address.count>=3, !address.contains(where:{ isUnit($0) }),
              address[0].range(of:"^[0-9]+ ",options:.regularExpression) != nil else {return false}
        let building = String(address[0].drop(while:{ $0.isNumber || $0==" " }))
        return building.count>=4 && building==normalized(venue.name)
    }
    private static func isUnit(_ part:String) -> Bool {
        part.range(of:"^(unit|suite|ste|floor|fl|room|rm|apt|apartment) +[a-z0-9-]+$", options:.regularExpression) != nil
    }
    private static func names(_ point:MapPoint) -> [String] {
        let full = normalized(point.name)
        guard (4...100).contains(full.count), !full.contains("|"), !full.contains("→") else { return [] }
        var result=[full]
        // Some providers omit a trailing category. Only exact, unambiguous
        // multi-word names are eligible. No substring or fuzzy comparison.
        if let last=full.split(separator:" ").last, ["café","cafe"].contains(String(last)) {
            let base=String(full.dropLast(last.count+1))
            if base.count>=8 && base.contains(" ") {result.append(base)}
        }
        return result
    }
    init(venue:MapPoint,nearby:[MapPoint]) {
        self.venue=venue
        guard Self.supports(venue) else { entries=[]; return }
        let address=Self.parts(venue)
        var byLabel=[String:[MapPoint]]()
        for place in nearby where place.valid {
            for label in Self.names(place) where !(byLabel[label] ?? []).contains(place) {
                byLabel[label,default:[]].append(place)
            }
        }
        let origin=CLLocation(latitude:venue.latitude,longitude:venue.longitude)
        entries=byLabel.keys.sorted().compactMap { key in
            guard let candidates=byLabel[key],candidates.count==1,let place=candidates.first,
                  key != Self.normalized(venue.name) else { return nil }
            var other=Self.parts(place)
            if other.count>1 && Self.isUnit(other[1]) {other.remove(at:1)}
            guard address==other else {return nil}
            let distance=origin.distance(from:CLLocation(latitude:place.latitude,longitude:place.longitude))
            guard distance.isFinite, distance <= Self.radius else {return nil}
            return Match(label:key,name:place.name,meters:Int(distance.rounded()))
        }
    }
}

extension PickupCatalog {
    @MainActor static func lookup(at venue: MapPoint, beforeQuery:(MKLocalSearch) throws -> Void = { _ in }) async throws -> PickupCatalog? {
        guard Self.supports(venue) else {return nil}
        let center = CLLocationCoordinate2D(latitude:venue.latitude,longitude:venue.longitude)
        var nearby = [MapPoint]()
        // Split broad POI results so one common category cannot crowd out
        // every other business in a shared building. No OCR is sent to Maps.
        for filter in [MKPointOfInterestFilter(including:[.restaurant]),MKPointOfInterestFilter(excluding:[.restaurant])] {
            try Task.checkCancellation()
            let request = MKLocalPointsOfInterestRequest(center:center,radius:PickupCatalog.radius)
            request.pointOfInterestFilter = filter
            let lookup = MKLocalSearch(request:request)
            try beforeQuery(lookup)
            do {
                let results = try await lookup.start()
                nearby += results.mapItems.compactMap { item in
                    guard let name=item.name,let address=item.address?.fullAddress else {return nil}
                    let c=item.location.coordinate
                    return MapPoint(name:name,address:address,latitude:c.latitude,longitude:c.longitude)
                }
            } catch {
                try Task.checkCancellation()
                if (error as? MKError)?.code != .placemarkNotFound {return nil}
            }
        }
        return PickupCatalog(venue:venue,nearby:nearby)
    }
}

extension RoutePreview {
    // The model can select an endpoint but can never supply keystrokes.
    var previewFields:[String:String] {
        func search(_ point:MapPoint) -> String {
            guard let city = point.city, !city.isEmpty,
                  !IntentGate.containsWord(city,in:point.name) else { return point.name }
            return point.name + " " + city
        }
        return ["pickup":pickup.name,"dropoff":dropoff.name,
                "pickupQuery":search(pickup),"dropoffQuery":search(dropoff),
                "pickupAddress":pickup.address,"dropoffAddress":dropoff.address,
                "pickupCity":pickup.city ?? "","dropoffCity":dropoff.city ?? ""]
    }

    // Prefill where an associated app link exists. Navigation never depends
    // on the link being available or on either stop having been applied.
    func prefill(_ app:PhoneApp) throws -> URL? {
        switch app {
        case .uber: try link()
        case .lyft: try lyftLink()
        default: nil
        }
    }
}

extension PhoneApp {
    var singleProduct:Bool { self == .waymo }
    var standardProduct:String { self == .lyft ? "Standard" : fareTitle }
}
