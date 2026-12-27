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
