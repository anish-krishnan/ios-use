import Foundation

// Build together with App/RunLog.swift to use the same pass criteria as the app.
@main
enum CheckReport {
    static func main() {
        do { try report() }
        catch {
            print("Could not read a valid ios-use history. Check the local file and schema.")
            exit(1)
        }
    }

    private static func report() throws {
        guard CommandLine.arguments.count == 2 else {
            print("Usage: check-report <local checks.json>")
            exit(2)
        }
        let path = URL(fileURLWithPath: CommandLine.arguments[1])
        let data = try Data(contentsOf: path)
        let entries = try JSONDecoder().decode([CheckRun].self, from: data)
        guard Set(entries.map(\.id)).count == entries.count, entries.count <= 12,
              entries.allSatisfy({ (0...5).contains($0.keys) && ($0.seconds ?? 0) >= 0 }) else {
            print("Unexpected test history. No results counted.")
            exit(1)
        }
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd HH:mm:ss"
        print("Local time  |  Start  |  Launch  |  Network  |  Keys  |  Duration  |  Outcome")
        for item in entries.reversed() {
            let duration = item.seconds.map { String(format: "%.2f s", $0) } ?? "—"
            print([stamp.string(from: item.date), item.source, item.first ? "Fresh" : "Repeat",
                   item.connection, "\(item.keys)/5", duration, item.outcome].joined(separator: "  |  "))
        }
        let fresh = entries.filter { $0.source == "Button" && $0.first }
        let cell = fresh.filter { $0.routes == [.cellular] }
        let passed = cell.filter(\.cellularPass)
        let durations = passed.compactMap(\.seconds).sorted()
        print("\nFresh cellular checks passed: \(passed.count)/\(cell.count)")
        if let slowest = durations.last {
            let n = durations.count
            let median = (durations[n / 2] + durations[(n - 1) / 2]) / 2
            print(String(format: "Median %.2f s • Slowest %.2f s", median, slowest))
        }
        let offline = fresh.filter { $0.routes == [.offline] }
        print("Fresh offline checks passed: \(offline.filter(\.passed).count)/\(offline.count)")
        print("The phone owner must separately confirm USB, reboot and Airplane Mode conditions.")
    }
}
