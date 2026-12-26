import XCTest

final class WebLookupTests: XCTestCase {
    func testOnlyExplicitQueryGoesToExa() throws {
        let request = try WebLookup.request("   blue & red\nboats? ")
        XCTAssertEqual(request.url?.absoluteString, "https://mcp.exa.ai/mcp")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertFalse(request.httpShouldHandleCookies)
        let body = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String:Any]
        let params = body?["params"] as? [String:Any]
        let arguments = params?["arguments"] as? [String:Any]
        XCTAssertEqual(arguments?["query"] as? String, "blue & red boats?")
        XCTAssertEqual(params?["name"] as? String, "web_search_exa")
        for input in ["   ", "a\u{0}b", String(repeating: "a", count: 301)] {
            XCTAssertThrowsError(try WebLookup.request(input))
        }
    }

    private func response(_ links: [String], failed: Bool = false) throws -> Data {
        let entries = links.map { "Title: A result\nURL: \($0)\nHighlights:\nA brief snippet" }
        return try JSONSerialization.data(withJSONObject: [
            "id": 1, "result": ["isError": failed, "content": [
                ["type": "text", "text": entries.joined(separator: "\n\n---\n\n")]
            ]]
        ])
    }

    func testParsesStreamAndRejectsUnusableDestinations() throws {
        let valid = "https://example.org/a"
        let payload = try response(["http://example.org/", "https://someone@example.org/",
                                    "https://127.0.0.1/", "file:///tmp/file", "https://box.local/", valid, valid])
        let event = "event: message\r\ndata: " + String(decoding: payload, as: UTF8.self) + "\r\n\r\n"
        let hits = try WebLookup.parse(Data(event.utf8))
        XCTAssertEqual(hits.map(\.url.absoluteString), [valid])
        XCTAssertEqual(hits.first?.snippet, "A brief snippet")
        XCTAssertEqual(hits.first?.provider, "Exa")
    }

    func testBoundsAndErrors() throws {
        let links = (0..<9).map { "https://example.org/\($0)" }
        XCTAssertEqual(try WebLookup.parse(response(links)).count, 5)
        XCTAssertThrowsError(try WebLookup.parse(response(links, failed: true)))
        XCTAssertThrowsError(try WebLookup.parse(Data("unexpected response".utf8)))
    }
}
