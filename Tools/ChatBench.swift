// Uses the live planner and verifier but never constructs an app driver.
#if os(macOS) || DEBUG
import Foundation

struct ChatBenchTrial: Codable {
    let name:String
    let passed:Bool
    let ms:Int
    let error:Bool
}

#if os(macOS)
@main
#endif
enum ChatBench {
    #if os(macOS)
    static func main() async throws {
        guard CommandLine.arguments.count == 2, let family=QwenFile(rawValue:CommandLine.arguments[1]) else {
            print("Pass vl or q35")
            exit(2)
        }
        let url=FileManager.default.homeDirectoryForCurrentUser.appending(path:".ollama/models/blobs/sha256-"+family.digest)
        let engine=QwenRunner(file:url,weights:family)
        let report = try await run(engine)
        try report.save(to:URL(fileURLWithPath:"Sim/native/"+family.rawValue+".json"))
        print("Completed",report.hits,"of",report.cases.count)
    }
    #endif

    struct Report:Codable {
        let model,digest:String
        let verificationAndLoadMs:Int
        let cases:[ChatBenchTrial]
        var hits:Int { cases.filter(\.passed).count }
        func save(to url:URL) throws {
            let encoder=JSONEncoder()
            encoder.outputFormatting=[.prettyPrinted,.sortedKeys]
            try encoder.encode(self).write(to:url,options:.atomic)
        }
    }

    static func run(_ engine: QwenRunner, onProgress: (@Sendable (Int) async -> Void)? = nil) async throws -> Report {
        let family=engine.weights
        let planner=DevicePlanner(engine:engine)
        let apps=Set(PhoneApp.allCases)
        let reader=ScreenReader(engine:engine)
        let start=ProcessInfo.processInfo.systemUptime
        try await engine.prepare()
        let load=Int((ProcessInfo.processInfo.systemUptime-start)*1000)
        var results=[ChatBenchTrial]()
        func test(_ name:String, _ check:() async throws -> Bool) async {
            guard !Task.isCancelled else { return }
            await onProgress?(results.count+1)
            let t=ProcessInfo.processInfo.systemUptime
            let passed,failed:Bool
            do { passed=try await check(); failed=false }
            catch { passed=false; failed=true }
            let ms=Int((ProcessInfo.processInfo.systemUptime-t)*1000)
            results.append(ChatBenchTrial(name:name,passed:passed,ms:ms,error:failed))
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
        // Additional subject and attribute tests, shared across devices.
        let extra:[(String,String,[String],[String])] = [
            ("missing venue","When does Cedar Gallery close?",["Pine Gallery closes at 17:00","Cedar Cafe closes at 21:00","More venues"],[]),
            ("venue","When does Cedar Gallery close?",["Cedar Cafe closes at 21:00","Cedar Gallery closes at 18:00","More venues"],["Cedar Gallery closes at 18:00"]),
            ("missing attribute","What is the weight of the Maple desk?",["Maple desk width 120 cm","Birch desk weight 18 kg"],[]),
            ("attribute","What is the weight of the Maple desk?",["Birch desk weight 18 kg","Maple desk weight 21 kg"],["Maple desk weight 21 kg"]),
            ("missing number","Which gate is flight RS 718 using?",["RS 781 gate 3","RS 817 gate 2","Departures"],[]),
            ("number","Which gate is flight RS 718 using?",["RS 718 gate 4","RS 781 gate 3","Departures"],["RS 718 gate 4"])
        ]
        for (name,question,labels,expected) in extra {
            await test(name) { try await reader.answer(question,from:page(labels),source:"Information board")==expected }
        }
        await engine.unload()
        try Task.checkCancellation()
        return Report(model:family.title,digest:family.digest,verificationAndLoadMs:load,cases:results)
    }
}
#endif
