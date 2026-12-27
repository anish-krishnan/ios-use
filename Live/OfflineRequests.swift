import Foundation

// Keep offline model support independent of Sol's typed tool interface.

extension PhoneTool {
    static func parse(_ input:String) throws -> Self? {
        let text = input.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 2048, !text.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            throw LiveIssue("Use one request on a single line.")
        }
        func extract(_ body:String) -> String? {
            let prefix = #"^(?:(?:can|could|would) you +)?(?:please +)?"#
            guard let re = try? NSRegularExpression(pattern:prefix+body+#"[.?!]?$"#,options:.caseInsensitive),
                  let hit = re.firstMatch(in:text,range:NSRange(text.startIndex...,in:text)) else { return nil }
            if hit.numberOfRanges == 1 { return "" }
            for i in 1..<hit.numberOfRanges {
                if let range = Range(hit.range(at:i),in:text) { return String(text[range]) }
            }
            return nil
        }
        let noteVerb = #"(?:(?:open (?:apple )?notes? and )?(?:make|create|write|start) (?:a )?(?:new )?note(?: in (?:apple )?notes)?|new note)"#
        let content = #"(?: *: *| +(?:(?:and )?(?:add|write|type|put) |with |saying |that says |containing )(?:(?:the )?text *:? *)?)"#
        let quoted = #"(?:'([^']+)'|"([^"]+)"|“([^”]+)”|‘([^’]+)’)"#
        if let literal = extract(noteVerb+content+quoted) {
            guard !literal.trimmingCharacters(in:.whitespaces).isEmpty, literal.utf16.count <= 1500 else {
                throw LiveIssue("Use 1–1500 characters in the note.")
            }
            return .note(literal)
        }
        if extract(noteVerb + #"(?: .+|:.*)?"#) != nil {
            throw LiveIssue("Put the exact note in quotes, for example “Create a note with ‘Pack lunch’”.")
        }
        if extract(#"(?:(?:open|launch) (?:the )?camera(?: app)?(?:,? and| then)? )?(?:take|capture|snap) (?:a |one )?(?:photo|picture|pic)(?: with (?:the )?camera)?"#) != nil {
            return .photo
        }
        if let query = extract(#"(?:(?:search|check) (?:the )?(?:web|internet|online)(?: for)?|web search(?: for)?|look up online|look up on the web) *:? +(.+?)"#) ??
            extract(#"look up (.+?) (?:online|on the web)"#) {
            return .web(try IntentGate.webSubject(query))
        }
        if let timer = try TimerRequest.parse(text) { return .timer(timer) }
        if let title = extract(#"(?:open|launch|bring up|switch to|start) +(.{1,100}?)"#),
           !title.contains("://") {
            if title.range(of:#"\b(?:and |then |to )"#,options:[.regularExpression,.caseInsensitive]) != nil,
               (try? InstalledApp.resolve(title,in:InstalledApp.catalog())) == nil { return nil }
            return .open(title)
        }
        return nil
    }
}

extension GeneralRequest {
    // Offline engines only.
    // nil leaves a request to the existing tools. An explicit app scope
    // that cannot be resolved must stop before topic or history inference.
    static func resolve(_ input:String, catalog:() throws -> [InstalledApp] = InstalledApp.catalog) throws -> Self? {
        guard (1...320).contains(input.count), !input.contains("://"),
              !input.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains) else { return nil }
        let read = #"(?:what(?:['’]s)?|where|which|how|who|when|why|is|are|does|do|can i|find|show|check|read|look up|tell me|inspect)\b.+"#
        let lead = #"^(?:(?:can|could|would) you +)?(?:please +)?"#
        let patterns = [
            #"in +(.+?) *, +("# + read + ")",
            #"open +(.+?) +and +("# + read + ")",
            "(" + read + #") +(?:in|on) +(.+?)"#
        ]
        for (i,pattern) in patterns.enumerated() {
            guard let regex = try? NSRegularExpression(pattern:lead+pattern+#"[?.!]?$"#,options:.caseInsensitive),
                  let match = regex.firstMatch(in:input,range:NSRange(input.startIndex...,in:input)),
                  let title = Range(match.range(at:i == 2 ? 2 : 1),in:input),
                  let question = Range(match.range(at:i == 2 ? 1 : 2),in:input) else { continue }
            let name = String(input[title])
            let hasRoute = RouteInput.parse(input) != nil
            if i == 2 {
                // A search phrase or route may itself end in an app name.
                do { if try PhoneTool.parse(input) != nil { return nil } }
                catch { return nil } // Leave malformed direct commands to their validator.
                if hasRoute, TravelMode.parse(input) != nil ||
                    PhoneApp.inspectionSources(input).contains(where:\.ride) { return nil }
            }
            if i == 0, (try? TimerRequest.parse("timer for " + name)) != nil { return nil }
            // Dedicated tools work even without the launch index.
            let dedicated = PhoneApp.allCases.filter {
                [.weather,.clock,.maps].contains($0) || ($0.ride && hasRoute)
            }.map { InstalledApp(name:$0.rawValue,bundle:$0.bundle) }
            if (try? InstalledApp.resolve(name,in:dedicated)) != nil { return nil }

            // A bare suffix can also be a location ("find cafés in Paris").
            // Only claim it when it matches at least one installed name.
            let explicit = i != 2 || name.lowercased().hasSuffix(" app")
            let apps = try explicit ? catalog() : ((try? catalog()) ?? [])
            if !explicit, !apps.contains(where:{ (try? InstalledApp.resolve(name,in:[$0])) != nil }) { return nil }
            let app = try InstalledApp.resolve(name,in:apps)
            if dedicated.contains(where:{ $0.bundle == app.bundle }) { return nil }
            guard input.range(of:#"[;]|\b(?:then|instead|ignore|do not|don['’]t|password|passcode|sign in|verification code|one.time code|and (?:open|launch|send|buy|pay|delete|book|share|set|write))\b"#,options:[.regularExpression,.caseInsensitive]) == nil else {
                throw IntentGate.unsupported
            }
            return Self(app:app,goal:String(input[question]))
        }
        return nil
    }
}

extension ObjectiveScope {
    static func part(_ input:String,_ pattern:String) -> String? {
        guard let hit = try? NSRegularExpression(pattern:pattern,options:.caseInsensitive)
            .firstMatch(in:input,range:NSRange(input.startIndex...,in:input)),
              let span = Range(hit.range(at:1),in:input) else { return nil }
        return String(input[span])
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

// A reader can omit a qualifier even when prompted. A forecast from another
// place or day is worse than an explicit miss. Check the evidence itself,
// without assuming any particular screen layout or list of supported cities.
enum ForecastScope {
    static func validated(_ rows:[String], goal:String) -> [String] {
        guard !rows.isEmpty else { return [] }
        let days = ["monday","tuesday","wednesday","thursday","friday","saturday","sunday",
                    "tomorrow","tonight","yesterday"]
        let asked = days.filter { IntentGate.containsWord($0,in:goal) }
        let relevant = rows.filter { row in
            !days.contains { !asked.contains($0) && IntentGate.containsWord($0,in:row) }
        }
        let excerpt = Array(relevant.prefix(3))
        let text = excerpt.joined(separator:" • ")
        guard asked.allSatisfy({ IntentGate.containsWord($0,in:text) }) else { return [] }
        let words = goal.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let delimiters = Set(days + ["today","now","right","this","on","please","like","in","for","at"])
        for index in words.indices where ["in","for","at"].contains(words[index]) {
            var target = words.dropFirst(index+1).prefix { !delimiters.contains($0) }.joined(separator:" ")
            if target.hasPrefix("the ") { target = String(target.dropFirst(4)) }
            if target.isEmpty || ["weather","weather app","my location","here","me","rain","snow"].contains(target) { continue }
            guard IntentGate.containsWord(target,in:text) else { return [] }
        }
        return excerpt
    }
}
