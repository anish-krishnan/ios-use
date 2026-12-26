import Foundation

// The user's own words supply every part of the duration. Never round,
// supply a missing unit, or use a duration suggested by a model or a screen.
struct TimerRequest: Equatable, Sendable {
    let seconds: Int
    private static let numbers: [String:Int] = {
        let words = NumberFormatter()
        words.locale = Locale(identifier:"en_US")
        words.numberStyle = .spellOut
        var values = ["a":1, "an":1]
        for value in 1...99 {
            if let label = words.string(from:NSNumber(value:value)) {
                values[label.replacingOccurrences(of:"-",with:" ")] = value
            }
        }
        return values
    }()

    var label: String {
        [(seconds / 3600,"hour"), (seconds / 60 % 60,"minute"), (seconds % 60,"second")]
            .compactMap { value,unit in value == 0 ? nil : "\(value) \(unit)" + (value == 1 ? "" : "s") }
            .joined(separator:" ")
    }

    static func parse(_ input: String) throws -> Self? {
        let normalized = input.lowercased()
            .replacingOccurrences(of:#"[‐‑-]"#,with:" ",options:.regularExpression)
            .split(whereSeparator:\.isWhitespace).joined(separator:" ")
        let prefix = #"^(?:(?:can|could|would|will) you |i(?:'|’)d like (?:you to )?)?(?:please )?"#
        let verb = #"(?:(?:set|start|create|run) (?:me )?(?:a |an |the )?(?:new )?|(?:a )?(?=timer for ))"#
        let body = #"(?:timer(?: for)? (.+?)|(.+?) timer|timer)(?:,? please)?[!?.]?$"#
        guard let match = try NSRegularExpression(pattern:prefix+verb+body)
            .firstMatch(in:normalized,range:NSRange(normalized.startIndex...,in:normalized)) else { return nil }
        let invalid = LiveIssue("Give one timer duration from 1 second to 23 hours 59 minutes 59 seconds, such as “Set a timer for 5 minutes”.")
        guard let span = Range(match.range(at:1),in:normalized) ?? Range(match.range(at:2),in:normalized),
              input.count <= 180, input.range(of:#"(?:^|\s)[‐‑-]|[+−]"#,options:.regularExpression) == nil else { throw invalid }
        var duration = String(normalized[span])
        let segment = try NSRegularExpression(pattern:#"^([0-9]{1,5}|[a-z]+(?: [a-z]+)??) *(hours?|hrs?|h|minutes?|mins?|m|seconds?|secs?|s)(?=$|[0-9 ,])"#)
        var total = 0, last = 86400
        while !duration.isEmpty {
            guard let part = segment.firstMatch(in:duration,range:NSRange(duration.startIndex...,in:duration)),
                  let number = Range(part.range(at:1),in:duration),
                  let unit = Range(part.range(at:2),in:duration),
                  let full = Range(part.range,in:duration) else { throw invalid }
            let phrase = String(duration[number])
            guard let value = Int(phrase) ?? numbers[phrase] else { throw invalid }
            let multiplier = duration[unit].first == "h" ? 3600 : duration[unit].first == "m" ? 60 : 1
            guard multiplier < last else { throw invalid }
            total += value * multiplier
            last = multiplier
            duration.removeSubrange(full)
            if !duration.isEmpty {
                duration = duration.replacingOccurrences(of:#"^,? *(?:and )?"#,with:"",options:.regularExpression)
                if duration.isEmpty { throw invalid }
            }
        }
        guard (1..<86400).contains(total) else { throw invalid }
        return Self(seconds:total)
    }
}

struct TimerReceipt: Codable, Sendable {
    let id: UUID
    let end: Date
    let seconds: Int
}

// The system can acknowledge a scheduling call before the countdown is
// readable. Only retry the read. Every cleanup is scoped to this turn's ID.
@MainActor
struct TimerScheduler {
    var schedule: (UUID,TimeInterval) async throws -> UUID
    var activeDuration: (UUID) throws -> TimeInterval?
    var cancelAndVerify: (UUID) throws -> Void

    func start(_ request:TimerRequest,id:UUID) async throws -> TimerReceipt {
        try Task.checkCancellation()
        let seconds = TimeInterval(request.seconds)
        let end = Date().addingTimeInterval(seconds)
        let returnedID = try? await schedule(id,seconds)
        for _ in 0..<6 {
            if Task.isCancelled || returnedID != id { break }
            if (try? activeDuration(id)) == seconds {
                return TimerReceipt(id:id,end:end,seconds:request.seconds)
            }
            try? await Task.sleep(for:.milliseconds(120))
        }
        do { try cancelAndVerify(id) }
        catch { throw LiveIssue("I couldn’t verify or cancel the timer. Check its status before trying again.") }
        try Task.checkCancellation()
        throw LiveIssue("iOS didn’t confirm the countdown. No timer was left running.")
    }
}
