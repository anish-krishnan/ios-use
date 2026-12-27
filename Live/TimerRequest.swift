import Foundation

enum LiteralNumber {
    static let words: [String:Int] = {
        let words = NumberFormatter()
        words.locale = Locale(identifier:"en_US")
        words.numberStyle = .spellOut
        var values = [String:Int]()
        for value in 0...99 {
            if let label = words.string(from:NSNumber(value:value)) {
                values[label.replacingOccurrences(of:"-",with:" ")] = value
            }
        }
        return values
    }()

    static func picker(_ literal:String, in request:String) -> Int? {
        let pattern = #"(?<![\p{L}\p{N}.+\-−])"# + NSRegularExpression.escapedPattern(for:literal) + #"(?![\p{L}\p{N}-]|\.[0-9])"#
        guard request.range(of:pattern,options:.regularExpression) != nil else { return nil }
        if let n = Int(literal), (0...9999).contains(n), String(n) == literal { return n }
        return words[literal.lowercased().replacingOccurrences(of:"-",with:" ")]
    }
}

// The user's own words supply every part of the duration. Never round,
// supply a missing unit, or use a duration suggested by a model or a screen.
struct TimerRequest: Equatable, Sendable {
    let seconds: Int
    private static let numbers = LiteralNumber.words.merging(["a":1,"an":1]) { current,_ in current }

    var label: String {
        [(seconds / 3600,"hour"), (seconds / 60 % 60,"minute"), (seconds % 60,"second")]
            .compactMap { value,unit in value == 0 ? nil : "\(value) \(unit)" + (value == 1 ? "" : "s") }
            .joined(separator:" ")
    }

    static let invalidDuration = LiveIssue("Give one timer duration from 1 second to 23 hours 59 minutes 59 seconds, such as “Set a timer for 5 minutes”.")

    // Bind the interval to the message. This does not grant permission to start.
    static func quotedDuration(_ literal:String,in input:String) -> Self? {
        guard !literal.isEmpty, let range = input.range(of:literal),
              input[..<range.lowerBound].last.map({ $0.isWhitespace }) ?? true,
              input[range.upperBound...].first.map({ $0.isWhitespace || ".,?!".contains($0) }) ?? true else { return nil }
        // Reject fragments of one compound interval and competing alternatives.
        // A separate calculation, address or other number is not a duration choice.
        let left = String(input[..<range.lowerBound]), right = String(input[range.upperBound...])
        let unit = #"(?:hours?|hrs?|h|minutes?|mins?|m|seconds?|secs?|s)"#
        let number = "(?:[0-9]{1,5}|" + numbers.keys.sorted().joined(separator:"|") + ")"
        let gap = #"\s*,?\s*(?:and|or|to|[-–—/])?\s*"#
        let part = #"\b"# + number + #"[\s-]*"# + unit + #"\b"#
        guard left.range(of:part + gap + "$",options:[.regularExpression,.caseInsensitive]) == nil,
              right.range(of:"^" + gap + part,options:[.regularExpression,.caseInsensitive]) == nil,
              left.range(of:#"\b[0-9]+\s+(or|to)\s*$"#,options:[.regularExpression,.caseInsensitive]) == nil
        else { return nil }
        return try? interval(literal)
    }

    // Offline command grammar. Sol passes only the independently bound interval.
    static func parse(_ input: String) throws -> Self? {
        let normalized = input.lowercased()
            .replacingOccurrences(of:#"[‐‑-]"#,with:" ",options:.regularExpression)
            .split(whereSeparator:\.isWhitespace).joined(separator:" ")
        let prefix = #"^(?:(?:can|could|would|will) you |i(?:'|’)d like (?:you to )?)?(?:please )?"#
        let verb = #"(?:(?:set|start|create|run) (?:me )?(?:a |an |the )?(?:new )?|(?:a )?(?=timer for ))"#
        let body = #"(?:timer(?: for)? (.+?)|(.+?) timer|timer)(?:,? please)?[!?.]?$"#
        guard let match = try NSRegularExpression(pattern:prefix+verb+body)
            .firstMatch(in:normalized,range:NSRange(normalized.startIndex...,in:normalized)) else { return nil }
        let invalid = Self.invalidDuration
        guard let span = Range(match.range(at:1),in:normalized) ?? Range(match.range(at:2),in:normalized),
              input.count <= 180, input.range(of:#"(?:^|\s)[‐‑-]|[+−]"#,options:.regularExpression) == nil else { throw invalid }
        return try interval(String(normalized[span]))
    }

    static func interval(_ literal:String) throws -> Self {
        let invalid = Self.invalidDuration
        guard (1...180).contains(literal.count),
              literal.range(of:#"(?:^|\s)[‐‑-]|[+−]"#,options:.regularExpression) == nil else { throw invalid }
        var duration = literal.lowercased()
            .replacingOccurrences(of:#"[‐‑-]"#,with:" ",options:.regularExpression)
            .split(whereSeparator:\.isWhitespace).joined(separator:" ")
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

// The start event is never retried. Require two independent observations
// of one running countdown in Clock, consistent with elapsed monotonic time.
struct ClockCountdown {
    let seconds:Int
    let excerpt:String

    init?(_ page:AgentPage) {
        guard page.rows.contains(where:{ $0.role == "tab" && $0.selected && $0.text == "Timers" }),
              page.rows.filter({ $0.role == "button" && $0.enabled && $0.text == "Pause" }).count == 1,
              !page.rows.contains(where:{ $0.role == "picker" || $0.text == "Resume" }) else { return nil }
        let candidates = page.rows.compactMap { row -> (Int,String)? in
            guard ["text","group","cell"].contains(row.role) else { return nil }
            let text = row.text
            if text.range(of:#"^(?:[0-9]{1,2}:)?[0-5]?[0-9]:[0-5][0-9]$"#,options:.regularExpression) != nil {
                return (text.split(separator:":").reduce(0) { $0 * 60 + (Int($1) ?? 0) },text)
            }
            let interval = text.replacingOccurrences(of:#" remaining$"#,with:"",options:[.regularExpression,.caseInsensitive])
            guard interval.contains(where:\.isNumber), interval.lowercased().contains("second"),
                  let value = try? TimerRequest.interval(interval) else { return nil }
            return (value.seconds,text)
        }
        guard let only = candidates.first, Set(candidates.map({ $0.0 })).count == 1 else { return nil }
        (seconds,excerpt) = only
    }

    func verifies(_ timer:TimerRequest, after first:Self, firstElapsed:TimeInterval, elapsed:TimeInterval) -> Bool {
        guard firstElapsed >= 0, elapsed > firstElapsed, seconds > 0, first.seconds > seconds,
              first.seconds <= timer.seconds, firstElapsed < 8, elapsed < 12 else { return false }
        return abs(Double(timer.seconds - first.seconds) - firstElapsed) <= 1.5 &&
            abs(Double(timer.seconds - seconds) - elapsed) <= 1.5 &&
            abs(Double(first.seconds - seconds) - (elapsed - firstElapsed)) <= 1.25
    }
}
