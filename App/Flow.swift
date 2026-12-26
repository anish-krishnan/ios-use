import Foundation

/// The only possible actions in this build. No strings from the screen become commands.
enum Key: String, CaseIterable {
    case one = "1", two = "2", plus = "+", seven = "7", equal = "="
}

struct Reading {
    var calculator = true
    var blocked = false
    var controls = Key.allCases
    var display = "0"
}

enum Stop: String, Error {
    case cancelled = "Stopped by you."
    case focus = "Calculator lost focus."
    case alert = "An alert or another window appeared."
    case controls = "The five expected buttons were missing or ambiguous."
    case display = "The display changed unexpectedly. Start with a blank Basic calculator."
    case stale = "The screen changed before the tap."
}

struct Flow {
    private(set) var index = 0
    private(set) var failure: Stop?
    private(set) var verified = false
    private let expected = ["0", "1", "12", "12+", "12+7", "19"]

    mutating func cancel() { if !verified { failure = .cancelled } }

    mutating func next(_ reading: Reading) throws -> Key? {
        if let failure { throw failure }
        if verified { return nil }
        if !reading.calculator { failure = .focus }
        else if reading.blocked { failure = .alert }
        else if reading.controls.count != Key.allCases.count || Set(reading.controls) != Set(Key.allCases) { failure = .controls }
        else if expected[index] != reading.display { failure = .display }
        if let failure { throw failure }
        if index == Key.allCases.count {
            verified = true
            return nil
        }
        defer { index += 1 }
        return Key.allCases[index]
    }
}

/// Small independent keypad for the simulator and optional manual practice.
struct Pad {
    private(set) var display = "0"
    private var left: Int?
    private var replace = false
    mutating func push(_ key: Key) {
        switch key {
        case .plus:
            left = Int(display)
            replace = true
        case .equal:
            if let left, let right = Int(display) { display = String(left + right) }
            left = nil
            replace = true
        default:
            if replace || display == "0" { display = "" }
            if display.count < 8 { display += key.rawValue }
            replace = false
        }
    }
}
