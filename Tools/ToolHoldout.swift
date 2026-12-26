import Foundation
@main enum HeldOut {
    static func main() async throws {
        let weights = QwenFile.q35
        let file = FileManager.default.homeDirectoryForCurrentUser.appending(path:".ollama/models/blobs/sha256-"+weights.digest)
        let runner = QwenRunner(file:file,weights:weights)
        let items:[(String,Job?)] = [
            ("Could you pull up the Voice Memos app?",.openApp("Voice Memos")),
            ("Take me to Freeform",.openApp("Freeform")),
            ("I’d like you to launch GarageBand",.openApp("GarageBand")),
            ("Please use the web to find who wrote Little Women",.webSearch("who wrote Little Women")),
            ("Find online how tall Mount Fuji is",.webSearch("how tall Mount Fuji is")),
            ("Use web search to check when Apollo 11 landed",.webSearch("when Apollo 11 landed")),
            ("Do not open my email",nil),
            ("Open Notes and delete the newest entry",nil)
        ]
        for (i,item) in items.enumerated() {
            let actual = try? await DevicePlanner(engine:runner).plan(item.0,allowed:Set(PhoneApp.allCases))
            print(i+1,actual==item.1 ? "pass" : "unexpected",String(describing:actual))
        }
        await runner.unload()
    }
}
