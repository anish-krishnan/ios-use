import Foundation

@main enum QwenCheck {
    static func main() async throws {
        let engine = QwenRunner(file:URL(fileURLWithPath:CommandLine.arguments[1]))
        for input in ["Open Clock","Find coffee in Seattle","Compare Uber and Lyft from Ferry Building to City Hall"] {
            let job = try await DevicePlanner(engine:engine).plan(input,allowed:Set(PhoneApp.allCases))
            print(job.preview)
        }
        let choice = try await NavigationPlan(goal:"Where is my package?",missing:"Delivery time",options:[NextOption("Tracking",.inspect),NextOption("Reviews",.inspect)]).next(using:engine)
        print(choice?.label ?? "stop")
        let page = Observation(app:.clock,rows:["Start","Remaining time 3 minutes","Help"].map { ScreenNode(role:"text",text:$0,frame:.zero,enabled:true) })
        print(try await ScreenReader(engine:engine).answer("How much time remains?",from:page))
        await engine.unload()
    }
}
