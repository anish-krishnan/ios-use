import SwiftUI
import Combine

final class Trial: ObservableObject {
    @Published var step = 0
    @Published var busy = false
    @Published var route = Route.unknown
    @Published var history = RunLog.local.read()
    @Published var started = false
    private var observer: RouteObserver!
    init() {
        observer = RouteObserver { [weak self] in self?.route = $0 }
    }
    #if targetEnvironment(simulator)
    @Published var title = "Simulator  /  practice only"
    @Published var note = "Use the practice keypad to check the five buttons and result. Apple Calculator requires a physical iPhone."
    #else
    @Published var title = "Ready to test"
    @Published var note = "Read-only inspection checks the keypad layout twice. It sends no keys."
    private var driver: Session?
    private static func status(_ line: String) {
        let file = URL.documentsDirectory.appending(path: "last-run.txt")
        try? line.write(to: file, atomically: true, encoding: .utf8)
    }
    #endif

    func eraseHistory() {
        guard !busy else { return }
        for name in ["checks.json", "last-run.txt", "sample-check.txt", "live-check.txt"] {
            try? FileManager.default.removeItem(at: URL.documentsDirectory.appending(path:name))
        }
        history = RunLog.local.read()
    }

    func stop() {
        #if !targetEnvironment(simulator)
        driver?.cancelled = true
        note = "Stopping before the next key…"
        #endif
    }

    func start(supervised: Bool = false, inspect: Bool = true) {
        #if !targetEnvironment(simulator)
        guard !busy else { return }
        let initial = CheckRun(id:UUID(), date:Date(), source:inspect ? "Inspect" : (supervised ? "Mac" : "Button"),
                               first:!started, system:UIDevice.current.systemVersion,
                               routes:observer.begin(), result:"Starting", keys:0)
        started = true
        busy = true
        step = 0
        Self.status("Starting")
        let session = Session()
        driver = session
        let background = UIApplication.shared.beginBackgroundTask(withName: "ios-use · Inspect Calculator") { session.cancelled = true }
        let lock = NotificationCenter.default.addObserver(forName: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil, queue: .main) { _ in session.cancelled = true }
        let start = ProcessInfo.processInfo.systemUptime
        title = "Waiting for approval"
        note = "ios-use is requesting automation access. iOS may show “XCTest” on the passcode screen."
        let monitor = observer!
        DispatchQueue.global(qos: .userInitiated).async {
            var record = initial
            let report = Self.execute(session, inspect: inspect) { stage, presses in
                record.result = stage
                record.keys = presses
                try? RunLog.local.record(record)
                DispatchQueue.main.async { self.step = presses; self.title = stage }
            }
            let closed = session.finish()
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            record.seconds = elapsed
            record.routes = monitor.finish()
            record.result = report
            let saved = (try? RunLog.local.record(record)) != nil
            let line = String(format: "%.2fs ", elapsed) + report
            Self.status(line)
            DispatchQueue.main.async {
                self.driver = nil
                self.busy = false
                self.title = inspect ? "Read-only check" : (report == "Verified 19" ? "Verified 19" : "Test stopped")
                self.note = line + (closed ? "" : " · Couldn’t confirm that automation ended. Quit ios-use.") + (saved ? "" : " · Could not save this check.")
                self.history = RunLog.local.read()
                NotificationCenter.default.removeObserver(lock)
                if background != .invalid { UIApplication.shared.endBackgroundTask(background) }
            }
        }
        #endif
    }
    #if !targetEnvironment(simulator)
    private static func execute(_ session: Session, inspect: Bool, update: (String, Int) -> Void) -> String {
        var flow = Flow()
        update("Waiting for approval",0)
        let auth = session.begin()
        guard auth.isEmpty else { return auth }
        if session.cancelled { return Stop.cancelled.rawValue }
        update("Opening Calculator",0)
        let launch = session.openCalculator()
        guard launch.isEmpty else { return launch }
        if inspect { return "Read only · " + session.inspectCalculator() }
        update("Checking initial display",0)
        let ready = session.prepareStart()
        guard ready.isEmpty else { return ready }
        let until = ProcessInfo.processInfo.systemUptime + 12
        do {
            while ProcessInfo.processInfo.systemUptime < until {
                if session.cancelled { return Stop.cancelled.rawValue }
                update("Reading after step \(flow.index)",flow.index)
                let value = session.readDisplay()
                if session.cancelled { return Stop.cancelled.rawValue }
                if value.hasPrefix("!") { return "Step \(flow.index) · " + value.dropFirst() }
                guard let _ = try flow.next(Reading(display: value)) else { return "Verified 19" }
                if session.cancelled { return Stop.cancelled.rawValue }
                let press = session.pressNext()
                guard press.isEmpty else { return "Step \(flow.index) · " + press }
            }
        } catch let error as Stop { return "Step \(flow.index) · " + error.rawValue }
        catch { return "Test interrupted" }
        return "Time limit reached"
    }
    #endif
}
