import SwiftUI
import Combine
import MapKit
import CoreLocation
import Vision
import FoundationModels

// One request owns the manager. Never monitor between tasks or use a cached
// location from the conversation when the user changes their destination.
@MainActor
private final class PickupFix: NSObject, CLLocationManagerDelegate {
    private var latest:CLLocation?

    nonisolated func locationManager(_ manager:CLLocationManager,didUpdateLocations locations:[CLLocation]) {
        guard let last = locations.last else { return }
        Task { @MainActor in self.latest = last }
    }

    func read() async throws -> CLLocation {
        let manager = CLLocationManager()
        manager.delegate = self
        defer { manager.delegate = nil; withExtendedLifetime(self) {} }
        manager.desiredAccuracy = kCLLocationAccuracyBest
        let permissionDeadline = ContinuousClock.now.advanced(by:.seconds(45))
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        while manager.authorizationStatus == .notDetermined || UIApplication.shared.applicationState == .inactive {
            guard ContinuousClock.now < permissionDeadline else { throw LiveIssue("Please provide a pickup address.") }
            try await Task.sleep(for:.milliseconds(150))
        }
        guard manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways,
              manager.accuracyAuthorization == .fullAccuracy else {
            throw LiveIssue("I need a pickup address or precise location access to check those fares.")
        }
        try Task.checkCancellation()
        guard UIApplication.shared.applicationState == .active else { throw CancellationError() }
        manager.startUpdatingLocation()
        defer { manager.stopUpdatingLocation() }
        let deadline = ContinuousClock.now.advanced(by:.seconds(12))
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            guard UIApplication.shared.applicationState == .active else { throw CancellationError() }
            if let latest, CurrentPickup.usable(latest,now:.now) { return latest }
            try await Task.sleep(for:.milliseconds(150))
        }
        throw LiveIssue("I couldn’t get a precise pickup. Please give a pickup address.")
    }
}

struct Place: Identifiable {
    let id = UUID()
    let item: MKMapItem
    var name: String { item.name ?? "Unnamed result" }
    var address: String { item.address?.fullAddress ?? "" }
}

@MainActor
final class LiveAgent: ObservableObject {
    @Published private(set) var chatEngine = ChatEngine.saved()
    @Published var showChatGPT = false
    @Published var shareScreens = UserDefaults.standard.object(forKey:"sol.shareScreens") as? Bool ?? true {
        didSet { UserDefaults.standard.set(shareScreens,forKey:"sol.shareScreens") }
    }

    private func screenSharing() throws -> Bool {
        try Task.checkCancellation()
        guard activeEngine == .sol, !diagnostic, UIApplication.shared.applicationState == .active else {
            throw IntentGate.unsupported
        }
        record(shareScreens ? "Sharing full screens with Sol" : "Keeping screenshots on this iPhone")
        return shareScreens
    }

    private var activeEngine: ChatEngine {
        #if DEBUG
        if let testEngine { return testEngine }
        #endif
        return chatEngine
    }
    private var inference:(any ChatInference)? {
        if activeEngine == .sol { return SolRunner.shared }
        return activeEngine.runner
    }
    private var releasing:Task<Void,Never>?
    func selectModel(_ model:ChatEngine) {
        guard !busy else { return }
        if model != chatEngine { pendingQuestion = nil }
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
    private var phoneResult: PhoneResult?
    private var historical = false
    private var pendingQuestion:PendingQuestion?
    private var continued = false
    private var completedTools = [PhoneResult]()
    private var sentValues = Set<String>()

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
            pendingQuestion = nil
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
        // Preserve the draft while connecting. Every Sol turn starts with inference.
        if chatEngine == .sol, !SolSession.connected {
            showChatGPT = true
            return
        }
        draft = ""
        run()
    }

    @Published private(set) var actionPrompt:String?
    private var actionChoice:CheckedContinuation<Bool,Never>?

    func chooseAction(_ approved:Bool) {
        let pending = actionChoice
        actionChoice = nil
        actionPrompt = nil
        pending?.resume(returning:approved)
    }

    private func confirm(_ scope:GeneralRequest) async throws {
        guard !scope.confirmed, let prompt = scope.effect.confirmation(in:scope.app.name) else { return }
        try Task.checkCancellation()
        guard UIApplication.shared.applicationState == .active, actionChoice == nil else { throw CancellationError() }
        let approved = await withCheckedContinuation { pending in
            actionChoice = pending
            actionPrompt = prompt
        }
        try Task.checkCancellation()
        guard approved else { throw LiveIssue("Cancelled before opening " + scope.app.name + ".") }
        record("Approved this action once in " + scope.app.name)
    }

    private func record(_ title: String) { calls.append(title) }
    private let memory = AgentMemory.local
    // The original tools use a typed capability set. App launches resolve
    // separately against the current device index, with no per-user switches.
    let allowed = Set(PhoneApp.allCases)
    private var sources = [WebHit]()
    private var timerReceipt: TimerReceipt?
    private var clockStartPending = false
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
        chooseAction(false)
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

    // Keep the local answer available for offline engines, diagnostics, and
    // interruptions. Only explicitly recorded outcomes reach the final writer.
    private func report(_ message: String, code: String, outcome: PhoneResult.Outcome,
                        source: String, required: [String] = [],receipt:PhoneResult.Receipt? = nil) {
        phoneResult = PhoneResult(outcome,[.init(source,message)],required:required,receipt:receipt)
        progress(message,code:code)
    }

    private func writeFinalResponse() async {
        guard !diagnostic, activeEngine == .sol, !Task.isCancelled, SolSession.connected,
              !cleanupUnconfirmed, let phoneResult else { return }
        let fallback = status
        status = "Writing a reply…"
        let reply = await FinalResponse.compose(question:question,result:phoneResult,
                                                historical:historical,
                                                context:historical || continued ? ChatTurn.recentContext(turns) : [],
                                                using:SolRunner.shared)
        if !historical, phoneResult.facts.contains(where:{ fact in
            guard fact.kind == .estimate, fact.verification != .unverified, let time = fact.observedAt else { return false }
            return !(0...60).contains(Date.now.timeIntervalSince(time))
        }) {
            for i in fareRows.indices { fareRows[i].lowest = false }
            status = "A fare expired before I could finish the comparison. No ride booked."
            answered = false
            return
        }
        status = reply ?? fallback
        if reply != nil { record("Wrote the reply with Sol from the phone’s results") }
    }

    func run() {
        guard !busy else { return }
        clear()
        perform {
            self.progress("Reading your request…",code:"planning")
            self.record(self.activeEngine.trace)
            if self.activeEngine == .sol && !self.diagnostic {
                try await self.runSol()
                return
            }
            // Offline engines and explicit device diagnostics retain their
            // local shortcuts. No Sol request passes through this branch.
            if !self.diagnostic, try GeneralRequest.resolve(self.request) != nil {
                throw LiveIssue("Switch to Sol to explore this app. Your offline model can still open it.")
            }
            if self.activeEngine.supportsObjectives, let engine = self.inference,
               let scope = ObjectiveScope(self.request,allowed:self.allowed) {
                try await self.pursue(scope,engine:engine)
                return
            }
            if let tool = try PhoneTool.parse(self.request) {
                try await self.runTool(tool)
                return
            }
            let expanded = try self.context.expand(self.request)
            if let runner = self.activeEngine.runner {
                self.status = "Preparing Qwen…"
                try await runner.prepare()
                try Task.checkCancellation()
            }
            if expanded != self.request {
                self.record("Used your previous request • " + expanded)
                self.request = expanded
            } else if self.turns.last != nil, ChatContext.asksAboutHistory(self.request) {
                try await self.recap()
                return
            }
            let job = try await DevicePlanner(engine:self.inference).plan(self.request,allowed:self.allowed)
            try await self.runJob(job)
        }
    }

    private func runSol() async throws {
        let pending = pendingQuestion
        pendingQuestion = nil
        let plan:SolPlan
        if let pending, let resumed = try await pending.resume(request,engine:SolRunner.shared,allowed:allowed) {
            continued = true
            record("Resumed the clarification with a fresh app check")
            plan = resumed
        } else {
            plan = try await SolPlan.interpret(request,using:SolRunner.shared,allowed:allowed,previous:context)
        }
        if case .task(let task) = plan { try await runTask(task) }
        else if continued, let state = pending?.task { try await runTask(state,resuming:plan) }
        else { try await use(plan) }
    }

    private func use(_ plan:SolPlan) async throws {
        switch plan {
        case .explore(let scope): try await inspect(scope)
        case .tool(let tool): try await runTool(tool)
        case .objective(let scope): try await calculate(scope)
        case .history: try await recap()
        case .faresFromHere(let destination,let apps):
            guard activeEngine == .sol, allowed.contains(.maps), Set(apps).isSubset(of:allowed),
                  !apps.isEmpty, apps.allSatisfy(\.ride), UIApplication.shared.applicationState == .active
            else { throw IntentGate.unsupported }
            context = ChatContext()
            expires = Date().addingTimeInterval(90)
            progress("Finding your pickup…",code:"resolving current pickup")
            let locator = PickupFix()
            let fix = try await locator.read()
            try Task.checkCancellation()
            guard allowed.contains(.maps), let reverse = MKReverseGeocodingRequest(location:fix) else {
                throw LiveIssue("I couldn’t identify your pickup. Please give an address.")
            }
            let candidates = (try? await reverse.mapItems) ?? []
            try Task.checkCancellation()
            guard let pickup = CurrentPickup.resolve(fix,places:candidates.compactMap(Self.point),now:.now) else {
                throw LiveIssue("I couldn’t match your location to one pickup. Please give an address.")
            }
            record("Located the pickup with Apple Maps")
            try await previewFares(pickup:pickup,destination:destination,apps:apps,current:true)
        case .job(let job):
            if let trip = context.trip, !request.contains(trip.pickup), !request.contains(trip.dropoff) {
                if case .compare(let next,_) = job { continued = next == trip }
                if case .travel(let next,_) = job { continued = next == trip }
                if case .route(let next) = job { continued = next == trip }
            }
            try await runJob(job)
        case .ask(let query):
            throw Clarification(pending:PendingQuestion(goal:request,question:query))
        case .explain(let message):
            context = ChatContext()
            report(message,code:"no action",outcome:.blocked,source:"Phone capability check")
        case .task, .finish: throw IntentGate.unsupported
        }
    }

    // Native shortcuts and screen exploration return the same checked result.
    // Only the original message can supply arguments on subsequent iterations.
    private func runTask(_ initial:SolTask,resuming:SolPlan? = nil) async throws {
        var task = initial
        var resume = resuming
        var allSources = [WebHit]()
        var evidence = TaskEvidence()
        completedTools = task.results
        for previous in task.results { evidence.record(previous) }
        var summaries = task.results.map { $0.facts.map(\.value).joined(separator:" · ") }
        for _ in 0..<9 {
            try Task.checkCancellation()
            guard !cleanupUnconfirmed, !task.expired else { throw LiveIssue("The task expired.") }
            var step:SolPlan
            if let held = resume {
                step = held
                resume = nil // The interrupted session already reserved this step.
            } else {
                step = try await task.next(using:SolRunner.shared,allowed:allowed)
                if case .finish = step {
                    guard let last = task.results.last else { throw IntentGate.unsupported }
                    phoneResult = evidence.finishing(with:last)
                    sources = allSources
                    progress(summaries.joined(separator:"\n"),code:"combined results")
                    return
                }
                if case .ask(let query) = step {
                    throw Clarification(pending:PendingQuestion(goal:task.goal,question:query,task:task))
                }
            }
            try Task.checkCancellation()
            guard !task.expired else { throw LiveIssue("The task expired.") }
            if case .explore(var screen) = step {
                screen.context = task.results
                step = .explore(screen)
            }
            sentValues = []
            phoneResult = nil
            sources = []
            do { try await use(step) }
            catch let interruption as Clarification {
                var pending = interruption.pending
                if let app = pending.app { task.consume(pending.consumed,in:app) }
                pending.task = task
                throw Clarification(pending:pending)
            }
            if case .explore(let screen) = step { task.consume(sentValues,in:screen.app) }
            guard let checked = phoneResult else { throw IntentGate.unsupported }
            task.accept(checked)
            allSources += sources
            summaries.append(status)
            guard [.verified,.observed].contains(checked.outcome) else {
                phoneResult = evidence.finishing(with:checked)
                sources = allSources
                return
            }
            evidence.record(checked)
            completedTools.append(checked)
        }
        throw LiveIssue("I reached the tool limit before verifying the full request.")
    }

    // Sol has already chosen this typed operation. Dispatch its dependencies
    // locally instead of opening another model planning loop for arithmetic.
    private func calculate(_ scope:ObjectiveScope) async throws {
        var state = ObjectiveState(scope:scope)
        let now = Date()
        if scope.local || scope.future { try state.accept(.now,.time(now)) }
        if let interval = scope.interval { try state.accept(.duration,.interval(Double(interval))) }
        if let trip = scope.route, let mode = scope.mode {
            expires = Date().addingTimeInterval(90)
            let duration = try await estimate(trip,mode:mode)
            try state.accept(.travel,.interval(duration))
        }
        for op in [CapabilityID.convert,.add] where (op == .convert ? scope.unit != nil : scope.future) {
            guard let value = state.localResult(op,now:now) else { throw IntentGate.unsupported }
            try state.accept(op,value)
        }
        guard let answer = state.answer else { throw IntentGate.unsupported }
        let facts = answer.components(separatedBy:"\n").map {
            PhoneResult.Fact("Device calculation",$0,subject:scope.mode?.rawValue,observedAt:now,route:scope.route)
        }
        answered = true
        phoneResult = .init(.verified,facts,observedAt:now,receipt:.time)
        progress(answer,code:"verified calculation")
    }

    private func runJob(_ job:Job) async throws {
        try Task.checkCancellation()
        context.remember(job,request:request)
        record(job.preview)
        // Multiple app launches and brief interruptions can consume the
        // navigation budget. Individual fare evidence still expires in 60s.
        if case .compare(_,let providers) = job, providers.count > 1 {
            expires = Date().addingTimeInterval(120)
        } else {
            expires = Date().addingTimeInterval(90)
        }
        try await execute(job)
    }

    private func runTool(_ tool:PhoneTool) async throws {
        context = ChatContext()
        switch tool {
        case .open: record("Look up the requested app by its installed name")
        case .note: record("Use the quoted text in a new Apple Note")
        case .timer(let duration): record("Read the requested duration · " + duration.label)
        case .photo: record("Check Camera for a single still photo")
        case .web: record("Use the search phrase from this message")
        }
        try await performTool(tool)
    }

    private func recap() async throws {
        guard let previous = turns.last else { throw LiveIssue("There’s no previous answer in this chat.") }
        record("Review the previous answer and its tool results with " + activeEngine.title)
        fareRows = previous.fares
        sources = previous.sources
        if activeEngine == .sol && !diagnostic {
            historical = true
            // Older archives have only the displayed text. Treat it strictly
            // as a quotation from the chat, never as a new tool result.
            phoneResult = previous.phoneResult ?? PhoneResult(.observed,[.init("Prior chat reply",previous.answer)])
            steps = previous.details
            progress(previous.answer,code:"local recap")
            return
        }
        let summary = previous.details + previous.fares.map(\.evidence)
        let rows = [previous.answer] + summary + previous.calls.suffix(6)
        let evidence = Observation(app:.maps,rows:rows.map { ScreenNode(role:"history",text:$0,frame:.zero,enabled:false) })
        let selection = try await readEvidence(request, from:evidence, source:"Previous task in ios-use")
        try Task.checkCancellation()
        steps = selection?.filter { $0 != previous.answer } ?? previous.details
        if steps.isEmpty { steps = previous.details }
        progress(previous.answer,code:"local recap")
    }

    func choose(_ place: Place) {
        guard !busy, allowed.contains(.maps), places.contains(where:{$0.id == place.id}) else { return }
        pendingQuestion = nil
        request = "Open " + place.name + " in Maps"
        steps = []
        perform {
            guard self.expires > Date() else { throw LiveIssue("Refresh this search before opening a result.") }
            try await self.observe([.maps], place:place)
        }
    }

    private struct Clarification: Error { let pending:PendingQuestion }
    private struct UncertainInput: Error { let app:String }

    private func perform(_ body: @escaping @MainActor () async throws -> Void) {
        cleanupUnconfirmed = false
        phoneResult = nil
        historical = false
        continued = false
        completedTools = []
        sentValues = []
        timerReceipt = nil
        clockStartPending = false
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
                                      fares:fareRows,sources:sources,mapResults:results,date:.now,timer:timerReceipt,
                                      phoneResult:activeEngine == .sol ? phoneResult : nil))
                if !diagnostic { saveConversation() }
                busy = false; diagnostic = false; readExisting = false; task = nil; search = nil; directions = nil
            }
            do {
                await releasing?.value
                try Task.checkCancellation()
                try await body()
            }
            catch {
                // A failed outer task must never present an intermediate tool
                // success as the outcome of the entire request.
                phoneResult = nil
                if clockStartPending {
                    report("Clock may have started a timer. I couldn’t verify the countdown. Check Clock before retrying.",
                           code:"clock unverified",outcome:.unverified,source:"Clock",required:["Check Clock before retrying."])
                } else if let input = error as? UncertainInput {
                    let warning = "Check " + input.app + " before retrying."
                    report("Input may have reached " + input.app + ". I couldn’t verify the effect. " + warning,
                           code:"dispatch uncertain",outcome:.unverified,source:input.app,required:[warning])
                } else if Task.isCancelled || error is CancellationError {
                    progress("Stopped. An app already opened may stay open.",code:"cancelled")
                } else if let ask = error as? Clarification {
                    pendingQuestion = ask.pending
                    report(ask.pending.question,code:"clarification",outcome:.needsInput,source:"Pending question")
                } else if let issue = error as? LiveIssue {
                    report(issue.message,code:"stopped • " + issue.message,outcome:.unverified,source:"Phone stopped")
                } else {
                    progress("The model could not complete that step. Try a shorter request.",code:"model unavailable")
                }
                if !completedTools.isEmpty {
                    var earlier = TaskEvidence()
                    for result in completedTools { earlier.record(result) }
                    let failure = phoneResult ?? .init(.unverified,[.init("Interrupted task",status)])
                    phoneResult = earlier.finishing(with:failure)
                    let confirmed = completedTools.flatMap { $0.facts }.filter { $0.verification != .unverified }
                    status = (confirmed.map(\.value) + [status]).joined(separator:"\n")
                }
            }
            await writeFinalResponse()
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
            let matches = found.map { PhoneResult.Fact("Apple Maps result",$0.name) }
            guard open else {
                phoneResult = PhoneResult(.observed,matches,receipt:.places)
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
                phoneResult = PhoneResult(.needsInput,[.init("Apple Maps","Ask which result to open.")] + matches)
                progress("Several places could match. Pick one below.",code:"needs selection")
                return
            }
            try await observe([.maps],place:found[index])
        case .travel(let trip,let mode):
            let seconds = try await estimate(trip,mode:mode)
            answered = true
            let estimate = "About \(Int(ceil(seconds/60))) min by \(mode.rawValue) • Apple Maps estimate for departure now."
            phoneResult = .init(.verified,[.init("Apple Maps ETA",estimate,subject:mode.rawValue,route:trip)],receipt:.travel)
            progress(estimate,code:"eta verified " + mode.rawValue)
        case .route(let trip), .compare(let trip,_):
            let pickup = try await resolve(trip.pickup, start:true)
            try await previewFares(pickup:pickup,destination:trip.dropoff,apps:job.apps.filter(\.ride))
        case .inspect(let apps):
            try await observe(apps,place:nil)
        }
    }

    private func previewFares(pickup:MapPoint,destination:String,apps:[PhoneApp],current:Bool = false) async throws {
        guard expires > Date(), allowed.contains(.maps), Set(apps).isSubset(of:allowed),
              UIApplication.shared.applicationState == .active else { throw CancellationError() }
        var dropoff = try await resolve(destination, start:false,origin:pickup)
        if activeEngine == .sol, !destination.contains(where:\.isNumber),
           let reverse = MKReverseGeocodingRequest(location:CLLocation(latitude:dropoff.latitude,longitude:dropoff.longitude)),
           let sites = try? await reverse.mapItems, sites.count == 1, let site = Self.point(sites[0]) {
            dropoff.nearbyVenueStreet = dropoff.alternateStreet(for:destination,reverse:site)
            dropoff.confirmedStreet = dropoff.streetAtPin(site)
        }
        try Task.checkCancellation()
        guard expires > Date(), UIApplication.shared.applicationState == .active else { throw LiveIssue("The task expired.") }
        let preview = RoutePreview(pickup:pickup, dropoff:dropoff, usesCurrentPickup:current)
        steps.append(pickup.name + " → " + dropoff.name)
        var catalog: PickupCatalog?
        if (activeEngine == .sol || apps.contains(.lyft)), PickupCatalog.supports(pickup) {
            record("Check Maps for named pickup points at the requested building")
            catalog = try await PickupCatalog.lookup(at:pickup) { lookup in
                guard self.allowed.contains(.maps), self.allowed.isSuperset(of:apps), self.expires > Date(),
                      UIApplication.shared.applicationState == .active else {throw CancellationError()}
                self.search = lookup
            }
            try Task.checkCancellation()
        }
        try await observe(apps, place:nil, route:preview,catalog:catalog)
    }

    private func pursue(_ scope:ObjectiveScope, engine:any ChatInference) async throws {
        context = ChatContext()
        var state = ObjectiveState(scope:scope)
        var navigationTrace = ""
        let start = Date()
        defer { request = scope.goal }
        for _ in 0..<8 {
            request = scope.goal
            answered = false
            progress("Planning the next step…",code:"objective plan " + String(state.facts.count))
            let proposed = try await state.propose(using:engine)
            try Task.checkCancellation()
            guard !cleanupUnconfirmed, ProcessInfo.processInfo.systemUptime < scope.deadline,
                  UIApplication.shared.applicationState == .active else { throw LiveIssue("The task expired or lost focus.") }
            if proposed == .finish, let final = state.answer {
                record("Verified the required results before answering")
                answered = true
                let used = state.facts.keys.map(\.rawValue).sorted().joined(separator:" ")
                phoneResult = PhoneResult(.verified,final.components(separatedBy:"\n").map { .init("Completed objective",$0) })
                progress(final,code:"results objective " + used + navigationTrace)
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
                    if result.recovered { navigationTrace += " recovered" }
                    if result.visual { navigationTrace += " vision" }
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
            guard !cleanupUnconfirmed else { throw LiveIssue("I stopped before the next tool.") }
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

    private static func point(_ item:MKMapItem) -> MapPoint? {
        guard let name = item.name else { return nil }
        let c = item.location.coordinate
        return MapPoint(name:name,address:item.address?.fullAddress ?? "",latitude:c.latitude,longitude:c.longitude,
                        isAirport:item.pointOfInterestCategory == .airport,city:item.addressRepresentations?.cityName,
                        category:item.pointOfInterestCategory?.rawValue.replacingOccurrences(of:"MKPOICategory",with:""))
    }

    private func resolve(_ phrase: String, start: Bool, origin: MapPoint? = nil) async throws -> MapPoint {
        try Task.checkCancellation()
        let role = start ? "pickup" : "destination"
        progress("Finding the " + role + "…",code:"resolving " + role)
        func candidates(_ term:String) async throws -> [MapPoint] {
            try Task.checkCancellation()
            guard allowed.contains(.maps) else { throw CancellationError() }
            let lookup = MKLocalSearch(request:MKLocalSearch.Request(naturalLanguageQuery:term))
            search = lookup
            let response: MKLocalSearch.Response
            do { response = try await lookup.start() }
            catch { throw LiveIssue("Maps could not find the " + role + ". Try a street address and city.") }
            try Task.checkCancellation()
            return response.mapItems.compactMap(Self.point)
        }
        let points = try await candidates(phrase)
        var airports = [MapPoint]()
        if let code = MapPoint.facilityCode(phrase) {
            airports = try await candidates(code + " airport")
        }
        let direct = MapPoint.resolve(phrase,candidates:points,airports:airports)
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
        if start, allowed.contains(.maps), result.requestedTitle(phrase) != nil ||
            result.name.lowercased().hasPrefix(phrase.lowercased() + " ") {
            try Task.checkCancellation()
            let center = CLLocationCoordinate2D(latitude:result.latitude,longitude:result.longitude)
            let lookup = MKLocalSearch(request:MKLocalPointsOfInterestRequest(center:center,radius:PickupCatalog.radius))
            search = lookup
            let nearby = (try? await lookup.start().mapItems.compactMap(Self.point)) ?? []
            try Task.checkCancellation()
            var venue = result
            venue.shortTitle = result.matchingTitle(phrase,nearby:nearby)
            if result.requestedTitle(phrase) != nil, let pins = try? await candidates(result.address) {
                venue.entrance = result.streetEntrance(for:phrase,addresses:pins,nearby:nearby)
            }
            return venue
        }
        return result
    }

    #if !targetEnvironment(simulator)
    private func offMain<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos:.userInitiated).async { continuation.resume(returning:work()) }
        }
    }
    #endif

    private func readEvidence(_ goal:String, from page:Observation, source:String? = nil) async throws -> [String]? {
        do { return try await ScreenReader(engine:inference,offlineHints:activeEngine != .sol).answer(goal,from:page,source:source) }
        catch {
            if activeEngine == .sol { throw error }
            return nil
        }
    }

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
            report("Started a timer for " + duration.label + ".",code:"results timer verified",
                   outcome:.verified,source:"iOS timer",required:[duration.label],receipt:.timer)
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
            record("Found " + String(hits.count) + " web sources. Review excerpts with " + activeEngine.title)
            let rows = hits.map { ScreenNode(role:"web excerpt",text:$0.snippet,frame:.zero,enabled:true) }
            let evidence = Observation(app:.maps,rows:rows)
            let selection = try await readEvidence(query, from:evidence, source:"Web search results")
            try Task.checkCancellation()
            if let excerpt = selection?.first, let index = hits.firstIndex(where:{ $0.snippet == excerpt }) {
                sources.insert(sources.remove(at:index),at:0)
                answered = true
                phoneResult = PhoneResult(.observed,[.init(hits[index].url.host ?? "Web excerpt",excerpt)],receipt:.web)
                progress("From " + (sources.first?.url.host ?? "the web") + " · “" + excerpt + "”",code:"results web evidence")
            } else {
                report("I found these sources but couldn’t verify a direct answer.",code:"results web links",outcome:.unverified,source:"Web search")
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
        try await withIndexedApp(target) { reader in
            if !probe, case .open = tool {
                answered = true
                report("Opened " + target.name + ".",code:"results opened",outcome:.verified,source:"App launch",required:[target.name],receipt:.launched)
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
                report("Created a new note and verified the text in Notes.",code:"results verified note",outcome:.verified,source:"Apple Notes",receipt:.note)
            } else if result == "shutter" {
                answered = true
                report("Pressed the shutter once. Check Camera to verify the photo was saved.",
                       code:"results shutter",outcome:.partial,source:"Camera shutter only",
                       required:["Check Camera to verify the photo was saved."],receipt:.shutter)
            } else if result == "uncertain" || result.hasPrefix("typed ") {
                throw LiveIssue("I couldn’t verify the result in " + target.name + ". Check the app before retrying (" + result + ").")
            } else {
                let hint = body == nil ? "Use Photo mode with the phone upright." : "Return to a private Notes folder and close the keyboard."
                throw LiveIssue("Stopped in " + target.name + " (" + result + "). " + hint)
            }
        }
        #endif
    }

    private func inspect(_ scope:GeneralRequest) async throws {
        guard activeEngine == .sol, !diagnostic else { throw IntentGate.unsupported }
        context = ChatContext()
        #if targetEnvironment(simulator)
        throw LiveIssue("Inspecting another app requires a physical iPhone.")
        #else
        guard SolSession.connected else { throw SolSession.signIn }
        try await confirm(scope)
        let visual = try screenSharing()
        try await self.withIndexedApp(scope.app,extended:scope.effect != .browse) { reader in
            do {
                guard await self.offMain({ reader.configureInteraction(scope.inputs) }) else { throw IntentGate.unsupported }
                try await self.explore(scope,reader:reader,visual:visual)
            } catch {
                _ = await self.offMain { reader.returnToReader() }
                throw error
            }
            _ = await self.offMain { reader.returnToReader() }
        }
        #endif
    }

    #if !targetEnvironment(simulator)
    private func withIndexedApp(_ target:InstalledApp, extended:Bool = false, work:(Session) async throws -> Void) async throws {
        guard UIApplication.shared.applicationState == .active else { throw LiveIssue("Return to ios-use before starting.") }
        record("Matched " + target.name + " on this iPhone")
        try await withSession { reader in
            progress("Requesting iOS automation…",code:"authorizing")
            let auth = await offMain { extended ? reader.beginGuidedPreview() : reader.begin() }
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
            try await work(reader)
        }
    }

    private struct NavigationResult {
        var excerpts = [String]()
        var observation:PhoneResult?
        var countdown:ClockCountdown?
        var modelUnavailable = false
        var quote:FareRow?
        var locationPicker = false
        var amount:String?
        var evidence:(reading:RideReading,site:PickupCatalog.Match?)?
        var trace = [String]()
    }

    private func explore(_ scope:GeneralRequest,reader:Session,visual:Bool = false) async throws {
        try await Task.sleep(for:.milliseconds(850))
        let result = try await navigate(scope, reader:reader, visual:visual)
        if case .clockTimer(let timer) = scope.effect {
            guard let reading = result.countdown else { throw LiveIssue("I couldn’t verify the timer controls. I didn’t press Start.") }
            answered = true
            report("Started a timer for " + timer.label + " in Clock. Verified the countdown at " + reading.excerpt + ".",
                   code:"clock timer verified",outcome:.verified,source:"Clock",required:[timer.label],receipt:.timer)
            return
        }
        guard !result.excerpts.isEmpty else { throw LiveIssue("I couldn’t verify an answer with the available controls.") }
        answered = true
        let evidence: String
        if let observation = result.observation, observation.outcome == .partial {
            evidence = observation.facts.map(\.value).joined(separator:" ")
        } else {
            evidence = "From " + scope.app.name + " · “" + result.excerpts.joined(separator:"” · “") + "”"
        }
        phoneResult = result.observation
        progress(evidence,code:"screen excerpts")
    }

    // Only evidence and task-bound inputs vary. Every app follows the same
    // observe, propose, revalidate and dispatch loop, with or without images.
    private func navigate(_ scope:GeneralRequest,reader:Session,visual:Bool,
                          preview:PhoneApp? = nil, route:RoutePreview? = nil,
                          catalog:PickupCatalog? = nil) async throws -> NavigationResult {
        let app = scope.app
        let isFare = preview != nil
        var result = NavigationResult()
        let provider = PhoneApp.allCases.first { $0.bundle == app.bundle }
        let appNote = provider.flatMap { AppKnowledge.note(for:$0) }
        let request:QuoteRequest?
        if let preview, let route, activeEngine == .sol {
            request = QuoteRequest(product:preview.standardProduct,route:route,catalog:catalog)
        } else { request = nil }
        var planner = GeneralAgent(goal:scope.goal,app:app.name,preview:isFare,hasImage:visual,appNote:appNote,
                                   effect:scope.effect,search:scope.search,earlier:scope.earlier,context:scope.context,quote:request)
        var recheckedQuote = false, retriedObservation = false
        let extended = isFare || scope.effect != .browse
        let deadline = ContinuousClock.now.advanced(by:.seconds(extended ? 83 : 33))
        func check() throws {
            try Task.checkCancellation()
            guard !reader.cancelled, ContinuousClock.now < deadline else { throw CancellationError() }
            if let preview {
                guard preview.ride, app.bundle == preview.bundle, expires > Date(),
                      allowed.isSuperset(of:[preview,.maps]) else { throw CancellationError() }
            }
        }
        try check()
        if let route {
            let status = await offMain { reader.observe(app.bundle,name:route.pickup.name,query:route.dropoff.name) }
            guard isFare, status.hasPrefix("preview.") || status.hasPrefix("bound:"),
                  await offMain({ reader.startPreview(app.bundle,route:route.previewFields) }) else {
                throw LiveIssue("Couldn’t verify the foreground ride app. I stopped.")
            }
        }
        // A banner can briefly obscure the app. Wait only for observations,
        // never inside dispatch. Every read still requires the same sole
        // foreground process and live session. Prompts stop immediately.
        func readPage() async throws -> [String:Any] {
            try check()
            var raw = await offMain { reader.readIndexed(app.bundle) }
            for attempt in 0..<20 {
                let issue = raw["error"] as? String
                let focus = issue == "focus" && isFare
                guard focus || (issue == "transition" && attempt < 3) else { break }
                try await Task.sleep(for:.milliseconds(focus ? 650 : 350))
                try check()
                raw = await offMain { reader.readIndexed(app.bundle) }
            }
            return raw
        }
        var unstable = 0
        var beforeDispatch:AgentPage?
        // Map animations routinely outlast a normal page transition.
        // Retry observation only. Never dispatch against a moving target.
        let frameBudget = isFare ? 10 : 4
        for _ in 0..<(planner.limit + frameBudget) {
            let raw = try await readPage()
            guard var page = AgentPage(app:app.name,snapshot:raw,preview:isFare,withImage:visual) else {
                // An unsupported layout is local to this preview. The caller
                // must return to our app before checking another provider.
                // Foreground loss, prompts and uncertain dispatch still stop.
                if isFare, raw["error"] as? String == "unsupported" {
                    result.trace.append("unsupported preview")
                    break
                }
                throw LiveIssue("I couldn’t safely read the visible screen in " + app.name + ".")
            }
            #if DEBUG
            if diagnostic && !isFare {
                let labels = Set((1...60).map { "Trail \($0) · Elevation \($0 * 11) m" } + ["Scroll up","Scroll down"])
                guard app.bundle == Bundle.main.bundleIdentifier, !visual,
                      page.rows.contains(where:{ !$0.isScroll && labels.contains($0.text) }) else {
                    throw LiveIssue("Missing fictional entries.")
                }
                page = AgentPage(app:app.name,rows:page.rows.map {
                    labels.contains($0.text) ? $0 : AgentRow("",enabled:false)
                })
            }
            #endif
            try check()
            if let prior = beforeDispatch {
                if page == prior { planner.record(.noEffect) }
                beforeDispatch = nil
            }
            let observation = ScreenObservation(id:UUID(),task:activeID,bundle:app.bundle,capturedAt:.now,hasImage:visual)
            result.locationPicker = raw["locationPicker"] as? Bool == true
            let engine:any ChatInference
            if visual {
                guard activeEngine == .sol, shareScreens else { throw CancellationError() }
                guard let frame = await offMain({ reader.fullScreen(app.bundle) }) else {
                    unstable += 1
                    if unstable >= frameBudget { result.trace.append("unstable frame"); break }
                    try await Task.sleep(for:.milliseconds(450))
                    continue
                }
                engine = SolScreen(image:frame,priorChooser:planner.priorChooser(for:observation))
            } else if !isFare {
                engine = SolRunner.shared
            } else {
                engine = inference ?? AppleNavigation()
            }
            unstable = 0
            try check()
            progress("Checking " + app.name + "…",code:app.name + " preview " + result.trace.joined(separator:" "))
            let step:AgentStep
            do {
                step = try await planner.decide(page,using:engine,observation:observation)
            } catch let issue as LiveIssue where issue == .solConnection && !retriedObservation {
                // No proposal reached the driver. Reobserve once without
                // resending any input from the previous iteration.
                retriedObservation = true
                try check()
                try await Task.sleep(for:.milliseconds(650))
                continue
            } catch {
                try check()
                guard isFare else { throw error }
                result.modelUnavailable = true
                result.trace.append("model unavailable")
                break
            }
            try check()
            switch step {
            case .input(let index,let grant,let replace):
                let outcome = try await DirectInput.run(page:page,index:index,grant:grant,replace:replace,bind:{
                    try check()
                    let status = await offMain { reader.bindInteraction(grant.input,row:index,bundle:app.bundle) }
                    return status == "bound" ? .verified : ToolOutcome(driver:status)
                },read:{
                    try check()
                    let current = await offMain { reader.readIndexed(app.bundle) }
                    try check()
                    return AgentPage(app:app.name,snapshot:current)
                },send:{ id in
                    try check()
                    let result = ToolOutcome(driver:await offMain { reader.navigateIndexed(app.bundle,row:id) })
                    if result == .sent {
                        // Never convert a cancellation after dispatch into a retry.
                        do { try await Task.sleep(for:.milliseconds(850)) }
                        catch { return .uncertain }
                    }
                    return result
                })
                planner.didInput(grant,outcome:outcome)
                sentValues.formUnion(planner.consumed)
                if outcome == .uncertain {
                    let first = await offMain { reader.readIndexed(app.bundle) }
                    let second = await offMain { reader.readIndexed(app.bundle) }
                    if (first as NSDictionary).isEqual(to:second),
                       let fresh = AgentPage(app:app.name,snapshot:second),
                       let fact = DirectInput.observedValue(on:fresh,original:page.rows[index],grant:grant) {
                        let warning = "I couldn’t confirm the input. No further action was taken."
                        result.excerpts = [fact.value]
                        result.observation = .init(.partial,[.init(app.name,warning),fact],required:[warning])
                        return result
                    }
                    throw UncertainInput(app:app.name)
                }
                record("Input in " + app.name + " · " + outcome.rawValue)
                continue
            case .capture(let ids):
                let fresh = await offMain { reader.readIndexed(app.bundle) }
                try check()
                guard (raw as NSDictionary).isEqual(to:fresh) else { planner.record(.stale); continue }
                planner.didCapture(page,citing:ids,observation:observation)
                record("Rechecked supporting evidence in " + app.name)
                continue
            case .wait:
                result.trace.append("wait")
                try await Task.sleep(for:.milliseconds(850))
            case .navigate(let index):
                // Session consumes the original observation and rechecks the
                // entire native page twice, including the hit under the target.
                let kind = page.rows[index].navigation ?? "blocked"
                if kind == "startTimer" { clockStartPending = true }
                let outcome = ToolOutcome(driver:await offMain { reader.navigateIndexed(app.bundle,row:index) })
                planner.record(outcome)
                result.trace.append(kind + " " + outcome.rawValue)
                switch outcome {
                case .stale,.denied,.blocked:
                    if kind == "startTimer" { clockStartPending = false }
                    record("No input sent in " + app.name + " · " + outcome.rawValue)
                    continue
                case .noEffect: continue
                case .sent,.verified,.uncertain: break
                }
                if kind == "startTimer" {
                    guard case .clockTimer(let timer) = scope.effect, provider == .clock else {
                        throw IntentGate.unsupported
                    }
                    let start = ProcessInfo.processInfo.systemUptime
                    func sample() async throws -> (ClockCountdown,TimeInterval) {
                        try check()
                        let snapshot = await offMain { reader.readIndexed(app.bundle) }
                        try check()
                        guard let page = AgentPage(app:app.name,snapshot:snapshot), let reading = ClockCountdown(page)
                        else { throw IntentGate.unsupported }
                        return (reading,ProcessInfo.processInfo.systemUptime-start)
                    }
                    try await Task.sleep(for:.milliseconds(850))
                    let first = try await sample()
                    try await Task.sleep(for:.milliseconds(1250))
                    let second = try await sample()
                    guard second.0.verifies(timer,after:first.0,firstElapsed:first.1,elapsed:second.1) else {
                        throw IntentGate.unsupported
                    }
                    clockStartPending = false
                    record("Verified the requested duration and a decreasing countdown in Clock")
                    result.countdown = second.0
                    return result
                }
                let locationOnly = page.rows[index].locationOnly
                if outcome == .uncertain {
                    // No further dispatch, even if the screen looks unchanged.
                    try await Task.sleep(for:.milliseconds(900))
                    _ = await offMain { reader.readIndexed(app.bundle) }
                    throw UncertainInput(app:app.name)
                }
                beforeDispatch = page
                planner.didSend(page.rows[index],on:page,at:observation,image:(engine as? SolScreen)?.image)
                sentValues.formUnion(planner.consumed)
                switch kind {
                case "scrollDown": record("Scrolled down")
                case "scrollUp": record("Scrolled up")
                case "swipeLeft","swipeRight": record(page.rows[index].text)
                case "adjust": record("Verified the new picker value in " + app.name)
                case "clearField": record("Cleared the previous text in " + app.name)
                case "type":
                    record("Sent the approved text to " + app.name)
                case "tap" where page.rows[index].binding == "result":
                    record("Tapped a matching search result in " + app.name)
                case "tap" where page.rows[index].binding == "target":
                    record("Tapped the approved control in " + app.name)
                case "focus": record("Focused a field in " + app.name)
                case "back": record("Went back in " + app.name)
                case "tab": record("Switched tabs in " + app.name)
                default: record(locationOnly ? "Selected the pickup spot for a preview in " + app.name : "Tapped a verified control in " + app.name)
                }
                try await Task.sleep(for:.milliseconds(kind == "type" || kind == "back" ? 1700 : 900))
            case .finish(let ids):
                let fresh = try await readPage()
                try check()
                if let route, let preview, let price = planner.fare {
                    guard let second = AgentPage(app:app.name,snapshot:fresh,preview:true) else {
                        throw LiveIssue("I couldn’t recheck the foreground screen.")
                    }
                    if request != nil {
                        // Visual-only prices can refresh while Sol is reading a
                        // cached screen. A changed amount invalidates the read.
                        // OCR never selects a fare or promotes an observation.
                        var changed = false
                        if let visual = engine as? SolScreen, planner.quoteClaim?.region.isEmpty == false,
                           !ids.contains(where:{ IntentGate.containsWord(price,in:page.rows[$0].text) }) {
                            changed = await offMain {
                                guard let current = reader.fullScreen(app.bundle) else { return true }
                                return Self.priceDisappeared(price,from:visual.image,to:current)
                            }
                            try check()
                        }
                        if !changed, let claim = planner.quoteClaim,
                           let quote = FareRow.assess(claim,amount:price,provider:preview,route:route,
                                                     catalog:catalog,task:activeID,observation:observation,
                                                     page:page,fresh:second,citing:ids,now:.now,supporting:planner.supporting) {
                            result.quote = quote
                        } else if !recheckedQuote {
                            recheckedQuote = true
                            planner.record(.stale,reason:"Reinspect the fare. Cite the current product, price and ordered stops or identify uncertainty.")
                            record("Rechecking changed or incomplete evidence in " + app.name)
                            continue
                        } else {
                            result.quote = FareRow(provider:preview,amount:nil,verified:false,
                                                   note:"Couldn’t confirm the current fare and stops",observed:observation.capturedAt)
                        }
                        return result
                    }
                    result.amount = price
                    result.trace.append(visual ? "visual fare" : "text fare")
                    func evidence(_ page:AgentPage) -> (reading:RideReading,site:PickupCatalog.Match?)? {
                        RideReading.preview(rows:page.rows,route:route,product:preview.standardProduct,
                                            singleProduct:preview.singleProduct,amount:price,catalog:catalog)
                    }
                    if let first = evidence(page), let next = evidence(second), first.site?.label == next.site?.label {
                        result.evidence = next
                        result.trace.append("shared evidence")
                    }
                } else {
                    guard !isFare, let current = AgentPage(app:app.name,snapshot:fresh,withImage:visual) else { throw IntentGate.unsupported }
                    if (raw as NSDictionary).isEqual(to:fresh) {
                        result.excerpts = ids.map { page.rows[$0].text }
                        if let fact = planner.visualFact, fact.observation == observation {
                            result.excerpts = [fact.subject + " · " + fact.value]
                        }
                        result.observation = planner.observation(current,citing:ids,observation:observation)
                    } else if provider == .clock, let before = ClockCountdown(page), let after = ClockCountdown(current),
                              before.seconds > after.seconds, before.seconds - after.seconds < 35,
                              ids.contains(where:{ page.rows[$0].text == before.excerpt }) {
                        result.excerpts = [after.excerpt,"Pause"]
                        result.observation = .init(.observed,[.init("Clock","Running countdown at " + after.excerpt + " with Pause visible.")],receipt:.screen)
                    } else {
                        planner.record(.stale)
                        continue
                    }
                }
                return result
            case .ask, .stop:
                if !isFare, case .ask(let question) = step {
                    let policy:TaskScope?
                    if case .task(let current) = scope.effect { policy = current } else { policy = nil }
                    throw Clarification(pending:PendingQuestion(goal:scope.goal,question:question,app:app,
                                                                consumed:scope.priorInputs.union(planner.consumed),approved:policy?.sources ?? [],
                                                                search:planner.lastSearch,captured:planner.captured,
                                                                criteria:policy?.criteria ?? []))
                }
                result.trace.append(planner.rejected ? "rejected" : step == .stop ? "stop" : "ask")
                return result
            }
        }
        return result
    }
    #endif

    private func observe(_ apps: [PhoneApp], place: Place?, route: RoutePreview? = nil,catalog:PickupCatalog? = nil) async throws {
        guard UIApplication.shared.applicationState == .active, Set(apps).isSubset(of:allowed) else {
            throw LiveIssue("Return to ios-use to start a new task.")
        }
        try Task.checkCancellation()
        #if targetEnvironment(simulator)
        throw LiveIssue("Opening and verifying other apps requires a physical iPhone.")
        #else
        var visual = false
        if route != nil, activeEngine == .sol, !diagnostic {
            visual = try screenSharing()
        }
        try await withSession { reader in
            try await inspectApps(apps,place:place,route:route,catalog:catalog,reader:reader,visual:visual)
        }
        #endif
    }

    #if !targetEnvironment(simulator)
    nonisolated private static func priceDisappeared(_ price:String,from first:Data,to second:Data) -> Bool {
        func amounts(_ image:Data) -> Set<String> {
            let request = VNRecognizeTextRequest()
            request.usesLanguageCorrection = false
            guard (try? VNImageRequestHandler(data:image,options:[:]).perform([request])) != nil else { return [] }
            let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            return Set(lines.flatMap { $0.matches(of:#/[$][0-9]{1,4}[.][0-9]{2}/#).map { String($0.output) } })
        }
        let latest = amounts(second)
        return !latest.contains(price) && amounts(first).contains(price)
    }

    private func navigateTabs(goal:String,engine:any ChatInference) async throws -> (label:String,recovered:Bool,visual:Bool) {
        var move = TabNavigation(goal:goal)
        let bundle = PhoneApp.clock.bundle
        let localVision = engine as? QwenRunner
        let canSee = await localVision?.visionAvailable() == true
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
            guard let localVision,let bytes=crop,let tabs=reference,UIApplication.shared.applicationState == .active else { break }
            progress("Reviewing the tab strip locally…",code:"tab vision")
            record("Qwen vision · Review the tab strip and accessibility labels on device")
            let (instructions,input) = try move.prompt(tabs)
            let data = try await localVision.reply(.evidence,instructions:instructions,input:input,image:bytes)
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

    #endif
}

// Provider-specific preview checks and fallback readers.
#if !targetEnvironment(simulator)
extension LiveAgent {
    private func inspectApps(_ apps:[PhoneApp],place:Place?,route:RoutePreview?,catalog:PickupCatalog?,reader:Session,visual:Bool) async throws {
        progress("ios-use is requesting automation access…",code:"authorizing")
        let threeProviders = route != nil && apps.count == 3
        // Live diagnostics never opt into sending screen content to a model.
        let guided = route != nil && !readExisting && !(diagnostic && activeEngine == .sol)
        let auth = await offMain { guided ? reader.beginGuidedPreview() : reader.beginComparison(threeProviders) }
        guard auth.isEmpty else { throw LiveIssue(auth) }
        try await Task.sleep(for:.milliseconds(350))
        // iOS may briefly deactivate the app for the automation notice.
        for _ in 0..<12 where UIApplication.shared.applicationState == .inactive && !reader.cancelled {
            try await Task.sleep(for:.milliseconds(150))
        }
        guard !reader.cancelled, UIApplication.shared.applicationState == .active else { throw LiveIssue("ios-use lost focus before launch.") }
        var pages = [Observation]()
        var last = ""
        var codes = [String]()
        // Start with apps needing interactive search so prefills stay fresh.
        let order = try guided ? apps.sorted { lhs,rhs in
            try route?.prefill(lhs) == nil && route?.prefill(rhs) != nil
        } : apps
        for app in order {
            try Task.checkCancellation()
            guard allowed.contains(app), !reader.cancelled else { throw CancellationError() }
            progress("Opening " + app.rawValue + "…",code:"opening " + app.rawValue)
            let link = readExisting ? nil : try route?.prefill(app)
            if let url = link {
                guard expires > Date(), allowed.contains(.maps),
                      UIApplication.shared.applicationState == .active else { throw LiveIssue("The route expired.") }
                try Task.checkCancellation()
                if !(await UIApplication.shared.open(url, options:[.universalLinksOnly:true])) {
                    guard UIApplication.shared.applicationState == .active else { throw LiveIssue("Unexpected app change.") }
                    if guided, await offMain({ reader.launchReader(app.bundle) }) {
                        record("Opened the app without a route link")
                    } else {
                        fareRows.append(FareRow(provider:app,amount:nil,verified:false,note:"Route link unavailable",observed:.now))
                        codes.append(app.rawValue + " link rejected")
                        continue
                    }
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
            // A live-origin link can briefly display the previous route
            // before the provider obtains its own location fix.
            let currentLink = link != nil && (route?.usesCurrentPickup == true || route?.pickup.shortTitle != nil || route?.pickup.entrance != nil)
            try await Task.sleep(for:.milliseconds(currentLink ? 3800 : route == nil ? 1100 : 2000))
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
                        report(message,code:"stopped " + app.rawValue + " " + (["focus","complex","unreadable","prompt"].first { $0 == raw["error"] as? String } ?? "other"),outcome:.unverified,source:app.rawValue)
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
            var preview:NavigationResult?
            if guided, let route {
                let pickupGoal = route.usesCurrentPickup ? """
                The phone located the user at \(route.pickup.name). In the editor leave the current pickup alone.
                The fare screen can display the actual pickup as a venue, a mapped alias at the same address,
                or Current location. Any of these identifies the origin. Use the matching name from quoteRequest
                in quote.pickup. No particular wording or setting is required. Reject a different location.
                """ : "Pickup: " + route.pickup.name + ", " + route.pickup.address + "."
                let goal = """
                Preview the current \(app.fareTitle) estimate. \(pickupGoal)
                Destination: \(route.dropoff.name), \(route.dropoff.address). Search only for those two places.
                \(route.dropoff.confirmedStreet.map { "Maps confirmed the exact destination pin at " + $0 + ". A matching numbered address identifies this destination even if the app omits its name. Use the requested destination name in quote.dropoff." } ?? "")
                Maps also reports this end of the site's address range: \(route.dropoff.nearbyVenueStreet ?? "none").
                For search suggestions only select the requested place. A separate store, café or other
                facility sharing the address is a different place.
                In the final itinerary, identify the actual landmarks in order. A provider may add or omit
                the category of a place. If the names identify both landmarks, missing street addresses
                alone do not make the trip uncertain. Keep the canonical quoteRequest names in the claim.
                Maps pickup category: \(route.pickup.category ?? "unknown"). Maps destination category: \(route.dropoff.category ?? "unknown").
                Same-building pickup names checked in Maps: \(catalog?.entries.map(\.label).joined(separator:", ") ?? "").
                \(route.pickup.entrance.map { "The requested shorter pickup title is " + $0.title + ". Maps also places this venue on " + ($0.nearbyStreet ?? "its listed street") + ". An entrance or intersection can represent the same venue when the exact title matches. Check the final itinerary." } ?? "")
                """
                let constraints = activeEngine == .sol ? "\nOriginal request for trip constraints: " + question : ""
                let scope = GeneralRequest(app:InstalledApp(name:app.rawValue,bundle:app.bundle),goal:goal + constraints)
                do {
                    preview = try await navigate(scope,reader:reader,visual:visual,preview:app,route:route,catalog:catalog)
                } catch {
                    _ = await offMain { reader.returnToReader() }
                    throw error
                }
                codes += preview?.trace ?? []
            }
            var feedback = Feedback()
            let checkRoute = route != nil
            let name = route?.pickup.name ?? place?.name ?? ""
            let query = route?.dropoff.name ?? searchTerm
            // Sol already saw the full observation and the driver rechecked
            // the foreground. Only offline or unavailable engines need the
            // independent fallback reader.
            let semantic = guided && activeEngine == .sol && preview?.modelUnavailable == false
            while !semantic && feedback.result == .wait {
                try Task.checkCancellation()
                guard !reader.cancelled else { throw CancellationError() }
                record("Read " + app.rawValue + " • observation " + String(feedback.attempts + 1))
                last = await offMain { reader.observe(app.bundle,name:name,query:query) }
                try Task.checkCancellation()
                if feedback.accept(last,confirmingPlace:place != nil,checkingRoute:checkRoute,stopOnEmpty:checkRoute) == .wait {
                    try await Task.sleep(for:.milliseconds(checkRoute ? 560 : 450))
                }
            }
            guard feedback.result != .stop else {
                let message = last == "prompt" ? "An alert or sign-in needs your attention." :
                    (last == "focus" ? "The expected app was not the only foreground app." : "The screen could not be verified.")
                report(message,code:codes.joined(separator:" / ") + " stopped " + app.rawValue + " " + last,outcome:.unverified,source:app.rawValue)
                return
            }
            if route != nil {
                let row:FareRow
                if semantic {
                    row = preview?.quote ?? FareRow(provider:app,amount:nil,verified:false,
                        note:preview?.locationPicker == true ? "Stopped at pickup selection" : "No clear fare for these stops",observed:.now)
                    let label = row.verified ? "Corroborated the fare and stops" :
                        row.isObservation ? "Read the fare and stops from the screen" : row.note
                    record(app.rawValue + " • " + label)
                    codes.append(app.rawValue + (row.verified ? " corroborated" : row.isObservation ? " observed" : " uncertain"))
                } else {
                    var reading = RideReading(last,feedback:feedback)
                    if let evidence = preview?.evidence, !reading.matched,
                       reading.amount == nil || reading.amount == evidence.reading.amount {
                        reading = evidence.reading
                    }
                    codes.append(app.rawValue + " " + reading.category)
                    let verified = reading.matched && reading.amount != nil
                    var note = verified ? "Both stops verified" : "No confirmed fare for these stops"
                    if verified && app.singleProduct { note = "Landmarks verified · may include walking" }
                    if verified, let site = preview?.evidence?.site {
                        note = site.name + " · same address, about " + String(site.meters) + " m away"
                    }
                    let local = FareRow(provider:app,amount:reading.amount,verified:verified,note:note,observed:.now)
                    row = preview?.amount.map { local.checked(against:$0) } ?? local
                    record(app.rawValue + " • " + row.note)
                }
                fareRows.append(row)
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
                report("Opened the app, but could not verify the result. Check it before continuing.",code:"partial " + app.rawValue + " " + last,outcome:.partial,source:app.rawValue)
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
        if let route {
            await closeSession(reader)
            fareRows.sort { (apps.firstIndex(of:$0.provider) ?? apps.count) < (apps.firstIndex(of:$1.provider) ?? apps.count) }
            record("Check matching stops, standard fare and observation time")
            let checkedAt = Date.now
            let now = checkedAt.timeIntervalSinceReferenceDate
            let samples = FareSample.samples(fareRows,task:activeID,route:route,now:checkedAt)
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
                answered = samples.count == 1
                summary = answered ? "Route estimate from the app." : "I couldn’t confirm the fare for both stops."
            } else {
                let found = fareRows.filter { $0.amount != nil }.count
                summary = "Found " + String(found) + " of " + String(apps.count) + " estimates. Too little comparable evidence to name the cheapest."
            }
            let outcome = comparison != nil ? "all compared" : "no overall ranking"
            phoneResult = .fares(fareRows,summary:summary,complete:answered,route:route,now:checkedAt,task:activeID)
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
            var evidence = [PhoneResult.Fact]()
            for page in pages {
                try Task.checkCancellation()
                record("Select evidence from " + page.app.rawValue)
                let selected = front ? try await readEvidence(request,from:page) : nil
                try Task.checkCancellation()
                if let selected, !selected.isEmpty {
                    evidence += selected.map { .init(page.app.rawValue,$0) }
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
                    evidence.append(.init(page.app.rawValue,"No matching evidence on this screen."))
                    steps.append(page.app.rawValue + " • No matching evidence on this screen.")
                }
            }
            answered = hits == pages.count
            phoneResult = PhoneResult(answered ? .observed : hits == 0 ? .unverified : .partial,evidence,receipt:.screen)
            progress(answered ? (directAnswer ?? "Here’s what I found.") : "I couldn’t verify the answer on the visible screen.",code:"pages \(pages.count) front \(front) selected \(hits)" + quality)
            return
        }
        _ = await offMain { reader.returnToReader() }
        answered = true
        report(apps.contains(where: \.ride) ? "Read-only check complete. No verified fares to compare." :
                    (place == nil ? "Screen checked." : "Verified in Maps • " + (place?.name ?? "")),
                 code:"observed " + apps.map(\.rawValue).joined(separator:",") + " " + last,
                 outcome:place == nil ? .observed : .verified,source:apps.map(\.rawValue).joined(separator:", "),receipt:place == nil ? .screen : .places)
    }
}
#endif

// Development-only probes and fixture launchers.
#if DEBUG
extension LiveAgent {
    #if !targetEnvironment(simulator)
    // Local-only by default. --with-sol uses the production loop on fictional entries.
    func scrollTest() {
        guard !busy, let bundle = Bundle.main.bundleIdentifier else { return }
        diagnostic = true
        request = "Check native scrolling"
        perform {
            try await Task.sleep(for:.seconds(1))
            try await self.withSession { reader in
                self.progress("Checking list…",code:"scroll begin")
                let auth = await self.offMain { reader.begin() }
                guard auth.isEmpty else { throw LiveIssue(auth) }
                try await Task.sleep(for:.milliseconds(600))
                guard await self.offMain({ reader.attachScrollFixture() }) else { throw LiveIssue("Fixture focus unavailable.") }
                func read() async throws -> AgentPage {
                    try await Task.sleep(for:.milliseconds(900))
                    let raw = await self.offMain { reader.readIndexed(bundle) }
                    guard let page = AgentPage(app:"Trails",snapshot:raw) else {
                        throw LiveIssue("No list · " + (raw["error"] as? String ?? "empty"))
                    }
                    return page
                }
                var page = try await read()
                if CommandLine.arguments.contains("--with-sol") {
                    let target = "Trail 22 · Elevation 242 m"
                    guard !page.rows.contains(where:{ $0.text == target }) else { throw LiveIssue("Target already visible.") }
                    let scope = GeneralRequest(app:InstalledApp(name:"Trails",bundle:bundle),goal:"What is the elevation of Trail 22?")
                    try await self.explore(scope,reader:reader)
                    let moves = self.calls.filter { $0 == "Scrolled down" }.count
                    guard self.answered, moves > 0, self.status.contains(target) else { throw LiveIssue("Unverified scroll answer.") }
                    self.progress("Verified the offscreen result.",code:"Sol scroll passed · moves " + String(moves))
                    return
                }
                for direction in ["scrollDown","scrollUp"] {
                    guard let row = page.rows.firstIndex(where:{ $0.isScroll && $0.navigation == direction }) else {
                        let counts = [page.rows.count,page.rows.filter { $0.role == "cell" }.count].map(String.init).joined(separator:"/")
                        throw LiveIssue("No eligible " + direction + ". " + counts)
                    }
                    let result = await self.offMain { reader.navigateIndexed(bundle,row:row) }
                    guard result == "sent" else { throw LiveIssue("Scroll declined · " + result) }
                    let updated = try await read()
                    let moved = page.rows.filter { old in
                        guard old.text.hasPrefix("Trail "), let before = old.position?[1],
                              let after = updated.rows.first(where:{ $0.text == old.text && $0.role == old.role })?.position?[1] else { return false }
                        return direction == "scrollDown" ? before - after > 60 : after - before > 60
                    }
                    guard Set(moved.map(\.text)).count >= 2 else { throw LiveIssue("Couldn’t verify " + direction + ".") }
                    page = updated
                }
                self.progress("Verified scrolling in both directions.",code:"scroll passed")
            }
        }
    }

    // Check native controls with no network requests or private labels in the report.
    func indexedTest() {
        guard !busy else { return }
        diagnostic = true
        request = "Test native navigation in Clock"
        perform {
            try await Task.sleep(for:.seconds(1))
            let clock = try InstalledApp.resolve("Clock",in:InstalledApp.catalog())
            guard clock.bundle == PhoneApp.clock.bundle else { throw IntentGate.unsupported }
            try await self.withIndexedApp(clock) { reader in
                func snapshot() async throws -> AgentPage {
                    try await Task.sleep(for:.milliseconds(950))
                    let raw = await self.offMain { reader.readIndexed(clock.bundle) }
                    guard let page = AgentPage(app:clock.name,snapshot:raw) else { throw LiveIssue("No indexed page.") }
                    return page
                }
                do {
                    var page = try await snapshot()
                    // The Timers editor disables general navigation. Only the
                    // dedicated Clock tool may establish the test's starting view.
                    if page.rows.contains(where:{ $0.selected && $0.text == "Timers" }) {
                        let source = try TabNavigation.read(await self.offMain { reader.readPage(clock.bundle) })
                        guard source.contains(where:{ $0.selected && $0.label == "Timers" }),
                              await self.offMain({ reader.selectTab(clock.bundle,title:"Stopwatch") }) == "sent" else {
                            throw LiveIssue("Couldn’t establish a starting view.")
                        }
                        page = try await snapshot()
                    }
                    let tabs = page.rows.filter { $0.role == "tab" }
                    let choices = tabs.filter { $0.navigation == "tab" }
                    guard let previous = tabs.first(where:{ $0.selected }),
                          let next = choices.first(where:{ ["Stopwatch","World Clock"].contains($0.text) }) else {
                        throw LiveIssue("Tabs / selected / eligible · \(tabs.count) / \(tabs.filter(\.selected).count) / \(choices.count)")
                    }
                    for tab in [next,previous] {
                        guard let row = page.rows.firstIndex(where:{ $0.text == tab.text && $0.navigation == "tab" }) else {
                            throw LiveIssue("Tab no longer available.")
                        }
                        let result = await self.offMain { reader.navigateIndexed(clock.bundle,row:row) }
                        guard result == "sent" else { throw LiveIssue("Navigation declined · " + result) }
                        page = try await snapshot()
                        guard page.rows.contains(where:{ $0.role == "tab" && $0.text == tab.text && $0.selected }) else {
                            let selected = page.rows.filter { $0.role == "tab" && $0.selected }
                            throw LiveIssue("Tab change unverified · selected \(selected.count) · restoring \(tab == previous)")
                        }
                    }
                } catch {
                    _ = await self.offMain { reader.returnToReader() }
                    throw error
                }
                _ = await self.offMain { reader.returnToReader() }
                self.progress("Changed and restored a tab in Clock.",code:"indexed navigation passed")
            }
        }
    }
    #endif

    func fareInputTest() {
        guard !busy else { return }
        diagnostic = true
        request = "Compare synthetic fare inputs"
        perform {
            let old = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
            defer { UIApplication.shared.isIdleTimerDisabled = old }
            self.progress("Checking fictional fare tiles…",code:"fare benchmark started")
            let scores = try await SolRunner.shared.compareFareInputs()
            try JSONEncoder().encode(scores).write(to:URL.documentsDirectory.appending(path:"fare-inputs.json"),options:.atomic)
            self.progress("Finished the comparison.",code:"fare benchmark complete")
        }
    }

    func contractTest(policies:Bool = false) {
        guard !busy else { return }
        diagnostic = true
        request = "Check Sol response formats"
        perform {
            self.progress("Checking response formats…",code:"Contract check starting")
            let summary:String
            if policies { summary = try await checkSolPolicies(using:SolRunner.shared) }
            else { summary = try await SolRunner.shared.checkContracts() }
            self.progress(summary,code:summary)
        }
    }

    func interactionTest() {
        guard !busy else { return }
        diagnostic = true
        request = "Check Sol on fictional transit screens"
        perform {
            guard SolSession.connected else { throw SolSession.signIn }
            let old = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
            defer { UIApplication.shared.isIdleTimerDisabled = old }
            self.progress("Checking the fictional train request…",code:"Rail starting")
            do {
                let answer = try await checkComposedRequest(using:SolRunner.shared) { stage in
                    self.progress("Checking fictional controls…",code:stage)
                }
                self.progress(answer,code:"Rail passed")
            } catch {
                self.progress("Stopped the fictional transit check. " + error.localizedDescription,code:"Rail stopped")
            }
        }
    }

    func generalTest() {
        guard !busy else { return }
        diagnostic = true
        request = "Check navigation on fictional screens"
        perform {
            guard SolSession.connected else { throw SolSession.signIn }
            let old = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
            defer { UIApplication.shared.isIdleTimerDisabled = old }
            let report = try await GeneralBench.run(engine:SolRunner.shared) { current,total in
                await self.progress("Checking screen \(current) of \(total)…",code:"general case \(current)")
            }
            try JSONEncoder().encode(report).write(to:URL.documentsDirectory.appending(path:"general-benchmark.json"),options:.atomic)
            self.progress("Passed \(report.passed) of \(report.cases.count) scenarios.",code:"general benchmark complete")
        }
    }

    func solTest() {
        guard !busy else { return }
        diagnostic = true
        request = "Check Sol with fictional data"
        perform {
            guard self.chatEngine == .sol, let engine = self.inference, SolSession.connected else {
                throw SolSession.signIn
            }
            self.progress("Checking Sol planning…",code:"sol account ready")
            let job = try await DevicePlanner(engine:engine).plan("Check the weather",allowed:self.allowed)
            guard job == .inspect([.weather]) else { throw LiveIssue("Sol planning check failed.") }
            self.progress("Checking Sol navigation…",code:"sol planning passed")
            let menu = NavigationPlan(goal:"Where is my package?",missing:"Delivery time",
                                      options:[NextOption("Tracking",.inspect),NextOption("Reviews",.inspect)])
            guard try await menu.next(using:engine)?.label == "Tracking" else { throw LiveIssue("Sol navigation check failed.") }
            self.progress("Checking Sol evidence…",code:"sol navigation passed")
            let rows = ["Start","Remaining time 3 minutes","Help"].map { ScreenNode(role:"text",text:$0,frame:.zero,enabled:true) }
            let answer = try await ScreenReader(engine:engine).answer("How much time remains?",from:.init(app:.clock,rows:rows))
            guard answer.contains("Remaining time 3 minutes") else { throw LiveIssue("Sol evidence check failed.") }
            self.progress("Sol is ready. Planning, navigation and reading passed.",code:"sol checks passed")
        }
    }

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
        if city, let input = CommandLine.arguments.first(where: { $0.hasPrefix("--city-request=") }) {
            testEngine = activeEngine
            request = String(input.dropFirst("--city-request=".count))
        }
        readExisting = inspectOnly
        perform {
            self.record(self.activeEngine.trace)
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
            let pickup = try await self.resolve("Ferry Building, San Francisco",start:true)
            let dropoff = try await self.resolve("SFO",start:false)
            self.progress("Checking existing preview…",code:"read existing")
            try await self.observe([.uber],place:nil,route:RoutePreview(pickup:pickup,dropoff:dropoff))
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
}
#endif
