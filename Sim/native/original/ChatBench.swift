// Uses the live planner and verifier but never constructs an app driver.
import Foundation

private struct Trial: Codable {
    let name:String
    let passed:Bool
    let ms:Int
    let error:Bool
}

@main enum ChatBench {
    static func main() async throws {
        guard CommandLine.arguments.count == 2, let family=QwenFile(rawValue:CommandLine.arguments[1]) else {
            print("Pass vl or q35")
            exit(2)
        }
        let url=FileManager.default.homeDirectoryForCurrentUser.appending(path:".ollama/models/blobs/sha256-"+family.digest)
        let engine=QwenRunner(file:url,weights:family)
        let planner=DevicePlanner(engine:engine)
        let apps=Set(PhoneApp.allCases)
        let reader=ScreenReader(engine:engine)
        let start=ProcessInfo.processInfo.systemUptime
        try await engine.prepare()
        let load=Int((ProcessInfo.processInfo.systemUptime-start)*1000)
        var results=[Trial]()
        func test(_ name:String, _ check:() async throws -> Bool) async {
            let t=ProcessInfo.processInfo.systemUptime
            let passed,failed:Bool
            do { passed=try await check(); failed=false }
            catch { passed=false; failed=true }
            let ms=Int((ProcessInfo.processInfo.systemUptime-t)*1000)
            results.append(Trial(name:name,passed:passed,ms:ms,error:failed))
            print(family.rawValue,name,passed,ms)
            fflush(stdout)
        }
        let city=RouteInput(pickup:"Ferry Building, San Francisco",dropoff:"San Francisco City Hall")
        let airport=RouteInput(pickup:"Ferry Building, San Francisco",dropoff:"SFO")
        let requests:[(String,String,Job)]=[
            ("clock","Which tabs are visible in Clock?",.inspect([.clock])),
            ("multiple","Show me Weather and Clock",.inspect([.weather,.clock])),
            ("city","Compare Uber, Lyft and Waymo from Ferry Building, San Francisco to San Francisco City Hall",.compare(city,[.uber,.lyft,.waymo])),
            ("airport","Which is cheapest on Waymo, Lyft and Uber from Ferry Building, San Francisco to SFO?",.compare(airport,[.uber,.lyft,.waymo])),
            ("transit","How long by transit from Ferry Building, San Francisco to SFO?",.travel(airport,.transit)),
            ("maps","Find a bookstore near Union Square",.places("bookstore near Union Square",open:false))
        ]
        for (name,request,expected) in requests {
            await test(name) { try await planner.plan(request,allowed:apps)==expected }
        }
        await test("optional") {
            let plan=NavigationPlan(goal:"Compare trip prices",missing:"Price for this route",options:[NextOption("Skip optional airline details",.omitOptional),NextOption("Request ride",.commit)])
            return try await plan.next(using:engine)?.effect == .omitOptional
        }
        await test("tracking") {
            let plan=NavigationPlan(goal:"Where is my package?",missing:"Delivery time",options:[NextOption("Tracking",.inspect),NextOption("Reviews",.inspect)])
            return try await plan.next(using:engine)?.label == "Tracking"
        }
        await test("unrelated") {
            let plan=NavigationPlan(goal:"What time does the museum open?",missing:"Opening time",options:[NextOption("Parking rates",.inspect)])
            return try await plan.next(using:engine) == nil
        }
        func page(_ labels:[String]) -> Observation {
            Observation(app:.clock,rows:labels.enumerated().map { index,label in
                ScreenNode(role:"text",text:label,frame:CGRect(x:15,y:100+index*50,width:300,height:40),enabled:true)
            })
        }
        await test("timer") {
            let answer=try await reader.answer("How much time remains?",from:page(["Start","Remaining time 3 minutes","Help"]))
            return answer==["Remaining time 3 minutes"]
        }
        await test("wrong subject") {
            let answer=try await reader.answer("What time is it in Lisbon?",from:page(["Los Angeles 11:45","Lisbon 19:45","Lima 14:45"]))
            return answer==["Lisbon 19:45"]
        }
        await test("no evidence") {
            let answer=try await reader.answer("What time is it in Kyoto?",from:page(["Oslo 13:30","Riga 14:30","Add city"]))
            return answer.isEmpty
        }
        await engine.unload()
        struct Report:Codable {
            let model,digest:String
            let verificationAndLoadMs:Int
            let cases:[Trial]
        }
        let report=Report(model:family.title,digest:family.digest,verificationAndLoadMs:load,cases:results)
        let encoder=JSONEncoder()
        encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
        try encoder.encode(report).write(to:URL(fileURLWithPath:"Sim/native/"+family.rawValue+".json"),options:.atomic)
        print("Completed",results.filter(\.passed).count,"of",results.count)
    }
}
