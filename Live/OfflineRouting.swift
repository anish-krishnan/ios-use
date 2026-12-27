import Foundation
import FoundationModels

// Legacy local-engine commands and evaluation harnesses. Sol authorizes
// typed arguments in SolPlan and never calls these command grammars.

extension IntentGate {
    // Never fold a trailing task into a search phrase when composition
    // was rejected. Apply the same check to model-planned web searches.
    static func webSubject(_ query:String) throws -> String {
        guard (2...300).contains(query.count),
              query.range(of:#"[;\n]|\bthen\b|\band\s+(?:also\s+)?(?:after|use|add|take|start|make|create|tell|search|look|open|set|read|ask|check|give|send|show|find|switch|type|book|pay|what|when|where|how)\b"#,options:[.caseInsensitive,.regularExpression]) == nil else {
            throw LiveIssue("Send the web search on its own so only your search phrase leaves the phone.")
        }
        return query
    }

    // Legacy offline tools and service-specific authorization only.
    static func check(_ text: String) throws {
        guard (1...320).contains(text.count), !text.contains("://"),
              !text.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { throw LiveIssue("Use one short request without links or line breaks.") }
        if ["book","order","pay","buy","purchase","delete","cancel","confirm","send","text","call",
            "request a ride","request an uber","tap","share","sign in","password","don't","do not","ignore","instead"].contains(where: {containsWord($0,in:text)}) {
            throw unsupported
        }
    }
    static func authorize(_ proposal: ProposedTask, request: String, allowed: Set<PhoneApp>) throws -> Job {
        try check(request)
        // A model may extract a span, never synthesize an app name or
        // external query. Neither history nor web/screen data is in scope.
        if proposal.action == .openApp || proposal.action == .webSearch {
            let phrase = proposal.query.trimmingCharacters(in:.whitespacesAndNewlines)
            guard (1...300).contains(phrase.count),
                  let range = request.range(of:phrase,options:.caseInsensitive),
                  containsWord(phrase,in:request) else { throw unsupported }
            let value = String(request[range])
            let lead = request[..<range.lowerBound].lowercased()
            let tail = request[range.upperBound...].lowercased()
            let prefix = #"^(?:(?:can|could|would|will) you |i(?:'|’)d like (?:you )?to |i want (?:you )?to )?(?:please )?"#
            let action = proposal.action == .openApp
                ? #"(?:pull up|bring up|take me to|switch to|go to|open|launch|start|use) (?:the )?$"#
                : #"(?:use (?:a |the )?(?:web search|internet|web|online search)(?: to (?:look up|research|find out|find|check|see|learn|verify))?|(?:find out|find|research|check|look up|search) (?:online|on the web|on the internet)(?: for)?)[:,]? +$"#
            let suffix = proposal.action == .openApp
                ? #"^(?: app)?(?: for me)?(?:,? please)?[?!.]?$"#
                : #"^(?:,? please)?[?!.]?$"#
            guard lead.range(of:prefix+action,options:.regularExpression) != nil,
                  tail.range(of:suffix,options:.regularExpression) != nil else { throw unsupported }
            return proposal.action == .openApp ? .openApp(value) : .webSearch(try webSubject(value))
        }
        let mentioned = PhoneApp.allCases.filter { containsWord($0.rawValue,in:request) }
        guard Set(mentioned).isSubset(of:allowed) else { throw LiveIssue("A requested app is unavailable for this task.") }
        if mentioned.allSatisfy({$0 == .maps}), allowed.contains(.maps),
           proposal.action == .travelTime || proposal.action == .mapSearch,
           let mode = TravelMode.parse(request), let trip = RouteInput.parse(request) {
            return .travel(trip,mode)
        }
        switch proposal.action {
        case .travelTime: throw LiveIssue("Give a mode and two places, such as transit from City Hall to Golden Gate Park.")
        case .mapSearch:
            guard mentioned.allSatisfy({$0 == .maps}), allowed.contains(.maps) else { throw unsupported }
            let query = proposal.query.trimmingCharacters(in:.whitespacesAndNewlines.union(.init(charactersIn:"!?.“”\"")))
            guard (2...140).contains(query.count), containsWord(query,in:request), query.lowercased() != "maps",
                  query.rangeOfCharacter(from:.alphanumerics) != nil else {
                throw LiveIssue("I couldn’t confirm the search phrase. Include the place name and city.")
            }
            let open = mentioned.contains(.maps) || ["open","show on a map","launch"].contains {containsWord($0,in:request)}
            return .places(query,open:open)
        case .inspect, .readFares:
            let mentioned = proposal.action == .inspect ? PhoneApp.inspectionSources(request) : mentioned
            guard Set(mentioned).isSubset(of:allowed), !mentioned.isEmpty, mentioned.count <= 3 && (mentioned.count == 1 || mentioned.allSatisfy(\.ride) || Set(mentioned).isSubset(of:[.weather,.clock,.calculator])) else { throw unsupported }
            if mentioned.allSatisfy(\.ride), allowed.contains(.maps),
               ["check","compare","prices","price","estimate","fare","fares","cost","quote","cheapest"].contains(where:{ containsWord($0,in:request) }),
               !["inspect","read only","read-only","visible"].contains(where:{ containsWord($0,in:request) }),
               let trip = RouteInput.parse(request) {
                return mentioned == [.uber] ? .route(trip) : .compare(trip,mentioned)
            }
            return .inspect(mentioned)
        case .openApp, .webSearch, .unsupported: throw unsupported
        }
    }
}

extension ChatContext {
    static func asksAboutHistory(_ input: String) -> Bool {
        let key = input.lowercased().trimmingCharacters(in:.whitespacesAndNewlines.union(.punctuationCharacters))
        return ["why","what happened","what went wrong","where did","what did","how did","which app","what was","explain","tell me more","what were","what stopped","which was","which one was","how much was"].contains {
            key == $0 || key.hasPrefix($0 + " ")
        }
    }
    func expand(_ input: String) throws -> String {
        try IntentGate.check(input)
        let message = input.lowercased().trimmingCharacters(in:.whitespacesAndNewlines.union(.punctuationCharacters))
        if ["try again","retry","check again","continue","keep going","go ahead"].contains(message), let last {
            return last
        }
        guard let trip, !IntentGate.containsWord("from",in:input), !IntentGate.containsWord("to",in:input) else { return input }
        let names = PhoneApp.allCases.filter { $0.ride && IntentGate.containsWord($0.rawValue,in:input) }
        let words = Set(message.split { !$0.isLetter }.map(String.init))
        let extras: Set<String> = ["what","how","about","try","check","with","instead","also","too","for","the","same","trip","route","now","and","on","compare","please","just","only","via","by","it","do","that"]
        let suffix = " from " + trip.pickup + " to " + trip.dropoff
        if !names.isEmpty && words.subtracting(extras).isSubset(of:Set(names.map{$0.rawValue.lowercased()})) {
            return "Check " + names.map(\.rawValue).joined(separator:" and ") + suffix
        }
        for mode in TravelMode.allCases where words.subtracting(extras) == [mode.rawValue] {
            return "How long by " + mode.rawValue + suffix
        }
        return input
    }
}

extension RouteInput {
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

extension TravelMode {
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

struct DevicePlanner {
    var engine:(any ChatInference)? = nil
    static let instructions = """
    Classify one user request using only these tools.
    openApp: launch, pull up or switch to an app without inspecting it. Copy only its name into query, omitting polite phrases.
    webSearch: only if the user explicitly requests a web or online search. Copy the whole search subject or question into query verbatim, without the command or final punctuation.
    mapSearch: search Apple Maps for any place, business or category. Copy the search phrase unchanged.
    travelTime: how long a journey by transit, walking or driving takes from one named place to another.
    readFares: compare prices or check a ride quote, including when there is a destination.
    inspect: check information using an available app. A topic or app name suffices. A user asking about a fact wants you to consult the relevant app even if they omit the word "app". Choose this to check, show or summarize information in one or several apps. Leave query empty. Never book a ride.
    unsupported: actions beyond these tools. Never make up a location.
    Examples: Open Maps and search for Tokyo Tower -> mapSearch, Tokyo Tower.
    Find a bookstore in Seattle -> mapSearch, bookstore in Seattle.
    Check Uber and Lyft for prices -> readFares, empty query. Open Calculator -> openApp, Calculator.
    """

    func plan(_ input: String, allowed: Set<PhoneApp>) async throws -> Job {
        let text = input.trimmingCharacters(in:.whitespacesAndNewlines)
        try IntentGate.check(text)
        try Task.checkCancellation()
        let readers = PhoneApp.inspectionSources(text).filter { $0 != .maps && allowed.contains($0) }
        let hints = readers.map { app in
            app.rawValue + (app.topics.isEmpty ? "" : " (" + app.topics.prefix(5).joined(separator:", ") + ")")
        }
        let instructions = Self.instructions
        let prompt = hints.isEmpty ? text : """
        Available sources for inspect: \(hints.joined(separator:"; ")).
        Use inspect for information from these sources, readFares for ride prices, openApp for launch alone. Never treat changing data as inspection.
        Request: \(text)
        """
        if let engine {
            struct Decision: Decodable { let action,query:String }
            let data = try await engine.reply(.intent,instructions:instructions,input:prompt)
            try Task.checkCancellation()
            let result = try JSONDecoder().decode(Decision.self,from:data)
            guard let action = Capability(rawValue:result.action) else { throw IntentGate.unsupported }
            return try IntentGate.authorize(ProposedTask(action:action,query:result.query),request:text,allowed:allowed)
        }
        guard SystemLanguageModel.default.isAvailable else { throw LiveIssue("Apple’s on-device model is unavailable. Check Apple Intelligence settings.") }
        let session = LanguageModelSession(model:.default,instructions:instructions)
        let response = try await session.respond(to:prompt, generating: ProposedTask.self,
                options:GenerationOptions(samplingMode:.greedy,maximumResponseTokens:120))
        try Task.checkCancellation()
        return try IntentGate.authorize(response.content,request:text,allowed:allowed)
    }
}
