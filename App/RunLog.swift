import Foundation
import Network

enum Route: String, Codable {
    case wifi = "Wi-Fi", cellular = "Cellular", offline = "Offline", other = "Other", unknown = "Checking"
    init(_ path: NWPath) {
        if path.status == .unsatisfied { self = .offline }
        else if path.status != .satisfied { self = .unknown }
        else if path.usesInterfaceType(.wifi) { self = .wifi }
        else if path.usesInterfaceType(.cellular) && !path.usesInterfaceType(.wiredEthernet) && !path.usesInterfaceType(.other) { self = .cellular }
        else { self = .other }
    }
}

struct CheckRun: Codable, Identifiable {
    let id: UUID
    let date: Date
    let source: String
    let first: Bool
    let system: String
    var routes: [Route]
    var seconds: Double?
    var result: String
    var keys: Int
    var passed: Bool { result == "Verified 19" && keys == 5 && seconds != nil }
    var cellularPass: Bool { passed && source == "Button" && first && routes == [.cellular] }
    var connection: String {
        routes.isEmpty ? "Unknown" : routes.map(\.rawValue).joined(separator: " → ")
    }
    var outcome: String {
        if seconds == nil { return "Interrupted · " + result }
        return result
    }
}

struct RunLog {
    let file: URL
    static let local = RunLog(file: URL.documentsDirectory.appending(path:"checks.json"))
    func read() -> [CheckRun] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([CheckRun].self, from:data)) ?? []
    }

    func record(_ run: CheckRun) throws {
        var list = read().filter { $0.id != run.id }
        list.insert(run, at:0)
        let data = try JSONEncoder().encode(Array(list.prefix(12)))
        try data.write(to:file, options:[.atomic,.completeFileProtectionUntilFirstUserAuthentication])
        var target = file
        var options = URLResourceValues()
        options.isExcludedFromBackup = true
        try target.setResourceValues(options)
    }
}

// Passive network observation. Never opens a connection or records an address.
final class RouteObserver {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label:"ios-use.routes")
    private var current = Route.unknown
    private var trace: [Route] = []
    private var recording = false
    init(update: @escaping (Route) -> Void) {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            current = Route(path)
            if recording && trace.last != current { trace.append(current) }
            let value = current
            DispatchQueue.main.async { update(value) }
        }
        monitor.start(queue: queue)
    }
    func begin() -> [Route] {
        queue.sync {
            recording = true
            trace = [current]
            return trace
        }
    }
    func finish() -> [Route] {
        queue.sync {
            recording = false
            return trace
        }
    }
    deinit { monitor.cancel() }
}
