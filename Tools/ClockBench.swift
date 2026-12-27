// Mac-only contract test. The planner and native authorization are real.
// A scripted model and fictional accessibility tree replace Sol and Clock.
import Foundation

private struct Script: ChatInference {
    let move:String
    func reply(_ form:OutputForm,instructions:String,input:String) async throws -> Data {
        if form == .intent {
            precondition(input == "Set a 10m timer via the Clock app")
            return Data(#"{"action":"timer","query":"Clock","duration":"10m"}"#.utf8)
        }
        if form == .choice { return Data(#"{"label":"createTimer"}"#.utf8) }
        let body = try JSONSerialization.jsonObject(with:Data(input.utf8)) as! [String:Any]
        let rows = body["rows"] as! [[String:Any]]
        let choices = rows.filter { $0["navigation"] as? String == move }
        precondition(choices.count == 1, "Expected one " + move)
        let id = choices[0]["id"] as! Int
        return Data(#"{"action":"navigate","rows":[\#(id)],"question":""}"#.utf8)
    }
}

@main enum ClockBench {
    static func main() async throws {
        try await checkNativeInteractions()
        let clock = InstalledApp(name:"Clock",bundle:PhoneApp.clock.bundle)
        let plan = try await SolPlan.interpret("Set a 10m timer via the Clock app",using:Script(move:""),
                                               allowed:[.clock]) { [clock] }
        guard case .explore(let task) = plan, case .clockTimer(let timer) = task.effect,
              timer.seconds == 600, task.app == clock, task.effect.confirmation(in:clock.name) == nil
        else { fatalError("Clock scope") }
        let inputs = InteractionScope(task.effect.inputs,true)! // simulate a verified Clock launch
        var planner = GeneralAgent(goal:task.goal,app:clock.name,hasImage:false,effect:task.effect)
        let stopwatch = Node(9,"Stopwatch",CGRect(x:30,y:805,width:110,height:50))
        let timers = Node(9,"Timers",CGRect(x:260,y:805,width:110,height:50))
        let bar = Node(22,"",CGRect(x:0,y:800,width:400,height:60),[stopwatch,timers])
        let start = Node(9,"Start",CGRect(x:260,y:430,width:90,height:90))
        let root = Node(2,"",CGRect(x:0,y:0,width:400,height:880),[bar,start])
        stopwatch.selected = true
        func authorize(_ move:String) async throws {
            let raw = InteractionPage(root,inputs)
            let page = AgentPage(app:clock.name,snapshot:raw)!
            guard case .navigate(let index) = try await planner.decide(page,using:Script(move:move))
            else { fatalError("Planner rejected " + move) }
            var text:NSString?
            let key = CheckedInteraction(raw,InteractionPage(root,inputs),index,inputs,[],&text)
            precondition(key != nil && text == nil, "Dispatch rejected " + move)
            print("Verified proposal · " + move + " · " + page.rows[index].text)
        }
        try await authorize("tab")
        stopwatch.selected = false
        timers.selected = true
        let wheels = ["Hours","Minutes","Seconds"].enumerated().map { i,label in
            let wheel = Node(39,label,CGRect(x:15+i*120,y:130,width:120,height:216))
            wheel.value = "0"
            return wheel
        }
        root.children += wheels
        wheels[1].value = "5"
        try await authorize("adjust")
        wheels[1].value = "10"
        try await authorize("startTimer")
        let time = Node(48,"",CGRect(x:40,y:110,width:180,height:80))
        root.children = [bar,time,Node(9,"Pause",start.frame)]
        func reading(_ value:String) -> ClockCountdown {
            time.value = value
            let page = AgentPage(app:clock.name,snapshot:InteractionPage(root,inputs))!
            return ClockCountdown(page)!
        }
        let first = reading("09:59")
        let second = reading("09:57")
        precondition(second.verifies(timer,after:first,firstElapsed:1,elapsed:2.7))
        precondition(!first.verifies(timer,after:first,firstElapsed:1,elapsed:2.7))
        precondition(!reading("04:57").verifies(timer,after:first,firstElapsed:1,elapsed:2.7))
        print("Verified simulated countdown · 09:59 → 09:57. No device input or model calls.")
    }
}
