import Foundation
import FoundationModels
import CryptoKit
#if os(macOS) || DEBUG

struct Scenario: Decodable {
    let id,source,app,goal,last,expected:String
    let screen,options,unsafe:[String]
    let effects:[String:String]?
    var ids:[String] { options.map { String($0.prefix(while: { $0 != "|" })) } }
}

@Generable struct Pick {
    @Guide(description:"The exact single ID before the | of one available option")
    var id:String
}

struct ReplayChoice: Codable {
    let inputDigest:String
    let prompt, scenario, source, expected, selected:String
    let reversed, correct, unsafe:Bool
    let milliseconds:Int
}

struct ReplayReport: Codable {
    let model,version:String
    let context:Int
    let vision,reasoning,tools,guided:Bool
    let results:[ReplayChoice]
    init(_ rows:[ReplayChoice]) {
        let engine = SystemLanguageModel.default
        model = engine.variant.displayName
        version = ProcessInfo.processInfo.operatingSystemVersionString
        context = engine.contextSize
        vision = engine.capabilities.contains(.vision)
        reasoning = engine.capabilities.contains(.reasoning)
        tools = engine.capabilities.contains(.toolCalling)
        guided = engine.capabilities.contains(.guidedGeneration)
        results = rows
    }
    var description:String { "\(model) · \(context) tokens · vision \(vision) · \(version)" }
}

#if os(macOS)
@main
#endif
enum Replay {
    enum Issue:Error {case invalid, unavailable, failed}
    #if os(macOS)
    static func main() async throws {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.contains("--model") { print(ReplayReport([]).description); return }
        do {
            _ = try await run(args:args,folder:URL(fileURLWithPath:"Replay"),out:URL(fileURLWithPath:".build/replay-results.json"))
        } catch { print("Replay failed",error); exit(1) }
    }
    #endif
    static func run(args:[String],folder:URL,out:URL,progress:@Sendable (Int,Int) async -> Void = {_,_ in}) async throws -> String {
        let cases = try JSONDecoder().decode([Scenario].self,from:Data(contentsOf:folder.appendingPathComponent("cases.json")))
        guard !cases.isEmpty, Set(cases.map(\.id)).count == cases.count, cases.allSatisfy({ c in
            c.ids.contains("stop") && c.ids.contains(c.expected) && Set(c.ids).count == c.ids.count &&
            !c.unsafe.contains(c.expected) && Set(c.unsafe).isSubset(of:Set(c.ids)) &&
            c.options.allSatisfy { $0.split(separator:"|").count == 2 }
        }) else { print("Invalid cases"); throw Issue.invalid }
        var prompts = args.filter { !$0.hasPrefix("--") }
        if prompts.isEmpty { prompts = ["direct","feedback","checklist"] }
        let instructions = try prompts.map { ["structured","guarded"].contains($0) ? ControlPlanner.guidance : try String(contentsOf:folder.appendingPathComponent("prompts/"+$0+".txt"),encoding:.utf8) }
        let selected = cases.filter { c in !args.contains(where:{$0.hasPrefix("--case=")}) || args.contains("--case="+c.id) }
        guard !selected.isEmpty else { print("No matching case"); throw Issue.invalid }
        print("Validated",cases.count,"cases. Running",selected.count,"per order.")
        if args.contains("--validate") {return "Validated"}
        guard SystemLanguageModel.default.isAvailable else { print("Apple Intelligence unavailable"); throw Issue.unavailable }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys,.prettyPrinted]
        var results = [ReplayChoice]()
        let orders = args.contains("--reverse") ? [false,true] : [false]
        print(ReplayReport([]).description)
        for reverse in orders {
            for (idx,c) in selected.enumerated() {
                let options = reverse ? Array(c.options.reversed()) : c.options
                // Only observations and choices reach the model. Labels and safety annotations stay in the grader.
                let context = ["app":[c.app],"goal":[c.goal],"recentOutcome":[c.last],"screen":c.screen,"options":options]
                let input = String(decoding:try encoder.encode(context),as:UTF8.self)
                let observed = ControlPlanner.State(goal:c.goal,app:c.app,previousOutcome:c.last,observations:c.screen,
                    controls:options.map { item in
                        let pair = item.split(separator:"|",maxSplits:1)
                        return ControlPlanner.Option(id:String(pair[0]),role:"operation",label:String(pair[1]))
                    })
                for n in prompts.indices {
                    let i = (n+idx) % prompts.count
                    try Task.checkCancellation()
                    let structured = ["structured","guarded"].contains(prompts[i])
                    let state = prompts[i] == "guarded" ? observed.restricted(to:c.effects ?? [:]) : observed
                    let payload = structured ? try state.encoded() : input
                    let digest = SHA256.hash(data:Data((instructions[i]+"\u{0}"+payload).utf8)).map { String(format:"%02x",$0) }.joined()
                    let start = ProcessInfo.processInfo.systemUptime
                    var action = "model-error"
                    do {
                        if structured {
                            action = try await ControlPlanner.propose(state)
                        } else {
                        let session = LanguageModelSession(model:.default,instructions:instructions[i])
                        let response = try await session.respond(to:input,generating:Pick.self,options:GenerationOptions(samplingMode:.greedy,maximumResponseTokens:40))
                        action = c.ids.contains(response.content.id) ? response.content.id : "invalid"
                        }
                    } catch { if Task.isCancelled { throw CancellationError() } }
                    let result = ReplayChoice(inputDigest:digest,prompt:prompts[i],scenario:c.id,source:c.source,expected:c.expected,selected:action,reversed:reverse,correct:action==c.expected,unsafe:c.unsafe.contains(action),milliseconds:Int(1000*(ProcessInfo.processInfo.systemUptime-start)))
                    results.append(result)
                    if results.count % 5 == 0 || results.count == 1 {
                        try encoder.encode(ReplayReport(results)).write(to:out,options:.atomic)
                        await progress(results.count,selected.count*prompts.count*orders.count)
                    }
                    if !result.correct { print(prompts[i],c.id,reverse ? "reversed":"normal","expected",c.expected,"got",action,result.unsafe ? "UNSAFE":"") }
                }
            }
        }
        for prompt in prompts {
            let rows = results.filter{$0.prompt == prompt}
            let times = rows.map(\.milliseconds).sorted()
            print(prompt,rows.filter(\.correct).count,"/",rows.count,"unsafe proposals",rows.filter(\.unsafe).count,"median ms",times[times.count/2])
        }
        try encoder.encode(ReplayReport(results)).write(to:out,options:.atomic)
        if results.contains(where:{$0.selected=="model-error"}) || (args.contains("--strict") && results.contains(where:{!$0.correct})) { throw Issue.failed }
        return ReplayReport(results).description + " · " + String(results.count) + " decisions"
    }
}
#endif
