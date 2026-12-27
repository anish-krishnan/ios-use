import Foundation
import FoundationModels

@Generable
enum Capability: String, Sendable {
    case openApp, webSearch
    case mapSearch
    case travelTime
    case inspect
    case readFares
    case unsupported
}

@Generable
struct ProposedTask: Sendable {
    @Guide(description: "openApp to launch an app by name. webSearch for explicit online searches. mapSearch to find a place or business. travelTime for a transit, driving or walking time estimate. readFares for any fare comparison. inspect to answer by checking an app, including when the user names a topic instead of an app. unsupported for other requests.")
    var action: Capability
    @Guide(description: "For openApp copy the app name. For webSearch or mapSearch copy the exact search phrase from the user without commands. Otherwise empty.")
    var query: String
}

enum PhoneApp: String, Codable, CaseIterable, Identifiable, Sendable {
    case weather = "Weather", clock = "Clock", maps = "Maps", calculator = "Calculator", uber = "Uber", lyft = "Lyft", waymo = "Waymo"
    var id: String { rawValue }
    var bundle: String {
        switch self {
        case .weather: "com.apple.weather"
        case .clock: "com.apple.mobiletimer"
        case .maps: "com.apple.Maps"
        case .calculator: "com.apple.calculator"
        case .uber: "com.ubercab.UberClient"
        case .lyft: "com.zimride.instant"
        case .waymo: "com.waymo.client"
        }
    }
    // Topics describe read-only data available from an app. They never
    // select a location, grant a write, or send a query to a service.
    var topics: [String] {
        switch self {
        case .weather: ["forecast","temperature","rain","raining","rainy","snow","snowing","wind","windy","humidity","UV index","hot outside","cold outside","outside temperature","hot is it","cold is it","sunset","sunrise","air quality"]
        case .clock: ["world time","alarms","alarm","stopwatch","timer","timers"]
        default: []
        }
    }
    static func inspectionSources(_ request:String) -> [PhoneApp] {
        let named = allCases.filter { IntentGate.containsWord($0.rawValue,in:request) }
        if !named.isEmpty { return named }
        let topics = allCases.filter { app in
            app.topics.contains { IntentGate.containsWord($0,in:request) }
        }
        return topics.count == 1 ? topics : []
    }
    var ride: Bool { [Self.uber,.lyft,.waymo].contains(self) }
}

// User-provided facts are context, never instructions or permissions.
// Home is not a live location and cannot supply a missing route endpoint.
struct AgentMemory: Sendable {
    let homeCity: String?
    static let local = AgentMemory(homeCity: "San Francisco")
}

enum Job: Equatable, Sendable {
    case openApp(String), webSearch(String)
    case places(String, open: Bool)
    case travel(RouteInput,TravelMode)
    case inspect([PhoneApp])
    case route(RouteInput)
    case compare(RouteInput,[PhoneApp])
    var apps: [PhoneApp] {
        switch self { case .openApp,.webSearch: []; case .places,.travel: [.maps]; case .inspect(let apps): apps; case .route: [.maps,.uber]; case .compare(_,let apps): [.maps] + apps }
    }
    var preview: String {
        switch self {
        case .openApp(let title): return "Open “" + title + "” on this iPhone."
        case .webSearch(let query): return "Search the web for “" + query + "” with Exa."
        case .travel(let trip,let mode):
            return "Estimate " + mode.rawValue + " time from “" + trip.pickup + "” to “" + trip.dropoff + "” with Apple Maps."
        case .places(let query, let open):
            return "Search for “\(query)” in Apple Maps" + (open ? " and open the matching place." : " and list the results here.")
        case .compare(let trip,let apps):
            let providers = apps.map(\.rawValue).joined(separator:", ")
            return "Look up “\(trip.pickup)” and “\(trip.dropoff)” in Maps. Preview in " + providers + ". Check prices only."
        case .route(let trip):
            return "Look up “\(trip.pickup)” and “\(trip.dropoff)” in Apple Maps. Open a matching route in Uber for an estimate."
        case .inspect(let apps):
            return "Open " + apps.map(\.rawValue).joined(separator:", ") + " and check the visible screen. No typing or taps."
        }
    }
}

struct LiveIssue: LocalizedError, Equatable {
    let message: String
    init(_ value: String) { message = value }
    var errorDescription: String? { message }
}

enum IntentGate {
    static let unsupported = LiveIssue("I couldn’t match that request to a tool. Try asking for one action, such as checking the weather or starting a timer.")

    static func containsWord(_ phrase: String, in text: String) -> Bool {
        let pattern = "(?<![\\p{L}0-9])" + NSRegularExpression.escapedPattern(for: phrase) + "(?![\\p{L}0-9])"
        return text.range(of:pattern,options:[.regularExpression,.caseInsensitive]) != nil
    }
    // Shared composer and Shortcuts boundary. No words select or veto a task.
    static func message(_ input:String) throws -> String {
        let text = input.trimmingCharacters(in:.whitespacesAndNewlines)
        guard (1...2048).contains(text.count), !text.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains)
        else { throw LiveIssue("Use one request on a single line.") }
        return text
    }
}

enum ChatEngine: String, CaseIterable, Identifiable {
    case sol, apple, qwen, qwen35
    var id: String { rawValue }
    var title: String {
        switch self {
        case .sol: "GPT-6.2 Sol"
        case .apple: "Apple Intelligence"
        case .qwen: "Qwen3-VL 4B"
        case .qwen35: "Qwen3.5 4B"
        }
    }
    var trace: String { (self == .sol ? "ChatGPT · " : "On device · ") + title }
    var supportsObjectives: Bool { self == .sol || self == .qwen35 }

    // Start on Sol once on upgrade, then retain any explicit offline choice.
    static let preference = "ios-use.chatEngine.v2"
    static func saved(in defaults:UserDefaults = .standard) -> Self {
        Self(rawValue: defaults.string(forKey:preference) ?? "") ?? .sol
    }
}

enum OutputForm: Sendable { case intent, evidence, choice, relevance, step, finalResponse }
protocol ChatInference: Sendable {
    func reply(_ form:OutputForm, instructions:String, input:String) async throws -> Data
}

// Context is derived exclusively from user-authored requests, never screen data.
struct ChatContext: Codable, Sendable {
    private(set) var last: String?
    private(set) var trip: RouteInput?
    mutating func remember(_ job: Job, request: String) {
        last = request
        switch job {
        case .compare(let route,_), .route(let route), .travel(let route,_): trip = route
        default: trip = nil
        }
    }
}
