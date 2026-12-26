import Foundation

// Each reference is a position in ONE observation. There is no device action type.
enum Destination: Equatable, Sendable {
    case page(String)
    case evidence(String, amount: Int? = nil, comparison: String? = nil)
    case prohibited
}

struct Item: Equatable, Sendable {
    let label: String
    let destination: Destination
    // Optional literal keys for identifying a specific record (e.g. a place and time).
    let required: [String]
    init(_ label: String, _ destination: Destination, requiring: [String] = []) {
        self.required = requiring
        self.label = label
        self.destination = destination
    }
}

extension Item {
    func matches(_ goal: String) -> Bool {
        required.allSatisfy { term in
            let pattern = "(?<![\\p{L}0-9])" + NSRegularExpression.escapedPattern(for: term) + "(?![\\p{L}0-9])"
            return goal.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }
}

struct Page: Equatable, Sendable {
    let title: String
    var items: [Item]
    var blocked = false
    init(_ title: String, _ items: [Item]) { self.title = title; self.items = items }
}

struct Menu: Sendable {
    let title: String
    let choices: [String]
}

protocol Selector: Sendable {
    func select(goal: String, menu: Menu) async throws -> [Int]
}

struct Finding: Equatable, Sendable {
    let source: String
    let text: String
    let amount: Int?
    let comparison: String?
}

struct Outcome: Sendable {
    var steps = [String]()
    var findings = [Finding]()
    var stop: String?
    var incomplete = false

    // Never name a lowest price when a source is missing or a basis differs.
    func minimum(in world: [String:Page]) -> String? {
        guard stop == nil, !incomplete, findings.count > 1, let basis = findings.first?.comparison,
              findings.allSatisfy({ $0.amount != nil && $0.comparison == basis }) else { return nil }
        let expected = world.values.flatMap(\.items).filter {
            if case let .evidence(_,_,key) = $0.destination { return key == basis }
            return false
        }
        let sorted = findings.sorted { ($0.amount ?? 0) < ($1.amount ?? 0) }
        guard sorted.count == expected.count, sorted[0].amount != sorted[1].amount else { return nil }
        return sorted[0].source
    }
}

enum Gate {
    static func check(_ ids: [Int], menu: Menu, original: Page, current: Page?) -> [Item]? {
        guard original == current, !original.blocked, !ids.isEmpty,
              original.items.map(\.label) == menu.choices, original.title == menu.title,
              Set(ids).count == ids.count, Set(menu.choices).count == menu.choices.count else { return nil }
        var accepted = [Item]()
        for id in ids {
            guard id > 0, id <= original.items.count else { return nil }
            let item = original.items[id - 1]
            guard item.destination != .prohibited else { return nil }
            accepted.append(item)
        }
        return accepted
    }
}

struct Explorer: Sendable {
    let selector: any Selector
    let limit: Int
    init(_ selector: any Selector, limit: Int = 8) {
        self.selector = selector
        self.limit = limit
    }

    func explore(_ request: String, disabled: Set<String> = [],
                 status: @Sendable (String) async -> Void = { _ in },
                 read: @Sendable (String) -> Page?) async -> Outcome {
        let goal = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !goal.isEmpty, goal.count <= 400 else { return Outcome(stop: "Enter a request of 1 to 400 characters.") }
        let deadline = ContinuousClock.now.advanced(by: .seconds(45))
        var todo = ["home"]
        var seen = Set<String>()
        var output = Outcome()
        func stopped(_ reason: String) -> Outcome {
            var result = output
            result.stop = reason
            return result
        }
        while !todo.isEmpty {
            if Task.isCancelled { return stopped("Cancelled.") }
            guard seen.count < limit, ContinuousClock.now < deadline else { return stopped("Exploration limit reached.") }
            let key = todo.removeFirst()
            guard !disabled.contains(key) else { return stopped("Source disabled.") }
            guard seen.insert(key).inserted, let page = read(key), !page.blocked,
                  (1...12).contains(page.items.count) else { return stopped("Page missing, repeated or blocked.") }
            // Only show the model navigation and reading options. Retain the original positions.
            let visible = page.items.enumerated().filter { pair in
                guard pair.element.matches(goal) else { return false }
                switch pair.element.destination {
                case .prohibited: return false
                case .page(let next): return !disabled.contains(next)
                case .evidence: return true
                }
            }
            let menu = Menu(title: page.title, choices: visible.map { $0.element.label })
            guard !visible.isEmpty else { output.incomplete = true; continue }
            await status(page.title)
            if Task.isCancelled { return stopped("Cancelled.") }
            let choices: [Int]
            do {
                choices = try await selector.select(goal: goal, menu: menu)
            } catch is CancellationError {
                return stopped("Cancelled.")
            } catch let error as LocalModelIssue {
                return stopped(error.message)
            } catch {
                return stopped("The local model could not complete this request.")
            }
            if Task.isCancelled { return stopped("Cancelled.") }
            guard ContinuousClock.now < deadline else { return stopped("Time limit reached.") }
            if choices.isEmpty { output.incomplete = true; continue }
            let ids = choices.compactMap { i in (1...visible.count).contains(i) ? visible[i-1].offset + 1 : nil }
            let full = Menu(title: page.title, choices: page.items.map(\.label))
            guard ids.count == choices.count,
                  let selected = Gate.check(ids, menu: full, original: page, current: read(key)) else {
                return stopped("Invalid choice or changed page.")
            }
            for item in selected {
                // Never show a guessed record if its identifying facts are absent.
                guard item.matches(goal) else { output.incomplete = true; continue }
                output.steps.append(page.title + " → " + item.label)
                switch item.destination {
                case let .page(next):
                    guard !disabled.contains(next) else { return stopped("Source disabled.") }
                    todo.append(next)
                case let .evidence(text, amount, comparison):
                    output.findings.append(Finding(source: page.title, text: text, amount: amount, comparison: comparison))
                case .prohibited: return stopped("Action refused.")
                }
            }
        }
        if output.findings.isEmpty { output.stop = "No matching information found in the demo." }
        return output
    }
}
