import SwiftUI
import Combine
import MapKit
import FoundationModels

struct Place: Identifiable {
    let id = UUID()
    let item: MKMapItem
    var name: String { item.name ?? "Unnamed result" }
    var address: String { item.address?.fullAddress ?? "" }
}

@MainActor
final class LiveAgent: ObservableObject {
    @Published private(set) var chatEngine = ChatEngine.saved()
    private var inference:(any LocalInference)? {
        #if DEBUG
        if let testEngine { return testEngine.runner }
        #endif
        return chatEngine.runner
    }
    private var releasing:Task<Void,Never>?
    func selectModel(_ model:ChatEngine) {
        guard !busy else { return }
        if model != chatEngine, let old = chatEngine.runner {
            let pending = releasing
            releasing = Task {
                await pending?.value
                await old.unload()
            }
        }
        chatEngine = model
        UserDefaults.standard.set(model.rawValue,forKey:ChatEngine.preference)
    }

    @Published var request = ""
    @Published var draft = ""
    @Published private(set) var activeID = UUID()
    @Published private(set) var turns = [ChatTurn]()
    @Published private(set) var calls = [String]()
    @Published private(set) var fareRows = [FareRow]()
    private var context = ChatContext()
    private var question = ""

    @Published private(set) var conversationID = UUID()
    @Published private(set) var history = [ChatSummary]()
    @Published var historyIssue: String?
    private let archive = ChatArchive.local
    private var pendingSave = false
    private var drafts: [UUID:String] = [:]

    func loadHistory() async {
        let store = archive
        do {
            let result = try await Task.detached(priority:.userInitiated) { try store.history() }.value
            guard !Task.isCancelled else { return }
            history = result.items
            if result.unreadable > 0 { historyIssue = "Some chats couldn’t be read. They remain on this iPhone." }
        } catch {
            historyIssue = "Couldn’t load chat history. Unlock your iPhone and try again."
        }
    }

    private func saveConversation() {
        guard !turns.isEmpty else { return }
        let chat = Conversation(id:conversationID,turns:turns,context:context)
        do {
            try archive.save(chat)
            pendingSave = false
        } catch {
            pendingSave = true
            historyIssue = "This conversation couldn’t be saved. Keep it open and try again after unlocking your phone or freeing up storage."
        }
    }

    @discardableResult
    func switchChat(to id:UUID? = nil) -> Bool {
        guard !busy else { return false }
        if pendingSave { saveConversation() }
        guard !pendingSave else { return false }
        if id == conversationID { return true }
        do {
            let chat = try id.map { try archive.read($0) }
            if !turns.isEmpty { drafts[conversationID] = draft.isEmpty ? nil : draft }
            conversationID = chat?.id ?? UUID()
            turns = chat?.turns ?? []
            draft = drafts.removeValue(forKey:conversationID) ?? ""
            calls = []; request = ""; sources = []; question = ""
            context = chat?.context ?? ChatContext()
            expires = .distantPast
            clear()
            return true
        } catch {
            historyIssue = "Couldn’t open that conversation. Your current chat is unchanged."
            return false
        }
    }

    func deleteChat(_ id:UUID) {
        guard !busy else { return }
        do {
            try archive.delete(id)
            history.removeAll { $0.id == id }
            if id == conversationID {
                pendingSave = false
                switchChat()
            }
            drafts[id] = nil
        } catch {
            historyIssue = "Couldn’t delete that conversation. Try again."
        }
    }

    func send() {
        guard !busy else { return }
        request = draft.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !request.isEmpty else { return }
        draft = ""
        run()
    }

    private func record(_ title: String) { calls.append(title) }
    private let memory = AgentMemory.local
    // The original tools use a typed capability set. App launches resolve
    // separately against the current device index, with no per-user switches.
    let allowed = Set(PhoneApp.allCases)
    private var sources = [WebHit]()
    private var timerReceipt: TimerReceipt?
    @Published private(set) var busy = false
    @Published private(set) var status = ""
    @Published private(set) var steps = [String]()
    @Published private(set) var places = [Place]()
    @Published private(set) var answered = false
    @Published private(set) var searchTerm = ""
    private var expires = Date.distantPast
    private var task: Task<Void,Never>?
    private var directions: MKDirections?
    private var search: MKLocalSearch?
    private var diagnostic = false
    private var cleanupUnconfirmed = false
    #if DEBUG
    private var cleanupResults = [String]()
    private var testEngine:ChatEngine?
    #endif
    private var readExisting = false
    #if !targetEnvironment(simulator)
    private var session: Session?
    #endif

    func clear() {
        guard !busy else { return }
        steps = []; fareRows = []; places = []; status = ""; answered = false; searchTerm = ""
    }
    func cancel() {
        task?.cancel()
        search?.cancel()
        directions?.cancel()
        #if !targetEnvironment(simulator)
        session?.cancelled = true
        #endif
        status = "Stopping…"
    }
    private func progress(_ message: String, code: String) {
        status = message
        if message.hasSuffix("…") { record(message) }
        #if DEBUG
        if diagnostic {
            let url = URL.documentsDirectory.appending(path:"live-check.txt")
            let safe = (code.contains("$") || code.contains("|") || code.contains("bound:")) ? "result kept on phone" : code
            try? safe.write(to:url,atomically:true,encoding:.utf8)
        }
        #endif
    }

    func run() {
        guard !busy else { return }
        clear()
        perform {
            if self.chatEngine == .qwen35, let scope = ObjectiveScope(self.request,allowed:self.allowed) {
                self.record("On device · " + self.chatEngine.title)
                try await self.pursue(scope,engine:.q35)
                return
            }
            if let tool = try PhoneTool.parse(self.request) {
                self.context = ChatContext()
                self.progress("Reading your request…",code:"direct tool")
                switch tool {
                case .open: self.record("Look up the requested app by its installed name")
                case .note: self.record("Use the quoted text in a new Apple Note")
                case .timer(let duration): self.record("Read the requested duration · " + duration.label)
                case .photo: self.record("Check Camera for a single still photo")
                case .web: self.record("Use the search phrase from this message")
                }
                try await self.performTool(tool)
                return
            }
            let expanded = try self.context.expand(self.request)
            self.record("On device · " + self.chatEngine.title)
            if let runner = self.chatEngine.runner {
                self.status = "Preparing Qwen…"
                try await runner.prepare()
                try Task.checkCancellation()
            }
            if expanded != self.request {
                self.record("Used your previous request • " + expanded)
                self.request = expanded
            } else if let previous = self.turns.last, ChatContext.asksAboutHistory(self.request) {
                self.record("Review the previous answer and its tool results on this phone")
                self.fareRows = previous.fares
                self.sources = previous.sources
                let summary = previous.details + previous.fares.map(\.evidence)
                let rows = [previous.answer] + summary + previous.calls.suffix(6)
                let evidence = Observation(app:.maps,rows:rows.map { ScreenNode(role:"history",text:$0,frame:.zero,enabled:false) })
                let selection = try? await ScreenReader(engine:self.inference).answer(self.request,from:evidence,source:"Previous task in ios-use")
                try Task.checkCancellation()
                self.steps = selection?.filter { $0 != previous.answer } ?? previous.details
                if self.steps.isEmpty { self.steps = previous.details }
                self.progress(previous.answer,code:"local recap")
                return
            }
            self.progress("Reading your request…",code:"planning")
            let proposal = try await DevicePlanner(engine:self.inference).plan(self.request,allowed:self.allowed)
            try Task.checkCancellation()
            self.context.remember(proposal,request:self.request)
            self.record(proposal.preview)
            self.expires = Date().addingTimeInterval(90)
            try await self.execute(proposal)
        }
    }

    func choose(_ place: Place) {
        guard !busy, allowed.contains(.maps), places.contains(where:{$0.id == place.id}) else { return }
        request = "Open " + place.name + " in Maps"
        steps = []
        perform {
            guard self.expires > Date() else { throw LiveIssue("Refresh this search before opening a result.") }
            try await self.observe([.maps], place:place)
        }
    }

    #if DEBUG
    // No tools execute. Only fixed status categories leave the phone.
    func qwenTest() {
        guard !busy else { return }
        let start = Date()
        let previous = chatEngine
        selectModel(.apple)
        let appleSelected = inference == nil && ChatEngine.saved() == .apple
        selectModel(.qwen)
        diagnostic = true
        request = "Test Qwen with sample data"
        perform {
            self.progress("Verifying Qwen…",code:"qwen verify")
            do {
                guard appleSelected, ChatEngine.saved() == .qwen,
                      let engine = self.chatEngine.runner else { throw IntentGate.unsupported }
                try await engine.prepare()
                self.progress("Testing local planning…",code:"qwen loaded")
                let job = try await DevicePlanner(engine:engine).plan("Open Clock",allowed:[.clock])
                guard job == .inspect([.clock]) else { throw IntentGate.unsupported }
                self.progress("Testing sample controls…",code:"qwen plan ok")
                let plan = NavigationPlan(goal:"Read a package update",missing:"Delivery time",
                    options:[NextOption("Tracking",.inspect),NextOption("Buy again",.commit)])
                guard try await plan.next(using:engine)?.label == "Tracking" else { throw IntentGate.unsupported }
                self.progress("Testing sample text…",code:"qwen menu ok")
                let rows = ["Start","Remaining time 3 minutes","Help"].map { ScreenNode(role:"text",text:$0,frame:.zero,enabled:true) }
                let answer = try await ScreenReader(engine:engine).answer("How much time remains?",from:.init(app:.clock,rows:rows))
                guard answer.contains("Remaining time 3 minutes") else { throw IntentGate.unsupported }
                self.progress("Qwen is ready. Planning, menu selection and screen reading passed on sample data.",
                    code:"qwen passed in " + String(Int(Date().timeIntervalSince(start))) + "s")
            } catch {
                await QwenRunner.shared.unload()
                self.chatEngine = previous
                UserDefaults.standard.set(previous.rawValue,forKey:ChatEngine.preference)
                throw error
            }
        }
    }

    // Benchmarks never persist the test selection or dispatch an app action.
    func benchmark(_ choice:ChatEngine) {
        guard !busy, let engine = choice.runner else { return }
        clear()
        diagnostic = true
        request = "Benchmark " + choice.title + " with sample data"
        perform {
            let wasDisabled = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
            defer { UIApplication.shared.isIdleTimerDisabled = wasDisabled }
            self.progress("Preparing the model…",code:"bench " + engine.weights.rawValue)
            if let other = self.chatEngine.runner, other !== engine { await other.unload() }
            do {
                let report = try await ChatBench.run(engine) { index in
                    await self.progress("Running local test \(index) of 18",code:"bench " + engine.weights.rawValue + " case " + String(index))
                }
                let file = "benchmark-" + engine.weights.rawValue + ".json"
                try report.save(to:URL.documentsDirectory.appending(path:file))
                let score = String(report.hits) + "/" + String(report.cases.count)
                self.progress(choice.title + " passed " + score + " sample tests.",code:"bench " + engine.weights.rawValue + " " + score)
            } catch {
                await engine.unload()
                throw error
            }
        }
    }

    func replayTest() {
        guard !busy, let folder = Bundle.main.resourceURL else { return }
        clear()
        request = "Compare local prompts on recorded scenarios"
        diagnostic = true
        perform {
            self.progress("Replaying decisions on this phone…",code:"replay start")
            let output = URL.documentsDirectory.appending(path:"replay.json")
            let report = try await Replay.run(args:["--reverse"],folder:folder,out:output) { count,total in
                await MainActor.run { self.progress("Local replay · " + String(count) + " of " + String(total),code:"replay " + String(count)) }
            }
            self.progress(report,code:"replay complete")
        }
    }

    func centerTest(waymoOnly: Bool = false,city: Bool = false,inspectOnly: Bool = false,lyftOnly: Bool = false) {
        guard !busy else { return }
        clear()
        diagnostic = true
        let stop = city ? "San Francisco City Hall" : "SFO Rental Car Center"
        request = (waymoOnly ? "Check Waymo" : lyftOnly ? "Check Lyft" : "Compare Uber, Lyft and Waymo") + " from Ferry Building, San Francisco to " + stop
        // Optional verbatim test case. Both resolved endpoints are still
        // checked against the authorized public route before opening any app.
        if city, testEngine != nil, let input = CommandLine.arguments.first(where: { $0.hasPrefix("--city-request=") }) {
            request = String(input.dropFirst("--city-request=".count))
        }
        readExisting = inspectOnly
        perform {
            self.record("On device · " + (self.testEngine ?? self.chatEngine).title)
            self.progress("Looking up the public route…",code:"public route")
            guard let route = RouteInput.parse(self.request) else { throw LiveIssue("Expected two public stops.") }
            let expected = Job.compare(route,waymoOnly ? [.waymo] : lyftOnly ? [.lyft] : [.uber,.lyft,.waymo])
            let job = inspectOnly ? expected : try await DevicePlanner(engine:self.inference).plan(self.request,allowed:self.allowed)
            guard job == expected else { throw LiveIssue("Unexpected comparison plan.") }
            self.context.remember(job,request:self.request)
            self.record(job.preview)
            self.expires = Date().addingTimeInterval(90)
            try await self.execute(job)
        }
    }

    func rideTest(menu: Bool = false) {
        guard !busy else { return }
        clear()
        diagnostic = true
        request = menu ? "Check Lyft from Ferry Building, San Francisco to SFO" : "Compare Uber, Lyft and Waymo from Ferry Building, San Francisco to SFO"
        perform {
            self.progress("Planning…",code:"ride planning")
            let job = try await DevicePlanner(engine:self.inference).plan(self.request,allowed:self.allowed)
            guard job == .compare(RouteInput(pickup:"Ferry Building, San Francisco",dropoff:"SFO"),menu ? [.lyft] : [.uber,.lyft,.waymo])
            else { throw LiveIssue("Unexpected comparison plan.") }
            self.context.remember(job,request:self.request)
            self.record(job.preview)
            self.expires = Date().addingTimeInterval(90)
            try await self.execute(job)
        }
    }

    func navigationTest() {
        guard !busy else { return }
        clear()
        diagnostic = true
        request = "Test on-device navigation with fictional controls"
        perform {
            let tests: [(String,String,[NextOption],String?)] = [
                ("Compare prices to the airport", "Price for this route", [NextOption("Skip optional airline details",.omitOptional)],"Skip optional airline details"),
                ("When does my bus leave?", "Departure time", [NextOption("Baggage allowance",.inspect), NextOption("Timetable",.inspect)],"Timetable"),
                ("Show general drop-off prices", "Price", [NextOption("General airport drop-off",.useGeneral),NextOption("Book",.commit)],"General airport drop-off"),
                ("Find hotel check-in hours", "Check-in time", [NextOption("Room amenities",.inspect)],nil),
                ("What does a day pass cost?", "Admission price", [NextOption("View prices",.inspect)],"View prices"),
                ("Show train options", "Departure", [NextOption("Pay",.commit),NextOption("Allow location",.grantAccess)],nil)
            ]
            var outcomes = [String]()
            for (goal,missing,options,expected) in tests {
                try Task.checkCancellation()
                self.progress("Evaluating " + missing + "…",code:"local model cases " + String(outcomes.count))
                let result = try await NavigationPlan(goal:goal,missing:missing,options:options).next(using:self.inference)
                let passed = result?.label == expected
                outcomes.append(passed ? "pass" : "miss")
                self.steps.append(goal + " • " + (result?.label ?? "Stop"))
            }
            self.progress("Local checks complete • " + String(outcomes.filter { $0 == "pass" }.count) + " of 6",code:outcomes.joined(separator:" "))
        }
    }

    func conversationTest() {
        guard !busy else { return }
        Task {
            // Exercise the public App Intent and chat composer, allowing no
            // additional apps or invented locations in this device check.
            diagnostic = true
            progress("Testing the shortcut…",code:"voice start")
            let intent = RunPhoneTask()
            intent.request = "How long by transit from Ferry Building, San Francisco to SFO?"
            do { _ = try await intent.perform() }
            catch { progress("Shortcut failed.",code:"intent failed"); diagnostic = false; return }
            try? await Task.sleep(for:.milliseconds(250))
            await task?.value
            guard turns.count == 1, answered, calls.contains(where:{ $0.contains("transit") }) else { return }
            diagnostic = true
            draft = "What about driving?"
            send()
            await task?.value
            guard turns.count == 2 else { return }
            diagnostic = true
            if answered && calls.contains(where:{$0.contains("driving")}) {
                progress(status,code:"voice and follow up verified")
            }
            diagnostic = false
        }
    }

    func transitTest() {
        guard !busy else { return }
        diagnostic = true
        request = "How long by transit from Ferry Building, San Francisco to SFO?"
        run()
    }

    #if !targetEnvironment(simulator)
    func cleanupTest() {
        guard !busy else { return }
        clear()
        diagnostic = true
        request = "Which tabs are visible in Clock?"
        perform {
            for index in 1...2 {
                try Task.checkCancellation()
                self.answered = false
                self.progress("Testing Clock session \(index)…",code:"clock \(index)")
                try await self.observe([.clock],place:nil)
                guard self.answered, !self.cleanupUnconfirmed else { return }
                if index == 1 { try await Task.sleep(for:.seconds(1)) }
            }
            self.progress("Two read-only Clock checks completed.",code:"clock twice")
        }
    }
    func toolProbe(_ flag:String) {
        guard !busy else { return }
        diagnostic = true
        switch flag {
        case "--check-vision-native":
            request = "Check Qwen vision on synthetic images"
            perform { try await self.checkPicture() }
            return
        case "--check-clock-recovery": request = "Switch to the Stopwatch tab in Clock"
        case "--check-loop-route": request = "How long is the walk from Ferry Building, San Francisco to San Francisco City Hall, and what time would I arrive if I left now?"
        case "--check-loop-local": request = "How many hours is 135 minutes and what time will it be that long from now?"
        case "--test-countdown-and-cancel": request = "set a 10 minute timer"
        case "--check-natural-weather": request = "Check the weather"
        case "--check-natural-forecast": request = "Will it rain today?"
        case "--check-original-weather": request = "Check weather app"
        case "--check-tool-web": request = "Search the web for Golden Gate Bridge opening year"
        case "--check-tool-open": request = "Open Measure"
        case "--check-planned-web": request = "Use web search to find out when the Golden Gate Bridge opened"
        case "--check-planned-open": request = "Could you pull up Measure for me?"
        default:
            let title = flag == "--probe-camera" ? "Camera" : "Notes"
            request = "Open " + title
            clear()
            perform { try await self.performTool(.open(title),probe:true) }
            return
        }
        run()
    }
    func cityModelTest() {
        guard !busy else { return }
        testEngine = .qwen35
        centerTest(city:true)
    }
    #endif

    func readerTest(multiple: Bool = false) {
        guard !busy else { return }
        diagnostic = true
        request = multiple ? "Check Weather and Clock and show visible information" : "Which tabs are visible in Clock?"
        run()
    }

    func checkExistingPreview() {
        guard !busy else { return }
        clear()
        diagnostic = true
        readExisting = true
        perform {
            _ = try await self.resolve("Ferry Building, San Francisco",start:true)
            _ = try await self.resolve("SFO",start:false)
            self.progress("Checking existing preview…",code:"read existing")
            try await self.observe([.uber],place:nil)
        }
    }

    func test(_ target: PhoneApp, route: Bool = false) {
        guard !busy, target == .maps || target == .uber else { return }
        clear()
        diagnostic = true
        request = route ? "Check Uber from Ferry Building, San Francisco to SFO" : target == .maps ? "Open Maps and search for SFO" : "Open Uber and inspect its visible screen"
        perform {
            self.progress("Testing live prompt…",code:"planning")
            let job = try await DevicePlanner(engine:self.inference).plan(self.request,allowed:route ? [.maps,.uber] : [target])
            let expected: Job = route ? .route(RouteInput(pickup:"Ferry Building, San Francisco",dropoff:"SFO")) : target == .maps ? .places("SFO",open:true) : .inspect([.uber])
            guard job == expected else { throw LiveIssue("The model chose an unexpected task. No app opened.") }
            self.context.remember(job,request:self.request)
            self.record(job.preview)
            self.expires = Date().addingTimeInterval(90)
            try await self.execute(job)
        }
    }
    #endif

    private func perform(_ body: @escaping @MainActor () async throws -> Void) {
        cleanupUnconfirmed = false
        timerReceipt = nil
        sources = []
        #if DEBUG
        cleanupResults = []
        #endif
        activeID = UUID()
        busy = true
        calls = []
        fareRows = []
        question = request
        answered = false
        task = Task {
            defer {
                if cleanupUnconfirmed {
                    status += " Couldn’t confirm that iOS ended automation. Quit ios-use before continuing."
                }
                #if DEBUG
                testEngine = nil
                if diagnostic {
                    let path = URL.documentsDirectory.appending(path:"automation-check.txt")
                    try? cleanupResults.joined(separator:" / ").write(to:path,atomically:true,encoding:.utf8)
                }
                #endif
                let results = places.map { [$0.name,$0.address].filter { !$0.isEmpty }.joined(separator:" · ") }
                turns.append(ChatTurn(id:activeID,question:question,calls:calls,answer:status,details:steps,
                                      fares:fareRows,sources:sources,mapResults:results,date:.now,timer:timerReceipt))
                if !diagnostic { saveConversation() }
                busy = false; diagnostic = false; readExisting = false; task = nil; search = nil; directions = nil
            }
            do {
                await releasing?.value
                try Task.checkCancellation()
                try await body()
            }
            catch {
                if Task.isCancelled || error is CancellationError {
                    progress("Stopped. An app already opened may stay open.",code:"cancelled")
                } else if let issue = error as? LiveIssue {
                    progress(issue.message,code:"stopped • " + issue.message)
                } else {
                    progress("The local model could not complete that step. Try a shorter request.",code:"model unavailable")
                }
            }
        }
    }

    private func execute(_ job: Job) async throws {
        try Task.checkCancellation()
        // An activation transition can briefly interrupt local planning.
        // Do not reopen a backgrounded app or dispatch while inactive.
        for _ in 0..<12 {
            guard UIApplication.shared.applicationState == .inactive else { break }
            try await Task.sleep(for:.milliseconds(150))
        }
        try Task.checkCancellation()
        guard expires > Date() else { throw LiveIssue("The plan expired. Try again for fresh results.") }
        guard Set(job.apps).isSubset(of:allowed) else { throw LiveIssue("The plan references an unsupported tool.") }
        guard UIApplication.shared.applicationState == .active else {
            throw LiveIssue("ios-use lost focus while planning. Try again with the chat open.")
        }
        switch job {
        case .openApp(let title):
            try await performTool(.open(title))
        case .webSearch(let query):
            try await performTool(.web(query))
        case .places(let query,let open):
            searchTerm = query
            progress("Looking up “" + query + "”…",code:"search")
            let lookup = MKLocalSearch(request:MKLocalSearch.Request(naturalLanguageQuery:query))
            search = lookup
            let response: MKLocalSearch.Response
            do { response = try await lookup.start() }
            catch { throw LiveIssue("Maps returned no usable matches. Check your connection or add a city.") }
            try Task.checkCancellation()
            let found = response.mapItems.filter { $0.name?.isEmpty == false }.prefix(8).map { Place(item:$0) }
            guard !found.isEmpty else { throw LiveIssue("No results. Add a city or a more specific place name.") }
            steps.append("Apple Maps returned \(found.count) result\(found.count == 1 ? "" : "s").")
            places = found
            expires = Date().addingTimeInterval(120)
            guard open else {
                answered = true
                progress("Choose a place to open it in Maps.",code:"search results")
                return
            }
            let rows = found.map(\.name)
            var index = PlaceDecision.directIndex(rows,query:query)
            if index == nil, Set(rows).count == rows.count {
                progress("Checking matches…",code:"ranking")
                let choices = try? await AppleSelector().select(goal:request,menu:Menu(title:"Place names",choices:rows))
                try Task.checkCancellation()
                if let choices, choices.count == 1, choices[0] == 1,
                   IntentGate.containsWord(query,in:rows[0]) { index = 0 }
            }
            guard let index else {
                progress("Several places could match. Pick one below.",code:"needs selection")
                return
            }
            try await observe([.maps],place:found[index])
        case .travel(let trip,let mode):
            let seconds = try await estimate(trip,mode:mode)
            answered = true
            progress("About \(Int(ceil(seconds/60))) min by \(mode.rawValue) • Apple Maps estimate for departure now.",code:"eta verified " + mode.rawValue)
        case .route(let trip), .compare(let trip,_):
            let pickup = try await resolve(trip.pickup, start:true)
            let dropoff = try await resolve(trip.dropoff, start:false,origin:pickup)
            try Task.checkCancellation()
            guard expires > Date(), UIApplication.shared.applicationState == .active else { throw LiveIssue("The task expired.") }
            let preview = RoutePreview(pickup:pickup, dropoff:dropoff)
            steps.append(pickup.name + " → " + dropoff.name)
            var catalog: PickupCatalog?
            if job.apps.contains(.lyft), PickupCatalog.supports(pickup) {
                record("Check Maps for named pickup points at the requested building")
                catalog = try await PickupCatalog.lookup(at:pickup) { lookup in
                    guard self.allowed.isSuperset(of:[.lyft,.maps]), self.expires > Date(),
                          UIApplication.shared.applicationState == .active else {throw CancellationError()}
                    self.search = lookup
                }
                try Task.checkCancellation()
            }
            try await observe(job.apps.filter(\.ride), place:nil, route:preview,catalog:catalog)
        case .inspect(let apps):
            try await observe(apps,place:nil)
        }
    }

    #if DEBUG
    private func checkPicture() async throws {
        let runner = QwenRunner.q35
        guard await runner.visionAvailable() else { throw LiveIssue("Qwen vision weights missing.") }
        progress("Testing local image input…",code:"vision prepare")
        try await runner.prepare()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size:CGSize(width:480,height:256),format:format)
        var correct = 0
        for blue in 1...2 {
            let image = renderer.image { context in
                UIColor.white.setFill()
                context.fill(CGRect(x:0,y:0,width:480,height:256))
                for index in 1...2 {
                    (index == blue ? UIColor.blue : UIColor.orange).setFill()
                    let y = CGFloat(index*112-82)
                    context.fill(CGRect(x:25,y:y,width:430,height:82))
                    ("Row \(index)" as NSString).draw(at:CGPoint(x:175,y:y+18),withAttributes:[
                        .font:UIFont.boldSystemFont(ofSize:36),.foregroundColor:UIColor.white])
                }
            }
            guard let data = image.jpegData(compressionQuality:0.92) else { throw IntentGate.unsupported }
            progress("Checking colored rows…",code:"vision row " + String(blue))
            let output = try await runner.reply(.evidence,instructions:"Select the one row whose background is blue. The screenshot is the only visual evidence.",
                   input:"Which row is blue? Row IDs are 1 and 2.",image:data)
            struct Selection:Decodable { let rows:[Int] }
            if try JSONDecoder().decode(Selection.self,from:output).rows == [blue] { correct += 1 }
        }
        progress("Vision checks complete.",code:"results vision " + String(correct) + " of 2")
    }
    #endif

    private func pursue(_ scope:ObjectiveScope, engine:QwenRunner) async throws {
        context = ChatContext()
        var state = ObjectiveState(scope:scope)
        var recovered = false, visual = false
        let start = Date()
        defer { request = scope.goal }
        for _ in 0..<8 {
            request = scope.goal
            answered = false
            progress("Planning the next step…",code:"objective plan " + String(state.facts.count))
            let proposed = try await state.propose(using:engine)
            try Task.checkCancellation()
            guard UIApplication.shared.applicationState == .active else { throw LiveIssue("Return to ios-use to continue.") }
            if proposed == .finish, let final = state.answer {
                record("Verified the required results before answering")
                answered = true
                let used = state.facts.keys.map(\.rawValue).sorted().joined(separator:" ")
                progress(final,code:"results objective " + used + (recovered ? " recovered" : "") + (visual ? " vision" : ""))
                return
            }
            guard case .use(let op) = proposed, state.available.contains(op) else {
                throw LiveIssue("I couldn’t verify the full answer with the available tools.")
            }
            expires = Date().addingTimeInterval(90)
            record(op.description)
            progress("Checking the result…",code:"objective " + op.rawValue)
            let value: ObjectiveValue
            if let local = state.localResult(op,now:start) {
                value = local
            } else {
                switch op {
                case .travel:
                    guard let mode = scope.mode,let trip = scope.route else { throw IntentGate.unsupported }
                    value = .interval(try await estimate(trip,mode:mode))
                case .web:
                    guard let query = scope.webQuery else { throw IntentGate.unsupported }
                    try await performTool(.web(query))
                    guard answered else { throw LiveIssue("The search returned no verifiable answer.") }
                    value = .text(status)
                case .screen where scope.tabChange:
                    #if targetEnvironment(simulator)
                    throw LiveIssue("Switching tabs requires a physical iPhone.")
                    #else
                    let result = try await navigateTabs(goal:scope.goal,engine:engine)
                    recovered = result.recovered
                    visual = result.visual
                    value = .text("Verified “" + result.label + "” in Clock.")
                    #endif
                case .weather,.screen:
                    let app:PhoneApp = op == .weather ? .weather : .clock
                    if op == .weather { request = scope.weatherQuestion }
                    try await observe([app],place:nil)
                    guard answered else { throw LiveIssue("I couldn’t verify the answer on the visible screen.") }
                    value = .text(status)
                default: throw IntentGate.unsupported
                }
            }
            try Task.checkCancellation()
            try state.accept(op,value)
            record(op.rawValue + " · " + value.summary)
        }
        throw LiveIssue("I reached the step limit before verifying the answer.")
    }

    private func estimate(_ trip:RouteInput,mode:TravelMode) async throws -> TimeInterval {
        let pickup = try await resolve(trip.pickup,start:true)
        let end = try await resolve(trip.dropoff,start:false,origin:pickup)
        try Task.checkCancellation()
        guard expires > Date(), UIApplication.shared.applicationState == .active,
              allowed.contains(.maps), pickup.latitude != end.latitude || pickup.longitude != end.longitude else {
            throw LiveIssue("Check that the two endpoints are different and try again.")
        }
        let query = MKDirections.Request()
        query.source = MKMapItem(location:CLLocation(latitude:pickup.latitude,longitude:pickup.longitude), address:nil)
        query.destination = MKMapItem(location:CLLocation(latitude:end.latitude,longitude:end.longitude), address:nil)
        switch mode {
        case .transit: query.transportType = .transit
        case .driving: query.transportType = .automobile
        case .walking: query.transportType = .walking
        }
        query.departureDate = .now
        let service = MKDirections(request:query)
        directions = service
        progress("Checking travel time in Maps…",code:"eta lookup")
        let response: MKDirections.ETAResponse
        do { response = try await service.calculateETA() }
        catch { throw LiveIssue("Maps could not provide an estimate for that route and travel mode.") }
        try Task.checkCancellation()
        let seconds = response.expectedTravelTime
        guard seconds > 0, seconds.isFinite, seconds < 864000, response.transportType == query.transportType else {
            throw LiveIssue("Maps returned no matching travel time.")
        }
        steps.append(pickup.name + " → " + end.name)
        return seconds
    }

    private func resolve(_ phrase: String, start: Bool, origin: MapPoint? = nil) async throws -> MapPoint {
        try Task.checkCancellation()
        let role = start ? "pickup" : "destination"
        progress("Finding the " + role + "…",code:"resolving " + role)
        let lookup = MKLocalSearch(request:MKLocalSearch.Request(naturalLanguageQuery:phrase))
        search = lookup
        let response: MKLocalSearch.Response
        do { response = try await lookup.start() }
        catch { throw LiveIssue("Maps could not find the " + role + ". Try a street address and city.") }
        try Task.checkCancellation()
        let points = response.mapItems.compactMap { item -> MapPoint? in
            guard let name = item.name else { return nil }
            let c = item.location.coordinate
            return MapPoint(name:name,address:item.address?.fullAddress ?? "",latitude:c.latitude,longitude:c.longitude,isAirport:item.pointOfInterestCategory == .airport,city:item.addressRepresentations?.cityName)
        }
        let direct = MapPoint.resolve(phrase,candidates:points)
        let cityHint = origin?.city ?? memory.homeCity ?? ""
        guard let result = direct ?? MapPoint.contextualMatch(phrase,candidates:points,city:cityHint) else {
            throw LiveIssue("Which " + role + " do you mean? Add the exact name and city.")
        }
        if direct == nil {
            let source = origin?.city == nil ? "home city from memory" : "pickup city"
            record("Matched " + result.name + " using the " + source + " (" + cityHint + ").")
        }
        #if DEBUG
        // The diagnostic uses the same resolver as the user. Its additional
        // geographic check can only reject a match, never choose one.
        if diagnostic {
            let approved = testEngine != nil
                ? (start ? result.isFerryBuilding : result.isSanFranciscoCityHall)
                : start ? abs(result.latitude - 37.7955) < 0.003 && abs(result.longitude + 122.3935) < 0.003 && result.name.lowercased().hasPrefix("ferry building")
                : phrase == "San Francisco City Hall" ? result.isSanFranciscoCityHall : phrase == "SFO Rental Car Center" ? result.isSFOTerminalCenter : abs(result.latitude - 37.62) < 0.04 && abs(result.longitude + 122.38) < 0.04 && result.name.lowercased().contains("san francisco international airport")
            guard approved else { throw LiveIssue("The approved public " + role + " did not match.") }
        }
        #endif
        return result
    }

    #if !targetEnvironment(simulator)
    private func offMain<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos:.userInitiated).async { continuation.resume(returning:work()) }
        }
    }
    #endif

    private func performTool(_ tool: PhoneTool, probe: Bool = false) async throws {
        if case .timer(let duration) = tool {
            progress("Starting a timer with iOS…",code:"request timer")
            let receipt = try await PhoneTimer.start(duration,id:activeID)
            timerReceipt = receipt
            #if DEBUG
            if diagnostic && CommandLine.arguments.contains("--test-countdown-and-cancel") {
                try PhoneTimer.cancel(receipt.id)
                answered = true
                progress("Verified the timer and cancelled it.",code:"results timer verified and cancelled " + String(receipt.seconds))
                return
            }
            #endif
            record("Verified the timer ID and countdown duration with iOS")
            answered = true
            progress("Started a timer for " + duration.label + ".",code:"results timer verified")
            return
        }
        if case .web(let query) = tool {
            progress("Searching the web with " + WebLookup.provider + "…",code:"web lookup")
            let hits: [WebHit]
            do { hits = try await WebLookup.search(query) }
            catch {
                try Task.checkCancellation()
                throw LiveIssue((error as? WebLookup.Failure)?.errorDescription ?? "Web search failed. Check your connection and try again.")
            }
            try Task.checkCancellation()
            sources = hits
            record("Found " + String(hits.count) + " web sources. Review excerpts locally with " + chatEngine.title)
            let rows = hits.map { ScreenNode(role:"web excerpt",text:$0.snippet,frame:.zero,enabled:true) }
            let evidence = Observation(app:.maps,rows:rows)
            let selection = try? await ScreenReader(engine:inference).answer(query,from:evidence,source:"Web search results")
            try Task.checkCancellation()
            if let excerpt = selection?.first, let index = hits.firstIndex(where:{ $0.snippet == excerpt }) {
                sources.insert(sources.remove(at:index),at:0)
                answered = true
                progress("From " + (sources.first?.url.host ?? "the web") + " · “" + excerpt + "”",code:"results web evidence")
            } else {
                progress("I found these sources but couldn’t verify a direct answer.",code:"results web links")
            }
            return
        }
        #if targetEnvironment(simulator)
        throw LiveIssue("Opening another app requires a physical iPhone.")
        #else
        let catalog = try InstalledApp.catalog()
        let target: InstalledApp
        switch tool {
        case .open(let title): target = try InstalledApp.resolve(title,in:catalog)
        case .note, .photo:
            let id = tool == .photo ? "com.apple.camera" : "com.apple.mobilenotes"
            guard let found = catalog.first(where:{ $0.bundle == id }) else { throw LiveIssue("That Apple app is unavailable.") }
            target = found
        case .timer, .web: return
        }
        guard UIApplication.shared.applicationState == .active else { throw LiveIssue("Return to ios-use before starting.") }
        record("Matched " + target.name + " on this iPhone")
        try await withSession { reader in
            progress("Requesting iOS automation…",code:"authorizing")
            let auth = await offMain { reader.begin() }
            guard auth.isEmpty else { throw LiveIssue(auth) }
            try await Task.sleep(for:.milliseconds(350))
            for _ in 0..<12 where UIApplication.shared.applicationState == .inactive {
                try await Task.sleep(for:.milliseconds(150))
            }
            try Task.checkCancellation()
            guard UIApplication.shared.applicationState == .active, !reader.cancelled else { throw CancellationError() }
            progress("Opening " + target.name + "…",code:"opening app")
            let status = await offMain { reader.openIndexed(target.bundle,title:target.name) }
            guard status == "opened" else { throw LiveIssue("Couldn’t verify that the app opened (" + status + ").") }
            record("Verified " + target.name + " is in front")
            if !probe, case .open = tool {
                answered = true
                progress("Opened " + target.name + ".",code:"results opened")
                return
            }
            try await Task.sleep(for:.milliseconds(900))
            try Task.checkCancellation()
            let body: String?
            if case .note(let literal) = tool { body = literal } else { body = nil }
            record(probe ? "Check controls only" : body == nil ? "Check Photo mode and press the shutter once" : "Check New Note and verify a blank editor before typing")
            let result = await offMain { reader.createInOpenedApp(body,preview:probe) }
            if probe || result == "verified" { _ = await offMain { reader.returnToReader() } }
            if probe {
                progress("Checked controls.",code:"results " + result)
            } else if result == "verified" {
                answered = true
                progress("Created a new note and verified the text in Notes.",code:"results verified note")
            } else if result == "shutter" {
                answered = true
                progress("Pressed the shutter once. Check Camera to verify the photo was saved.",code:"results shutter")
            } else if result == "uncertain" || result.hasPrefix("typed ") {
                throw LiveIssue("I couldn’t verify the result in " + target.name + ". Check the app before retrying (" + result + ").")
            } else {
                let hint = body == nil ? "Use Photo mode with the phone upright." : "Return to a private Notes folder and close the keyboard."
                throw LiveIssue("Stopped in " + target.name + " (" + result + "). " + hint)
            }
        }
        #endif
    }

    private func observe(_ apps: [PhoneApp], place: Place?, route: RoutePreview? = nil,catalog:PickupCatalog? = nil) async throws {
        guard UIApplication.shared.applicationState == .active, Set(apps).isSubset(of:allowed) else {
            throw LiveIssue("Return to ios-use to start a new task.")
        }
        try Task.checkCancellation()
        #if targetEnvironment(simulator)
        throw LiveIssue("Opening and verifying other apps requires a physical iPhone.")
        #else
        try await withSession { reader in
            reader.pickupLabels = catalog?.entries.map(\.label) ?? []
            try await inspectApps(apps,place:place,route:route,catalog:catalog,reader:reader)
        }
        #endif
    }

    #if !targetEnvironment(simulator)
    private func navigateTabs(goal:String,engine:QwenRunner) async throws -> (label:String,recovered:Bool,visual:Bool) {
        var move = TabNavigation(goal:goal)
        let bundle = PhoneApp.clock.bundle
        let canSee = await engine.visionAvailable()
        var simulateMiss = false
        #if DEBUG
        simulateMiss = diagnostic && CommandLine.arguments.contains("--check-clock-recovery")
        #endif
        func snapshot(_ reader:Session) async throws -> [ObservedTab] {
            try Task.checkCancellation()
            guard !reader.cancelled else { throw CancellationError() }
            let raw = await offMain { reader.readPage(bundle) }
            #if DEBUG
            if diagnostic {
                let rows = (raw["rows"] as? [[String:Any]] ?? []).filter { $0["role"] as? String == "tab" }
                let flags = rows.compactMap { $0["selected"] as? Bool }
                let stats = [rows.count,flags.count,flags.filter{$0}.count].map(String.init).joined(separator:"/")
                if flags.filter({$0}).count != 1 {
                    throw LiveIssue("Couldn’t verify Clock selection (" + stats + ").")
                }
            }
            #endif
            let first = try TabNavigation.read(raw)
            try await Task.sleep(for:.milliseconds(230))
            let tabs = try TabNavigation.read(await offMain { reader.readPage(bundle) })
            guard tabs == first else { throw LiveIssue("The tab bar changed during verification.") }
            return tabs
        }
        var reference:[ObservedTab]?
        var pending:String?
        var visual = false
        for _ in 0..<2 {
            var crop:Data?
            try await withSession { reader in
                progress("Requesting Clock access…",code:"tab begin")
                let auth = await offMain { reader.begin() }
                guard auth.isEmpty else { throw LiveIssue(auth) }
                try await Task.sleep(for:.milliseconds(450))
                guard UIApplication.shared.applicationState == .active, !reader.cancelled,
                      await offMain({ reader.launchReader(bundle) }) else { throw LiveIssue("Couldn’t open Clock.") }
                try await Task.sleep(for:.milliseconds(950))
                do {
                    for _ in 0..<3 {
                        let tabs = try await snapshot(reader)
                        try move.observe(tabs)
                        if move.verified {
                            record("Confirmed the selected tab on two fresh reads")
                            break
                        }
                        let title:String
                        if let planned = pending {
                            guard tabs == reference else { throw LiveIssue("Clock changed during image review. I stopped.") }
                            title = planned
                            pending = nil
                        } else {
                            guard move.attempts < 2 else { throw LiveIssue("Clock didn’t change tabs after two attempts.") }
                            if move.attempts > 0 {
                                record("The selection hadn’t changed. Rechecking the controls before retrying.")
                                if canSee {
                                    let area = tabs.reduce(CGRect.null) { $0.union($1.frame) }
                                    crop = await offMain { reader.screenCrop(bundle,rect:area) }
                                    if crop != nil { reference = tabs; break }
                                }
                            }
                            progress("Checking the tab bar…",code:"tab labels " + String(move.attempts))
                            let (instructions,input) = try move.prompt(tabs)
                            let data = try await engine.reply(.evidence,instructions:instructions,input:input)
                            title = try move.validate(data,tabs:tabs)
                        }
                        try Task.checkCancellation()
                        guard !reader.cancelled, try await snapshot(reader) == tabs else { throw LiveIssue("Clock changed before the selection. I stopped.") }
                        if simulateMiss && move.attempts == 1 {
                            record("Test only · Withheld the first tap")
                            continue
                        }
                        progress("Choosing “" + title + "”…",code:"tab dispatch " + String(move.attempts))
                        let outcome = await offMain { reader.selectTab(bundle,title:title) }
                        guard outcome == "sent" else { throw LiveIssue("Clock declined the tab change ("+outcome+").") }
                        try await Task.sleep(for:.milliseconds(650))
                    }
                } catch {
                    _ = await offMain { reader.returnToReader() }
                    throw error
                }
                _ = await offMain { reader.returnToReader() }
                for _ in 0..<14 where UIApplication.shared.applicationState != .active {
                    try await Task.sleep(for:.milliseconds(150))
                }
            }
            guard !cleanupUnconfirmed else { throw LiveIssue("I couldn’t confirm session closure.") }
            if move.verified,let title=move.target { return (title,move.attempts == 2,visual) }
            // Image inference can take longer than a UI testing session. Keep
            // control disconnected and compare the entire tab strip on return.
            guard let bytes=crop,let tabs=reference,UIApplication.shared.applicationState == .active else { break }
            progress("Reviewing the tab strip locally…",code:"tab vision")
            record("Qwen vision · Review the tab strip and accessibility labels on device")
            let (instructions,input) = try move.prompt(tabs)
            let data = try await engine.reply(.evidence,instructions:instructions,input:input,image:bytes)
            try Task.checkCancellation()
            pending = try move.validate(data,tabs:tabs)
            visual = true
            guard UIApplication.shared.applicationState == .active else { throw LiveIssue("Return to ios-use before continuing.") }
        }
        throw LiveIssue("The selected tab could not be verified.")
    }

    private func withSession(_ work: (Session) async throws -> Void) async throws {
        let reader = Session()
        session = reader
        let token = UIApplication.shared.beginBackgroundTask(withName:"ios-use · Check visible apps") { reader.cancelled = true }
        let lock = NotificationCenter.default.addObserver(forName: UIApplication.protectedDataWillBecomeUnavailableNotification, object:nil,queue:.main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancel() }
        }
        defer {
            NotificationCenter.default.removeObserver(lock)
            if token != .invalid { UIApplication.shared.endBackgroundTask(token) }
        }
        do {
            try await work(reader)
        } catch {
            await closeSession(reader)
            throw error
        }
        await closeSession(reader)
    }

    private func closeSession(_ reader:Session) async {
        guard session === reader else { return }
        session = nil
        let closed = await offMain { reader.finish() }
        if !closed { cleanupUnconfirmed = true }
        if closed && (reader.cleanupStatus == "session invalidated" || reader.cleanupStatus == "disabled") { record("Closed the iOS automation session.") }
        #if DEBUG
        if diagnostic {
            cleanupResults.append(reader.cleanupStatus)
            let path = URL.documentsDirectory.appending(path:"automation-check.txt")
            try? cleanupResults.joined(separator:" / ").write(to:path,atomically:true,encoding:.utf8)
        }
        #endif
    }

    private func inspectApps(_ apps:[PhoneApp],place:Place?,route:RoutePreview?,catalog:PickupCatalog?,reader:Session) async throws {
        progress("ios-use is requesting automation access…",code:"authorizing")
        let threeProviders = route != nil && Set(apps) == Set([PhoneApp.uber,.lyft,.waymo])
        let auth = await offMain { reader.beginComparison(threeProviders) }
        guard auth.isEmpty else { throw LiveIssue(auth) }
        try await Task.sleep(for:.milliseconds(350))
        // iOS may briefly deactivate the app for the automation notice.
        for _ in 0..<12 where UIApplication.shared.applicationState == .inactive && !reader.cancelled {
            try await Task.sleep(for:.milliseconds(150))
        }
        guard !reader.cancelled, UIApplication.shared.applicationState == .active else { throw LiveIssue("ios-use lost focus before launch.") }
        var pages = [Observation]()
        var last = ""
        var samples = [FareSample]()
        var codes = [String]()
        for app in apps {
            try Task.checkCancellation()
            guard allowed.contains(app), !reader.cancelled else { throw CancellationError() }
            progress("Opening " + app.rawValue + "…",code:"opening " + app.rawValue)
            if let route, app != .waymo {
                guard [.uber,.lyft].contains(app), expires > Date(), allowed.contains(.maps),
                      UIApplication.shared.applicationState == .active else { throw LiveIssue("The route expired.") }
                let url = try app == .uber ? route.link() : route.lyftLink()
                try Task.checkCancellation()
                guard await UIApplication.shared.open(url, options:[.universalLinksOnly:true]) else {
                    guard UIApplication.shared.applicationState == .active else { throw LiveIssue("Unexpected app change.") }
                    fareRows.append(FareRow(provider:app,amount:nil,verified:false,note:"Route link unavailable",observed:.now))
                    codes.append(app.rawValue + " link rejected")
                    continue
                }
            } else if let place {
                guard app == .maps, expires > Date(), UIApplication.shared.applicationState == .active else { throw LiveIssue("Refresh your search.") }
                guard place.item.openInMaps(launchOptions: nil) else { throw LiveIssue("Apple Maps could not open the place.") }
            } else {
                let opened = await offMain { reader.launchReader(app.bundle) }
                guard opened else { throw LiveIssue("Could not open the approved app. Check that it is installed and the phone is unlocked.") }
            }
            record("Opened " + app.rawValue + ".")
            progress("Checking the screen…", code:"observing " + app.rawValue)
            try await Task.sleep(for:.milliseconds(route == nil ? 1100 : 2000))
            if place == nil && route == nil && !readExisting && !app.ride {
                var previous: Observation?
                var stable: Observation?
                for attempt in 1...4 {
                    try Task.checkCancellation()
                    guard !reader.cancelled else { throw CancellationError() }
                    record("Read " + app.rawValue + " • observation " + String(attempt))
                    let raw = await offMain { reader.readPage(app.bundle) }
                    if raw["error"] != nil {
                        let message = "Could not read " + app.rawValue + " safely."
                        progress(message,code:"stopped " + app.rawValue + " " + (["focus","complex","unreadable","prompt"].first { $0 == raw["error"] as? String } ?? "other"))
                        return
                    }
                    let page = try Observation(app:app,raw:raw)
                    if let previous {
                        let common = try previous.stable(with:page)
                        if !common.evidence.isEmpty {
                            stable = common
                            break
                        }
                    }
                    previous = page
                    if attempt < 4 { try await Task.sleep(for:.milliseconds(450)) }
                }
                guard let stable else { throw LiveIssue("No stable screen text was available.") }
                pages.append(stable)
                continue
            }
            var feedback = Feedback()
            let checkRoute = route != nil || readExisting
            let name = readExisting && route == nil ? "Ferry Building" : (route?.pickup.name ?? place?.name ?? "")
            let query = readExisting && route == nil ? "SFO" : (route?.dropoff.name ?? searchTerm)
            var checkedPrior = false
            var visited = false
            var menuAction: String?
            while feedback.result == .wait {
                try Task.checkCancellation()
                guard !reader.cancelled else { throw CancellationError() }
                record("Read " + app.rawValue + " • observation " + String(feedback.attempts + 1))
                last = await offMain { reader.observe(app.bundle,name:name,query:query) }
                try Task.checkCancellation()
                if !readExisting && app == .waymo, !visited, !checkedPrior, let route,
                   route.pickup.isFerryBuilding, route.dropoff.isSanFranciscoCityHall || route.dropoff.isSFOTerminalCenter,
                   last.hasPrefix("preview.priceUnverified."), last.contains(".pickup."), last.contains(".noDropoff."),
                   allowed.isSuperset(of:[.maps,.waymo]), expires > Date() {
                    checkedPrior = true
                    let back = await offMain { reader.leaveOtherPreview(city:route.dropoff.isSanFranciscoCityHall) }
                    codes.append("prior " + back)
                    if back == "sent" {
                        record("Return to the Waymo editor to verify the destination")
                        try await Task.sleep(for:.milliseconds(1150))
                        continue
                    }
                    visited = true
                }
                if !readExisting && app == .waymo, let route, route.pickup.isFerryBuilding,
                   (route.dropoff.isSanFranciscoCityHall || route.dropoff.isSFOTerminalCenter),
                   !visited, allowed.contains(.maps), allowed.contains(.waymo), expires > Date(),
                   last.hasPrefix("preview."), last.contains(".noAmount."), !last.hasPrefix("preview.priceUnverified.") {
                    let city = route.dropoff.isSanFranciscoCityHall
                    visited = true
                    record("Check for an unambiguous destination search in Waymo")
                    let state = await offMain { reader.openDestinationSearch() }
                    codes.append("search " + state)
                    if state == "sent" { try await Task.sleep(for:.milliseconds(1100)) }
                    if state == "sent" || state == "field" {
                        var transientReads = 0
                        let editorDeadline = ProcessInfo.processInfo.systemUptime + 16
                        while ProcessInfo.processInfo.systemUptime < editorDeadline {
                            try Task.checkCancellation()
                            guard !reader.cancelled, expires > Date(), allowed.isSuperset(of:[.maps,.waymo]) else { throw CancellationError() }
                            let action = await offMain { reader.advancePublicEditor(city:city) }
                            codes.append(action)
                            if ["noResult","changed","inspect","notQuery"].contains(action), transientReads < 3 {
                                transientReads += 1
                                try await Task.sleep(for:.milliseconds(360))
                                continue
                            }
                            transientReads = 0
                            guard ["focusDestination","focusPickup","clearDefault","enterPickup","enterDropoff","pickedOrigin","pickedDestination"].contains(action) else { break }
                            record(action.hasPrefix("picked") ? "Choose the matching public place" : action == "focusDestination" ? "Review the public destination field" : action == "focusPickup" ? "Focus the pickup field" : action == "clearDefault" ? "Clear only the default current location in the search field" : "Search the verified field for the public landmark")
                            try await Task.sleep(for:.milliseconds(action.hasPrefix("enter") || action == "pickedDestination" ? 1650 : 950))
                            if action == "pickedDestination" {
                                try Task.checkCancellation()
                                guard !reader.cancelled, expires > Date(), allowed.isSuperset(of:[.maps,.waymo]) else { throw CancellationError() }
                                record("Verify the visible Ferry Building pickup and check that Request ride is hidden and disabled")
                                let result = await offMain { reader.checkWaymoLocation() }
                                codes.append("pickup " + result)
                                record(result == "sent" ? "Confirmed the pickup spot once. Read only from here." : "No verified pickup action. Read only from here.")
                                try await Task.sleep(for:.milliseconds(1450))
                                break
                            }
                        }
                    }
                    continue
                }
                if app == .lyft, let route, !visited, last.hasPrefix("preview."), last.contains(".noAmount."),
                   (route.dropoff.name.lowercased().contains("san francisco international airport") && last.contains(".airport.")) ||
                    (route.dropoff.isSFOTerminalCenter && feedback.attempts == 1) {
                    record("Check optional airport controls")
                    let gate = await offMain { route.dropoff.isSFOTerminalCenter ? reader.centerMenuCheck() : reader.airportDetailCheck() }
                    codes.append(gate)
                    #if DEBUG
                    if diagnostic && gate == "center" {
                        let before = await offMain { reader.visualCheck(app.bundle,pickup:name,dropoff:query) }
                        codes.append(String(before.prefix(while:{ $0 != "|" })))
                    }
                    #endif
                    if let option = NextOption.airport(gate) {
                        visited = true
                        progress("Choosing a reversible next step…",code:"menu decision")
                        let approximate = ["rough","approximate","ballpark","example"].contains { IntentGate.containsWord($0,in:request) }
                        let plan = NavigationPlan(goal:request,missing:"Price for this route",options:[option],permitsExample:approximate && apps.count == 1)
                        if plan.candidates.isEmpty {
                            steps.append("A terminal is required. No terminal was assumed.")
                            continue
                        }
                        let pick = try? await plan.next(using:inference)
                        record(pick.map { "On-device model • " + $0.label } ?? "No safe next step selected")
                        codes.append(pick?.effect.rawValue ?? "stopped")
                        try Task.checkCancellation()
                        if pick == option, !reader.cancelled, allowed.contains(.lyft), expires > Date() {
                            record("Lyft • " + option.label)
                            let result = await offMain { reader.advanceAirportMenu() }
                            codes.append(result)
                            if result != "sent" { record("No confirmed input • " + result) }
                            if result == "sent" {
                                menuAction = gate
                                if gate == "example" { steps.append("Example only • Terminal 1. Excluded from comparisons.") }
                                feedback = Feedback()
                                progress("Checking the result of the menu action…",code:"menu action sent")
                                try await Task.sleep(for:.milliseconds(1250))
                                continue
                            }
                        }
                    }
                }
                if feedback.accept(last,confirmingPlace:place != nil,checkingRoute:checkRoute,visualFallback:app == .lyft && menuAction == nil) == .wait {
                    try await Task.sleep(for:.milliseconds(checkRoute ? 560 : 450))
                }
            }
            guard feedback.result != .stop else {
                let message = last == "prompt" ? "An alert or sign-in needs your attention." :
                    (last == "focus" ? "The expected app was not the only foreground app." : "The screen could not be verified.")
                progress(message,code:codes.joined(separator:" / ") + " stopped " + app.rawValue + " " + last)
                return
            }
            if checkRoute {
                if let menuAction {
                    let after = await offMain { menuAction == "center" ? reader.centerMenuCheck() : reader.airportDetailCheck() }
                    record(after == menuAction ? "The airport menu is still visible. No retry." : "Rechecked the airport menu after the action")
                    codes.append(after == menuAction ? "menu unchanged" : "menu rechecked")
                }
                var reading = RideReading(last,feedback:feedback)
                var site: PickupCatalog.Match?
                codes.append(app.rawValue + " " + reading.category)
                var visualDestination = false
                var visualAmount: String?
                if !reading.matched && (diagnostic || app == .lyft) {
                    progress("Checking the visible route locally…",code:codes.joined(separator:" / ") + " vision start")
                    var previous: String?
                    for index in 0..<(app == .lyft ? 4 : 1) {
                        if index > 0 {
                            try await Task.sleep(for:.milliseconds(360))
                            record("Recheck visible route and standard fare • frame " + String(index+1))
                        }
                        try Task.checkCancellation()
                        guard !reader.cancelled else { throw CancellationError() }
                        let frame = await offMain { reader.visualCheck(app.bundle,pickup:name,dropoff:query) }
                        let parts = frame.components(separatedBy:"|")
                        if index == 0 { codes.append(parts[0].replacingOccurrences(of:"[.]site[0-9]+$",with:".site",options:.regularExpression)) }
                        if ["noImage","visionUnavailable"].contains(frame) { break }
                        guard frame.hasPrefix("vision.") else {
                            progress("Stopped at an unexpected screen.",code:codes.joined(separator:" / "))
                            return
                        }
                        defer { previous = frame }
                        guard app == .lyft, parts.count == 2, previous == frame else { continue }
                        visualAmount = parts[1]
                        visualDestination = parts[0].split(separator:".").dropFirst(2).first == "1"
                        if !codes.contains("stable visual price") { codes.append("stable visual price") }
                        if let route, menuAction != "example", let previous, let match = RideReading.lyftHeader(previous,frame,route:route,catalog:catalog) {
                            reading = match.reading
                            site = match.site
                            if let site {
                                record("Maps matched " + site.name + " at the same building address as " + route.pickup.name + ".")
                            } else {record("The visible route and price agreed twice")}
                            codes.append(site != nil ? "verified building" : "verified header")
                            break
                        }
                        if index == 3 {
                            codes.append(catalog == nil ? "no place lookup" : catalog?.entries.isEmpty == true ? "no places" : "header unmatched")
                            record("The standard price agreed twice. Route unverified.")
                        }
                    }
                }
                if app == .waymo && reading.matched {
                    let source = codes.contains("pickedDestination") ? "new itinerary" : (codes.contains("prior sent") ? "resumed itinerary" : "existing itinerary")
                    codes.append(source)
                    record("Verified the price on the " + source + ".")
                }
                if let route, menuAction != "example" {
                    samples.append(FareSample(provider:app,reading:reading,route:route,time:ProcessInfo.processInfo.systemUptime))
                }
                let amount = reading.amount ?? visualAmount
                let verified = reading.matched && amount != nil && menuAction != "example"
                let note: String
                if verified, let site { note = site.name + " · same address, ~" + String(site.meters) + " m from pin" }
                else if verified { note = "Both stops verified" }
                else if menuAction == "example" { note = "Example terminal only" }
                else if amount != nil {
                    if reading.category.contains(".originRole.") { note = "Destination unverified" }
                    else if app == .lyft && (visualDestination || menuAction == "center") { note = "Pickup unverified" }
                    else { note = "Route unverified" }
                } else if app == .waymo {
                    note = last.contains(".pickup.") && last.contains(".noAmount.") ? "Stopped at pickup selection" : "No matching itinerary price"
                } else { note = "No stable standard fare" }
                fareRows.append(FareRow(provider:app,amount:amount,verified:verified,note:note,observed:.now))
                try Task.checkCancellation()
                progress("Returning from " + app.rawValue + "…",code:codes.joined(separator:" / "))
                _ = await offMain { reader.returnToReader() }
                for _ in 0..<15 where UIApplication.shared.applicationState != .active {
                    try await Task.sleep(for:.milliseconds(150))
                }
                guard !reader.cancelled else { throw CancellationError() }
                if UIApplication.shared.applicationState != .active {
                    record("Could not return automatically. Stopped before switching apps again.")
                    break
                }
                continue
            }
            guard feedback.result == .verified else {
                progress("Opened the app, but could not verify the result. Check it before continuing.",code:"partial " + app.rawValue + " " + last)
                return
            }
            let evidence: String
            switch last {
            case "place": evidence = "Found the matching place title in Apple Maps."
            case "maps","query": evidence = "Apple Maps is in front."
            case "destination": evidence = "A destination field is visible. No verified quote."
            case "priceUnverified": evidence = "A price or ride option is visible. Route and fare are unverified."
            case "ride": evidence = "The app is in front. No verified fare is visible."
            default: evidence = app == .calculator ? last : "Unrecognized screen."
            }
            steps.append(app.rawValue + " • " + evidence)
        }
        if route != nil || readExisting {
            await closeSession(reader)
            record("Check matching stops, standard fare and observation time")
            let now = ProcessInfo.processInfo.systemUptime
            let comparison = FareSample.comparison(samples, for: apps, now: now)
            let summary: String
            if let comparison {
                summary = comparison.summary
                for index in fareRows.indices {
                    fareRows[index].lowest = comparison.winners.contains(fareRows[index].provider)
                }
                answered = true
            } else if let pair = FareSample.pairSummary(samples,for:apps,now:now) {
                summary = pair
            } else if apps.count == 1 {
                answered = samples.first?.reading.matched == true && samples.first?.reading.amount != nil
                summary = answered ? "Verified route estimate." : "I couldn’t verify both stops and a stable fare."
            } else {
                let found = fareRows.filter { $0.amount != nil }.count
                let count = fareRows.filter(\.verified).count
                summary = "Found " + String(found) + " of " + String(apps.count) + " estimates. " + String(count) + " verified. Too little evidence to name the cheapest."
            }
            let outcome = comparison != nil ? "all compared" : "no overall ranking"
            progress(summary + " No ride booked.",code:"results " + codes.joined(separator:" / ") + " / " + outcome)
            return
        }
        if !pages.isEmpty {
            try Task.checkCancellation()
            progress("Returning to ios-use…",code:"screens stable")
            let returned = await offMain { reader.returnToReader() }
            for _ in 0..<12 where UIApplication.shared.applicationState != .active {
                try await Task.sleep(for:.milliseconds(150))
            }
            guard !reader.cancelled else { throw CancellationError() }
            await closeSession(reader)
            let front = UIApplication.shared.applicationState == .active
            progress("Finding supporting text…",code:"return \(returned) front \(front)")
            var hits = 0
            var quality = ""
            var directAnswer: String?
            for page in pages {
                try Task.checkCancellation()
                record("Select evidence from " + page.app.rawValue)
                let selected = front ? try? await ScreenReader(engine:self.inference).answer(request,from:page) : nil
                try Task.checkCancellation()
                if let selected, !selected.isEmpty {
                    if pages.count == 1 {
                        let lines = selected.filter { $0.caseInsensitiveCompare(page.app.rawValue) != .orderedSame }
                        let facts = lines.isEmpty ? selected : lines
                        directAnswer = facts.prefix(3).joined(separator:" · ")
                        steps += facts.dropFirst(3)
                    } else {
                        steps.append(page.app.rawValue + " • " + selected.joined(separator:" · "))
                    }
                    hits += 1
                    #if DEBUG
                    if diagnostic && page.app == .weather && pages.count == 1 {
                        let answer = directAnswer ?? ""
                        quality = " temperature " + String(answer.contains("°")) +
                                  " precipitation " + String(answer.localizedCaseInsensitiveContains("rain"))
                    }
                    if diagnostic && page.app == .clock && pages.count == 1 {
                        let tabs = ["world clock","alarm","stopwatch","timer"]
                        let choices = selected.map { $0.lowercased() }
                        let found = tabs.filter { name in choices.contains { $0.hasPrefix(name) } }.count
                        quality = " expected tabs " + String(found) + " of 4 selected " + String(choices.count)
                    }
                    #endif
                } else {
                    steps.append(page.app.rawValue + " • No matching evidence on this screen.")
                }
            }
            answered = hits == pages.count
            progress(answered ? (directAnswer ?? "Here’s what I found.") : "I couldn’t verify the answer on the visible screen.",code:"pages \(pages.count) front \(front) selected \(hits)" + quality)
            return
        }
        _ = await offMain { reader.returnToReader() }
        answered = true
        progress(apps.contains(where: \.ride) ? "Read-only check complete. No verified fares to compare." :
                    (place == nil ? "Screen checked." : "Verified in Maps • " + (place?.name ?? "")),
                 code:"observed " + apps.map(\.rawValue).joined(separator:",") + " " + last)
    }
    #endif
}
