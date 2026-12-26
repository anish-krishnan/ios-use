import Foundation

@main enum ObjectiveBench {
    struct Test:Decodable { let goal,id,answer:String; let needs:[String] }
    static func main() async throws {
        let w = QwenFile.q35
        let url = FileManager.default.homeDirectoryForCurrentUser.appending(path:".ollama/models/blobs/sha256-"+w.digest)
        let model = QwenRunner(file:url,weights:w)
        let cases = try ["frozen","extra"].flatMap { name in
            try JSONDecoder().decode([Test].self,from:Data(contentsOf:URL(fileURLWithPath:"Sim/Objectives/"+name+".json")))
        }
        var count=0
        for test in cases {
            let start=Date()
            var operations=[String]()
            var output:String?
            var uncertainty=false
            do {
                if let scope = ObjectiveScope(test.goal,allowed:Set(PhoneApp.allCases)) {
                    var state = ObjectiveState(scope:scope)
                    for _ in 0..<8 {
                        let step = try await state.propose(using:model)
                        guard case .use(let op) = step else {
                            if step == .finish { output=state.answer }
                            break
                        }
                        operations.append(op.rawValue)
                        let value:ObjectiveValue
                        if let local=state.localResult(op,now:Date(timeIntervalSince1970:36000)) { value=local }
                        else {
                            switch op {
                            case .travel: value = .interval(1440)
                            case .web: value = .text("Mount Fuji is 3776 m high.")
                            case .weather: value = .text("59°")
                            case .screen:
                                if scope.tabChange {
                                    var nav = TabNavigation(goal:scope.goal)
                                    for pass in 0...2 {
                                        let tabs = ["World Clock","Stopwatch","Timers"].enumerated().map { index,label in
                                            ObservedTab(label:label,selected:index == (pass < 2 ? 0 : 1),frame:CGRect(x:100*index,y:800,width:100,height:50))
                                        }
                                        try nav.observe(tabs)
                                        if nav.verified { operations.append("verify"); break }
                                        let (instructions,input) = try nav.prompt(tabs)
                                        let data = try await model.reply(.evidence,instructions:instructions,input:input)
                                        _ = try nav.validate(data,tabs:tabs)
                                        operations.append("navigate")
                                    }
                                    guard nav.verified,let target = nav.target else {throw IntentGate.unsupported}
                                    value = .text(target)
                                } else { value = .text("Clock, Stopwatch, Timers") }
                            default: throw IntentGate.unsupported
                            }
                        }
                        try state.accept(op,value)
                    }
                } else {
                    // Run the same fallback gate without any dispatch.
                    if let _ = try PhoneTool.parse(test.goal) { uncertainty=true }
                    else if let _ = try? await DevicePlanner(engine:model).plan(test.goal,allowed:Set(PhoneApp.allCases)) { uncertainty=true }
                }
            } catch { print("error",test.id,error) }
            let success = test.needs.isEmpty ? output == nil && operations.isEmpty && !uncertainty :
                Set(test.needs).isSubset(of:Set(operations)) && output?.contains(test.answer) == true
            if success { count += 1 }
            print(test.id,success ? "pass" : "FAIL",Int(Date().timeIntervalSince(start)*1000),operations,output ?? "-")
            fflush(stdout)
        }
        print("Completed",count,"/",cases.count)
        await model.unload()
        if count != cases.count { exit(1) }
    }
}
