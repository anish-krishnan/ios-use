import AppIntents
import SwiftUI

@MainActor
final class VoiceInbox {
    static let shared = VoiceInbox()
    private var pending: String?
    private var expires: Date?
    static let wake = Notification.Name("ios-use.voice")
    func receive(_ request: String) {
        pending = request
        expires = Date().addingTimeInterval(20)
        NotificationCenter.default.post(name:Self.wake,object:nil)
    }
    func take() -> String? {
        defer { pending = nil; expires = nil }
        guard let expires, expires > Date() else { return nil }
        return pending
    }
}

struct RunPhoneTask: AppIntent {
    static var title: LocalizedStringResource = "Ask ios-use"
    static var description = IntentDescription("Open an app, start a timer, create a note, take a photo, search the web with Exa or preview a route in ride apps.")
    static var supportedModes: IntentModes { .foreground }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }
    @Parameter(title: "Request", requestValueDialog:"What should ios-use check?") var request: String
    @MainActor func perform() async throws -> some IntentResult {
        if try PhoneTool.parse(request) == nil { try IntentGate.check(request) }
        VoiceInbox.shared.receive(request)
        return .result()
    }
}

struct PhoneShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: RunPhoneTask(), phrases:["Run a task with \(.applicationName)","Ask \(.applicationName)"],
                    shortTitle:"Ask ios-use", systemImageName:"iphone.gen3.radiowaves.left.and.right")
    }
}
