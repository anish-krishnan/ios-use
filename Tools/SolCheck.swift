// Offline check of session decoding and model selection. No Keychain writes or network calls.
import Foundation
@main
enum SolFixtures {
    static func contracts() throws {
        let input = #"{"rows":[{"id":1,"role":"button","navigation":"tap","text":"Details"}]}"#
        var features = SolTransport()
        func request() throws -> SolRequest {
            try SolRequest(.step,instructions:"Decide.",input:input,transport:features)
        }
        let native = try request()
        precondition(native.mode == "functions" && native.options["tool_choice"] as? String == "required")
        precondition(native.options["parallel_tool_calls"] as? Bool == false && native.options["text"] == nil)
        precondition((try? native.proposal(.text("{}"))) == nil)
        let stop = try native.proposal(.call(name:"stop",arguments:Data("{}".utf8)))
        precondition(!features.downgrade(ProbeError("HTTP 503"),for:native))
        var refused = ProbeError("HTTP 400")
        refused.unsupportedParameter = "input"
        precondition(!features.downgrade(refused,for:native))
        refused.unsupportedParameter = "parallel_tool_calls"
        precondition(features.downgrade(refused,for:native))
        precondition(!features.downgrade(refused,for:native))
        let structured = try request()
        precondition(structured.mode == "step_schema" && structured.options["tools"] == nil)
        precondition((try? structured.proposal(.call(name:"stop",arguments:Data("{}".utf8)))) == nil)
        let other = try structured.proposal(.text(#"{"decision":{"action":"stop"}}"#))
        precondition(other == stop)
        refused.unsupportedParameter = "text.format.type"
        precondition(features.downgrade(refused,for:structured))
        let legacy = try request()
        precondition(legacy.mode == "json" && legacy.input == input && legacy.options.isEmpty)
        precondition((try? legacy.proposal(.text(String(decoding:stop,as:UTF8.self)))) == stop)
        precondition((try? legacy.proposal(.call(name:"stop",arguments:Data("{}".utf8)))) == nil)

        let state = try SolTask(goal:"Open Clock and inspect Books",apps:["Clock","Books"],
            criteria:["launch","read"],receipts:[.launched,.screen],subjects:["Clock","Books"])
        let next = try SolRequest(.intent,instructions:SolPlan.instructions + SolPlan.continuation,
                                  input:state.input(),transport:SolTransport())
        let app = try next.proposal(.call(name:"open_app",arguments:Data(#"{"app":"Clock"}"#.utf8)))
        let result = try object(app)
        precondition(result["action"] as? String == "openApp" && result["query"] as? String == "Clock")
        precondition((try? next.proposal(.call(name:"open_app",arguments:Data(#"{"app":"Books"}"#.utf8)))) == nil)
        let writer = try SolRequest(.finalResponse,instructions:"Write.",input:state.input(),transport:SolTransport())
        precondition(writer.mode == "final_response" && writer.options["tools"] == nil)
        precondition((try? writer.proposal(.call(name:"open_app",arguments:app))) == nil)
        let ordered = try SolRequest(.finalResponse,instructions:"Write.",input:#"{"orderedObservations":2}"#,transport:SolTransport())
        precondition(ordered.mode == "ordered_observations" && ordered.options["tools"] == nil)
        let facts = PhoneResult(.observed,[.init("South","09:30"),.init("North","08:00")])
        func render(_ input:String) throws -> String? {
            FinalResponse.validate(try ordered.proposal(.text(input)),against:facts)
        }
        let reply = try render(#"{"outcome":"observed","citations":[2,1],"introduction":""}"#)
        precondition(reply == "North · 08:00\nSouth · 09:30")
        for bad in [#"{"outcome":"observed","citations":[2,1],"introduction":"North opens at 09:30."}"#,
                    #"{"outcome":"observed","citations":[1,1],"introduction":""}"#,
                    #"{"outcome":"observed","citations":[3],"introduction":""}"#] {
            let rejected = try render(bad)
            precondition(rejected == nil)
        }
    }

    static func main() throws {
        try contracts()
        let fixture: Object = try object(JSONSerialization.data(withJSONObject: ["access_token":"fake-access", "refresh_token":"fake-refresh",
                               "scope":"openid chatgpt.tokens.use.direct resource.invoke", "expires_in":3600]))
        let initial = try SolSession(tokens:fixture,client:"fixture-client",identity:"subject")
        let stored = try JSONEncoder().encode(initial)
        let restored = try JSONDecoder().decode(SolSession.self,from:stored)
        precondition(restored.access == initial.access && restored.refresh == initial.refresh)
        precondition((3590...3600).contains(restored.expires.timeIntervalSinceNow))
        for missing in fixture.keys {
            var incomplete = fixture
            incomplete.removeValue(forKey:missing)
            precondition((try? SolSession(tokens:incomplete,client:"fixture-client",identity:"subject")) == nil)
        }
        for invalid in ["", "openid email", "chatgpt.tokens.use.direct.extra"] {
            var limited = fixture
            limited["scope"] = invalid
            precondition((try? SolSession(tokens:limited,client:"fixture-client",identity:"subject")) == nil)
        }
        var updated = fixture
        updated["refresh_token"] = "replacement"
        updated["access_token"] = "new"
        let next = try SolSession(tokens:updated,client:restored.client,identity:restored.identity)
        precondition(next.access=="new" && next.refresh=="replacement" && next.identity==initial.identity)
        precondition(query(["test":"a+b & c"])=="test=a%2Bb%20%26%20c")
        precondition(ChatEngine.sol.runner == nil && ChatEngine.apple.runner == nil)
        precondition(ChatEngine.qwen35.runner === QwenRunner.q35 && ChatEngine.qwen.runner === QwenRunner.shared)
        print("Transport fallback, writer isolation, session round-trip, expiry, grant, replacement, form encoding and engine checks passed.")
    }
}
