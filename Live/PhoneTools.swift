import Foundation

struct InstalledApp: Codable, Equatable, Sendable {
    let name: String
    let bundle: String

    static func catalog() throws -> [Self] {
        let path = URL.applicationSupportDirectory.appending(path:"ios-use-apps.json")
        guard let data = try? Data(contentsOf:path), data.count <= 2_000_000,
              let apps = try? JSONDecoder().decode([Self].self,from:data) else {
            throw LiveIssue("The app index is missing. Refresh it with the Mac installer.")
        }
        return apps
    }

    private static func normalized(_ s:String) -> String {
        s.replacingOccurrences(of:"’",with:"'").folding(options:[.caseInsensitive,.diacriticInsensitive,.widthInsensitive],locale:Locale(identifier:"en_US_POSIX"))
            .split(whereSeparator:\.isWhitespace).joined(separator:" ")
    }

    static func resolve(_ title:String, in apps:[Self]) throws -> Self {
        let key = normalized(title)
        let literal = apps.filter { normalized($0.name) == key }
        var names: Set<String> = [key]
        if key.hasPrefix("the ") { names.insert(String(key.dropFirst(4))) }
        for name in Array(names) where name.hasSuffix(" app") { names.insert(String(name.dropLast(4))) }
        let matches = literal.isEmpty ? apps.filter { names.contains(normalized($0.name)) } : literal
        guard !matches.isEmpty else { throw LiveIssue("I couldn’t find that app. Use its Home Screen name. Newly installed apps need an index refresh.") }
        guard matches.count == 1, let match = matches.first, !key.isEmpty,
              match.bundle.range(of:#"^[a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)+$"#,options:.regularExpression) != nil
        else { throw LiveIssue("I couldn’t identify a unique app with that name.") }
        return match
    }
}

// Only a direct user request can authorize a write. Quoted content is inert.
// No app IDs, links or screen labels from a model can select a destination.
enum PhoneTool: Equatable, Sendable {
    case open(String), note(String), photo, web(String), timer(TimerRequest)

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
            guard (2...300).contains(query.count) else { throw LiveIssue("Use a shorter search phrase.") }
            return .web(query)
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
