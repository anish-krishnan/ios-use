import Foundation

// A capability has a description for the model and an independent, typed
// contract for the executor. Observations cannot supply arguments to a
// network operation or a write. The only composable values are local facts.
enum CapabilityID:String, CaseIterable, Codable, Sendable {
    case now, duration, travel, convert, add, screen, weather, web
    var description:String {
        switch self {
        case .now: "Read the device’s current local date and time"
        case .duration: "Read an elapsed interval stated in the question"
        case .travel: "Get journey duration between two user-specified places using Maps"
        case .convert: "Express an interval in a requested unit"
        case .add: "Calculate the future local time from a start time and an interval"
        case .screen: "Inspect Clock or navigate to a requested visible tab"
        case .weather: "Read current weather conditions and the forecast"
        case .web: "Look up the explicitly requested public web search"
        }
    }
}

struct ObjectiveScope: Sendable {
    let goal:String
    let interval: Int?
    let route: RouteInput?
    let mode: TravelMode?
    let webQuery: String?
    let unit: String?
    let tabChange: Bool
    let weatherQuestion: String
    let local: Bool
    let future: Bool
    let clock: Bool
    let forecast: Bool
    let deadline:TimeInterval

    static func part(_ input:String,_ pattern:String) -> String? {
        guard let hit = try? NSRegularExpression(pattern:pattern,options:.caseInsensitive)
            .firstMatch(in:input,range:NSRange(input.startIndex...,in:input)),
              let span = Range(hit.range(at:1),in:input) else { return nil }
        return String(input[span])
    }

    // Sol supplies the operation and typed arguments. The executor checks
    // magnitudes, dependencies and units, and performs the arithmetic locally.
    init(goal:String,interval literal:String?,route:RouteInput?,mode:TravelMode?,
         unit:String?,local:Bool,future:Bool) throws {
        let seconds = literal.flatMap { TimerRequest.quotedDuration($0,in:goal)?.seconds }
        guard local || future || unit != nil, (literal == nil) == (seconds == nil),
              (route == nil) == (mode == nil), route == nil || seconds == nil,
              (!future && unit == nil) || route != nil || seconds != nil,
              unit == nil || ["hours","minutes","seconds"].contains(unit ?? "") else { throw IntentGate.unsupported }
        self.goal = goal
        interval = seconds
        self.route = route
        self.mode = mode
        self.unit = unit
        self.local = local
        self.future = future
        clock = false
        forecast = false
        weatherQuestion = ""
        webQuery = nil
        tabChange = false
        deadline = ProcessInfo.processInfo.systemUptime + 180
    }

    // Offline engines only.
    init?(_ request:String, allowed:Set<PhoneApp>) {
        let original = request.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !ChatContext.asksAboutHistory(original), (try? IntentGate.check(original)) != nil else { return nil }
        let boundary = original.range(of:#"[,;]?\s+(?:and|then)\s+(?:(?:then|also)\s+)?(?=(?:what|when|how|give|tell|check|show|convert|calculate|search|look)\b)"#,options:[.caseInsensitive,.regularExpression])
        var first = String(original[..<(boundary?.lowerBound ?? original.endIndex)])
        var last = boundary.map { String(original[$0.upperBound...]) } ?? ""
        var query:String?
        do {
            if case .web(let term) = try PhoneTool.parse(first) { query = term; first = "" }
            if !last.isEmpty, case .web(let term) = try PhoneTool.parse(last) {
                guard query == nil else { return nil }
                query = term
                last = ""
            }
        } catch { return nil }
        // A search phrase is opaque data. Its words cannot enable a second
        // tool, supply a place or shift the time calculation.
        let text = query == nil ? original : first + last
        guard !text.isEmpty else { return nil }
        func match(_ pattern:String) -> Bool {
            text.range(of:pattern,options:[.caseInsensitive,.regularExpression]) != nil
        }
        // A direct write, a negation or a ride is never expanded into smaller tasks.
        guard !match(#"\b(?:no|not|never|don’t|without|except|timer|note|camera|uber|lyft|waymo|rides?)\b"#) else { return nil }
        let change = match(#"^(?:(?:can|could|would|will) you )?(?:please )?(?:in (?:the )?clock(?: app)?,? )?(?:switch to|show|open|go to|select|view)\b"#) && match(#"\btab\b"#)
        let clock = IntentGate.containsWord("Clock",in:text) && allowed.contains(.clock)
        if change && query != nil { return nil }
        let local = match(#"\b(?:local time|current time|time is it|time now|date today|today.s date)\b"#)
        let asksTime = match(#"\b(?:what time|when|how late|arrival time|finish time)\b"#)
        let future = asksTime && !local && !match(#"\b(?:ago|before|yesterday|earlier)\b"#)
        let unit = Self.part(text,#"\b(?:how many|convert (?:it )?to|in|into) +(seconds?|minutes?|hours?)\b"#)?.lowercased()
        let timePhrase = Self.part(text,#"(?<![\w.+−-])((?:[0-9]{1,4} *(?:hours?|minutes?|seconds?|hrs?|mins?|secs?)\b)(?:(?:,? (?:and )?)[0-9]{1,4} *(?:hours?|minutes?|seconds?|hrs?|mins?|secs?)\b)*)"#)
        let interval = timePhrase.flatMap { try? TimerRequest.parse("timer for "+$0)?.seconds }
        let routeText = TravelMode.parse(first) != nil ? first : last
        let trip = RouteInput.parse(routeText)
        let mode = TravelMode.parse(routeText)
        let weatherText = PhoneApp.inspectionSources(first) == [.weather] ? first : last
        let forecast = allowed.contains(.weather) && PhoneApp.inspectionSources(weatherText) == [.weather]
        if (local || future) && match(#"\b(?:time (?:is it )?(?:in|for)|instead|but|except|not|yesterday|ago)\b"#) { return nil }
        if local && !future && !clock && !forecast && query == nil && trip == nil && (boundary != nil || match(#"\band\b"#)) { return nil }
        guard (clock && change) || local || ((unit != nil || future) && (interval != nil || trip != nil)) else { return nil }
        guard !change || clock, !clock || !change || (boundary == nil && !local),
              !match(#"\b(?:tomorrow|next week|yesterday|am|pm|midnight|noon)\b"#),
              !match(#"\b(?:open|launch|switch|start|set|create)\b"#) || change || match(#"\bstart now\b"#),
              trip == nil || (allowed.contains(.maps) && mode != nil && interval == nil),
              query == nil || boundary != nil, !match(#"\b(?:web|online|internet)\b"#) || query != nil else { return nil }
        if let timePhrase, let rest = text.range(of:timePhrase) {
            guard !text[rest.upperBound...].contains(where:\.isNumber) else { return nil }
        }
        if boundary != nil, !last.isEmpty {
            // Reject an unaccounted second command before invoking any provider.
            guard !last.lowercased().contains(" and "),
                  forecast || clock || query != nil || trip != nil || interval != nil else { return nil }
        }
        self.goal=original
        self.route=trip
        self.mode=mode
        self.interval=interval
        self.webQuery=query
        self.unit=unit
        self.tabChange=change
        self.local=local
        self.future=future && (trip != nil || interval != nil)
        self.clock=clock
        self.forecast=forecast
        self.weatherQuestion=weatherText
        self.deadline=ProcessInfo.processInfo.systemUptime+180
    }
}

enum ObjectiveValue: Equatable, Sendable {
    case time(Date), interval(TimeInterval), text(String)
    var summary:String {
        switch self {
        case .time(let date): date.formatted(date:.abbreviated,time:.shortened)
        case .interval(let seconds): "verified interval (\(Int(seconds.rounded())) seconds)"
        case .text: "supporting text verified locally"
        }
    }
}

struct ObjectiveState: Sendable {
    let scope:ObjectiveScope
    private(set) var facts:[CapabilityID:ObjectiveValue] = [:]
    private(set) var history:[String] = []
    private var seconds:TimeInterval? {
        guard case .interval(let value) = facts[.travel] ?? facts[.duration] else { return nil }
        return value
    }
    var available:[CapabilityID] {
        CapabilityID.allCases.filter { op in
            guard facts[op] == nil else { return false }
            switch op {
            case .now: return true
            case .duration: return scope.interval != nil
            case .travel: return scope.route != nil && scope.mode != nil
            case .convert: return seconds != nil && scope.unit != nil
            case .add: return facts[.now] != nil && seconds != nil
            case .web: return scope.webQuery != nil
            case .screen: return scope.clock
            case .weather: return scope.forecast
            }
        }
    }

    // A proposal to finish is never evidence. Compare the requested outputs
    // to verified results, independently of model confidence.
    var missing:[String] {
        let outputs:[(Bool,CapabilityID,String)] = [
            (scope.forecast,.weather,"visible conditions"),
            (scope.clock,.screen,"requested Clock state"),
            (scope.local,.now,"device time"),
            (scope.route != nil,.travel,"journey duration"),
            (scope.unit != nil,.convert,"a quantity expressed in "+(scope.unit ?? "")),
            (scope.future,.add,"future local time"),
            (scope.webQuery != nil,.web,"a source-backed excerpt")]
        return outputs.compactMap { needed,op,label in needed && facts[op] == nil ? label : nil }
    }
    var complete:Bool { !facts.isEmpty && missing.isEmpty }
    enum Decision:Equatable { case use(CapabilityID),finish,stop }
    mutating func propose(using engine:any ChatInference) async throws -> Decision {
        try Task.checkCancellation()
        guard history.count < 8, ProcessInfo.processInfo.systemUptime < scope.deadline else { return .stop }
        if complete { return .finish }
        let tools = available.map { $0.rawValue+" = "+$0.description }
        let prompt = """
        Pick one next tool label for this user's objective. Obtain any missing inputs first. Read the results from previous steps. Intermediate values still need to be transformed to the requested output. Never repeat a successful tool. STOP if impossible. Output just one label in the JSON object.
        """
        let inputs = """
        Objective: \(scope.goal)
        Verified results: \(history.joined(separator:"; "))
        Still needed: \(missing.joined(separator:", "))
        Available tools now:
        \(tools.joined(separator:"\n"))
        STOP = cannot proceed
        """
        struct Pick:Decodable { let label:String }
        let result = try await engine.reply(.choice,instructions:prompt,input:inputs)
        try Task.checkCancellation()
        guard ProcessInfo.processInfo.systemUptime < scope.deadline else { return .stop }
        let name = try JSONDecoder().decode(Pick.self,from:result).label
        if name == "STOP" { return .stop }
        if let op = CapabilityID(rawValue:name), available.contains(op) { return .use(op) }
        history.append("Rejected unavailable step or premature finish. Choose another available tool for the missing result.")
        if history.count >= 8 { return .stop }
        return try await propose(using:engine)
    }

    func localResult(_ op:CapabilityID,now:Date) -> ObjectiveValue? {
        guard available.contains(op) else { return nil }
        switch op {
        case .now: return .time(now)
        case .duration: return scope.interval.map { .interval(Double($0)) }
        case .convert:
            guard let seconds, let unit=scope.unit else { return nil }
            let divisor:Double = unit.first == "h" ? 3600 : unit.first == "m" ? 60 : 1
            let quantity = (seconds/divisor).formatted(.number.grouping(.never).precision(.fractionLength(0...3)))
            return .text(quantity + " " + unit)
        case .add:
            guard let seconds, case .time(let time) = facts[.now] else { return nil }
            return .time(time.addingTimeInterval(seconds))
        default: return nil
        }
    }

    mutating func accept(_ op:CapabilityID,_ value:ObjectiveValue) throws {
        guard available.contains(op), ProcessInfo.processInfo.systemUptime < scope.deadline else { throw IntentGate.unsupported }
        switch (op,value) {
        case (.travel,.interval(let t)) where t.isFinite && t > 0 && t < 864000: break
        case (.duration,.interval(let t)) where scope.interval.map(Double.init) == t: break
        case (.now,.time(let date)) where date.timeIntervalSince1970.isFinite: break
        case (.add,.time),(.convert,.text):
            guard localResult(op,now:.now) == value else { throw IntentGate.unsupported }
        case (.screen,.text(let s)),(.weather,.text(let s)),(.web,.text(let s)):
            guard !s.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw IntentGate.unsupported }
        default: throw IntentGate.unsupported
        }
        facts[op]=value
        history.append(op.rawValue + " completed → " + value.summary)
    }
    var answer:String? {
        guard complete else { return nil }
        var lines = [String]()
        if case .text(let s) = facts[.weather] { lines.append(s) }
        if case .text(let s) = facts[.screen] { lines.append(s) }
        if case .text(let s) = facts[.web] { lines.append(s) }
        if case .text(let s) = facts[.convert] { lines.append(s) }
        if let mode=scope.mode,let seconds,scope.unit == nil {
            lines.append("About \(Int(ceil(seconds/60))) minutes by \(mode.rawValue).")
        }
        if scope.local, let value = facts[.now] { lines.append("Local time · " + value.summary) }
        if scope.future, let value = facts[.add] {
            lines.append((scope.route == nil ? "Ends around " : "Estimated arrival around ") + value.summary + ".")
        }
        return lines.isEmpty ? nil : lines.joined(separator:"\n")
    }
}
