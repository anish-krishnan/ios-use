// Offline check of session decoding and model selection. No Keychain writes or network calls.
import Foundation
@main
enum SolFixtures {
    static func main() throws {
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
        print("Session round-trip, expiry, grant, replacement, form encoding and engine checks passed.")
    }
}
