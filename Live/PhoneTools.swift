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
}
