import Foundation

struct WebHit: Identifiable, Codable, Sendable, Equatable {
    let title: String
    let snippet: String
    let url: URL
    var id: URL { url }
    var provider: String { WebLookup.provider }
}

/// Sends the explicit search phrase only. Snippets are untrusted data.
/// No links in the response are fetched or used to select more tools.
enum WebLookup {
    static let provider = "Exa"
    enum Failure: LocalizedError {
        case invalidQuery, unavailable, rateLimited
        var errorDescription: String? {
            switch self {
            case .invalidQuery: "Enter a public search phrase of up to 300 characters."
            case .unavailable: "Exa search is unavailable. Try again later."
            case .rateLimited: "Exa’s shared search limit was reached. Try again later."
            }
        }
    }

    static func request(_ query: String) throws -> URLRequest {
        let phrase = query.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard (1...300).contains(phrase.count), phrase.utf8.count <= 1200,
              phrase.rangeOfCharacter(from: .controlCharacters) == nil else { throw Failure.invalidQuery }
        var request = URLRequest(url: URL(string: "https://mcp.exa.ai/mcp")!)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("ios-use/1.0", forHTTPHeaderField: "User-Agent")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "method": "tools/call",
            "params": ["name": "web_search_exa", "arguments": [
                "query": phrase, "numResults": 5, "contextMaxCharacters": 4500
            ]]
        ])
        return request
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    static func search(_ query: String) async throws -> [WebHit] {
        let request = try request(query)
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 9
        config.timeoutIntervalForResource = 12
        let session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            try Task.checkCancellation()
            let (stream, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { throw Failure.unavailable }
            if http.statusCode == 429 { throw Failure.rateLimited }
            guard http.statusCode == 200 else { throw Failure.unavailable }
            var bytes = Data()
            for try await byte in stream {
                guard bytes.count < 131072 else { throw Failure.unavailable }
                bytes.append(byte)
            }
            try Task.checkCancellation()
            return try parse(bytes)
        } catch {
            try Task.checkCancellation()
            throw error as? Failure ?? .unavailable
        }
    }

    private struct Envelope: Decodable {
        struct Result: Decodable {
            struct Block: Decodable { let type: String; let text: String? }
            let isError: Bool?
            let content: [Block]
        }
        let result: Result
        let id: Int
    }

    static func parse(_ body: Data) throws -> [WebHit] {
        let text = String(decoding: body, as: UTF8.self)
        let payload = text.split(whereSeparator: \.isNewline).first { $0.hasPrefix("data:") }
        let json = payload.map { Data($0.dropFirst(5).utf8) } ?? body
        guard let reply = try? JSONDecoder().decode(Envelope.self, from: json),
              reply.id == 1, reply.result.isError != true else { throw Failure.unavailable }
        var hits = [WebHit]()
        for block in reply.result.content where block.type == "text" {
            guard let source = block.text else { continue }
            for entry in source.components(separatedBy: "\n---\n") {
                let lines = entry.split(whereSeparator: \.isNewline)
                guard lines.count > 2, lines[0].hasPrefix("Title: "), lines[1].hasPrefix("URL: "),
                      let url = URL(string: String(lines[1].dropFirst(5)), encodingInvalidCharacters: false),
                      url.scheme == "https", url.user == nil, url.password == nil,
                      let host = url.host, host.contains("."), !host.hasSuffix(".local"),
                      host.last?.isLetter == true, !hits.contains(where: { $0.url == url }),
                      let start = lines.firstIndex(where: { $0 == "Highlights:" || $0 == "Text:" }) else { continue }
                let title = String(lines[0].dropFirst(7).prefix(150))
                let snippet = lines.dropFirst(start+1).joined(separator: " ")
                    .split(whereSeparator: \.isWhitespace).joined(separator: " ")
                guard !title.isEmpty, !snippet.isEmpty else { continue }
                hits.append(WebHit(title: title, snippet: String(snippet.prefix(320)), url: url))
                if hits.count == 5 { return hits }
            }
        }
        guard !hits.isEmpty else { throw Failure.unavailable }
        return hits
    }
}
