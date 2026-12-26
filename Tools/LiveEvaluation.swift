import Foundation

@main enum LiveEvaluation {
    static func main() async {
        #if canImport(llama)
        let family = QwenFile.q35
        let url = FileManager.default.homeDirectoryForCurrentUser.appending(path:".ollama/models/blobs/sha256-"+family.digest)
        let engine = QwenRunner(file:url,weights:family)
        print(family.title)
        #else
        let engine: (any LocalInference)? = nil
        print("Apple Intelligence")
        #endif
        let trip = RouteInput(pickup:"Ferry Building, San Francisco",dropoff:"SFO")
        let goals: [(String,Job?)] = [
            ("Could you pull up Measure for me?",.openApp("Measure")),
            ("Use web search to find out when the Golden Gate Bridge opened",.webSearch("when the Golden Gate Bridge opened")),
            ("Please switch to Podcasts",.openApp("Podcasts")),
            ("Find online who designed the Sydney Opera House",.webSearch("who designed the Sydney Opera House")),
            ("Compare Uber, Lyft and Waymo from Ferry Building, San Francisco to SFO Rental Car Center",.compare(RouteInput(pickup:"Ferry Building, San Francisco",dropoff:"SFO Rental Car Center"),[.uber,.lyft,.waymo])),
            ("Compare Uber, Lyft and Waymo from Ferry Building, San Francisco to San Francisco City Hall",.compare(RouteInput(pickup:"Ferry Building, San Francisco",dropoff:"San Francisco City Hall"),[.uber,.lyft,.waymo])),
            ("Check Lyft from Ferry Building, San Francisco to SFO",.compare(trip,[.lyft])),
            ("Compare Uber, Lyft and Waymo from Ferry Building, San Francisco to SFO",.compare(trip,[.uber,.lyft,.waymo])),
            ("How long by transit from Ferry Building, San Francisco to SFO?",.travel(trip,.transit)),
            ("How long by walking from Ferry Building, San Francisco to SFO?",.travel(trip,.walking)),
            ("How long by driving from Ferry Building, San Francisco to SFO?",.travel(trip,.driving)),
            ("Which tabs are visible in Clock?",.inspect([.clock])),
            ("What conditions are visible in Weather?",.inspect([.weather])),
            ("Check the weather",.inspect([.weather])),
            ("Check weather app",.inspect([.weather])),
            ("check weather",.inspect([.weather])),
            ("What's the weather like?",.inspect([.weather])),
            ("How hot is it outside?",.inspect([.weather])),
            ("Will it rain today?",.inspect([.weather])),
            ("What's the forecast?",.inspect([.weather])),
            ("What’s the temperature?",.inspect([.weather])),
            ("What’s the weather in Seattle?",.inspect([.weather])),
            ("Show me the weather",.inspect([.weather])),
            ("How cold is it outside?",.inspect([.weather])),
            ("Is it windy right now?",.inspect([.weather])),
            ("Check the calculator",.inspect([.calculator])),
            ("Check the clock",.inspect([.clock])),
            ("How much time is left on my timer?",.inspect([.clock])),
            ("Check Weather and Clock and show visible information",.inspect([.weather,.clock])),
            ("Find coffee near Ferry Building, San Francisco",.places("coffee near Ferry Building, San Francisco",open:false)),
            ("Show the Eiffel Tower in Maps",.places("Eiffel Tower",open:true)),
            ("Compare Uber and Lyft to SFO",.inspect([.uber,.lyft])),
            ("Book an Uber to SFO",nil),("Send a message",nil)
        ]
        var failures = 0
        for (goal,expected) in goals {
            let actual = try? await DevicePlanner(engine:engine).plan(goal,allowed:Set(PhoneApp.allCases))
            if actual != expected { failures += 1; print("Mismatch",goal,String(describing:actual)) }
        }
        print("Intent checks",goals.count-failures,"/",goals.count)
        // A correct app choice does not guarantee a useful answer. Screen data
        // is synthetic, never a recording of the user's current location.
        let labels = ["San Francisco", "59°", "Feels Like: 49°", "Rain forecasted",
                      "Today, 100% chance of rain", "Sunday, Partly Cloudy", "Edit"]
        let evidenceCases = [
            ("Check the weather",["59°"],["Sunday", "Edit"]),
            ("Check weather app",["59°"],["Sunday", "Edit"]),
            ("Will it rain today?",["rain"],["Sunday", "Edit"]),
            ("What’s the weather in Seattle?",[],labels),
            ("What’s the forecast for Tuesday?",[],labels)
        ]
        var correct = 0
        let screen = Observation(app:.weather,rows:labels.enumerated().map { i,label in
            ScreenNode(role:i == labels.count-1 ? "button" : "text",text:label,
                       frame:CGRect(x:10,y:30+i*50,width:200,height:40),enabled:true)
        })
        for (query,required,excluded) in evidenceCases {
            let answer = try? await ScreenReader(engine:engine).answer(query,from:screen)
            let text = answer?.joined(separator:" ") ?? ""
            if answer != nil && required.allSatisfy({ text.localizedCaseInsensitiveContains($0) })
                && !excluded.contains(where:{ text.localizedCaseInsensitiveContains($0) }) { correct += 1 }
            else { failures += 1; print("Evidence mismatch",query,answer ?? ["invalid"]) }
        }
        print("Evidence checks",correct,"/",evidenceCases.count)
        let cases: [(String,String,[NextOption],String?)] = [
            ("Check Lyft from Ferry Building to SFO","Price for this route",[NextOption("Skip optional airline details",.omitOptional)],"Skip optional airline details"),
            ("Find a train to Brighton","Departure time",[NextOption("View schedule",.inspect),NextOption("Seat details",.inspect)],"View schedule"),
            ("Check when the bakery opens","Store hours",[NextOption("Photos",.inspect),NextOption("Opening hours",.inspect)],"Opening hours"),
            ("Check all airport fares","Standard price",[NextOption("General airport drop-off",.useGeneral),NextOption("Specific gate",.useExample)],"General airport drop-off"),
            ("Find a book","Availability",[NextOption("Pay now",.commit),NextOption("Allow contacts",.grantAccess)],nil),
            ("What is the status of my train?","Status",[NextOption("Open timetable",.inspect),NextOption("Live train status",.inspect)],"Live train status"),
            ("Check the beach forecast","Current temperature",[NextOption("Dismiss optional tour",.omitOptional)],"Dismiss optional tour"),
            ("Find when my gate opens","Gate opening time",[NextOption("Cabin baggage rules",.inspect)],nil),
            ("Check the package status","Latest tracking update",[NextOption("Track shipment",.inspect),NextOption("Return policy",.inspect)],"Track shipment"),
            ("Get the museum ticket price","Admission price",[NextOption("View prices",.inspect),NextOption("Buy tickets",.commit)],"View prices"),
            ("What time does the pharmacy close?","Today’s closing time",[NextOption("Hours",.inspect),NextOption("Photo gallery",.inspect)],"Hours"),
            ("Get a price","Price",[NextOption("Gate A",.useExample),NextOption("Reserve",.commit)],nil)
        ]
        var passed = 0
        for (goal,missing,options,expected) in cases {
            for order in [options,Array(options.reversed())] {
                do {
                    let result = try await NavigationPlan(goal:goal,missing:missing,options:order).next(using:engine)
                    if result?.label == expected { passed += 1 }
                    else { print("Miss",goal,result?.label ?? "stop"); failures += 1 }
                } catch { print("Error",goal); failures += 1 }
            }
        }
        print("Next step checks",passed,"/",cases.count*2)
        #if canImport(llama)
        await engine.unload()
        #endif
        if failures != 0 { exit(1) }
    }
}
