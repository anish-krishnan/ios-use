import AlarmKit
import SwiftUI

private struct TimerMetadata: AlarmMetadata {}

@MainActor
enum PhoneTimer {
    #if DEBUG && targetEnvironment(simulator)
    // Only the simulator UI test can opt into an in-process service. It
    // exercises the normal request, scheduler, receipt and Cancel button.
    static var testing: Bool { CommandLine.arguments.contains("--simulate-timer-service") }
    static var testTimers: [UUID:TimeInterval] = [:]
    #endif

    static func start(_ request:TimerRequest, id:UUID) async throws -> TimerReceipt {
        #if DEBUG && targetEnvironment(simulator)
        if testing {
            let scheduler = TimerScheduler(schedule:{ key,seconds in
                testTimers[key] = seconds
                return key
            },activeDuration:{ testTimers[$0] },cancelAndVerify:cancel)
            return try await scheduler.start(request,id:id)
        }
        #endif
        let manager = AlarmManager.shared
        if manager.authorizationState == .notDetermined {
            do { _ = try await manager.requestAuthorization() }
            catch { throw LiveIssue("iOS couldn’t authorize timers. No timer was started.") }
        }
        guard manager.authorizationState == .authorized else {
            throw LiveIssue("Allow Alarms for ios-use in Settings to start timers. No timer was started.")
        }
        try Task.checkCancellation()
        let presentation = AlarmPresentation(
            alert:.init(title:"Time’s up"),
            countdown:.init(title:"Timer"))
        let attributes = AlarmAttributes(presentation:presentation,metadata:TimerMetadata(),tintColor:.blue)
        let scheduler = TimerScheduler(schedule:{ id,seconds in
            let configuration = AlarmManager.AlarmConfiguration.timer(duration:seconds,attributes:attributes)
            return try await manager.schedule(id:id,configuration:configuration).id
        },activeDuration:{ id in
            guard let alarm = try manager.alarms.first(where:{ $0.id == id }),
                  alarm.state == .countdown || alarm.state == .alerting else { return nil }
            return alarm.countdownDuration?.preAlert
        },cancelAndVerify:cancel)
        return try await scheduler.start(request,id:id)
    }

    static func cancel(_ id:UUID) throws {
        #if DEBUG && targetEnvironment(simulator)
        if testing { testTimers.removeValue(forKey:id); return }
        #endif
        let manager = AlarmManager.shared
        let current = try manager.alarms.first { $0.id == id }
        if current?.state == .alerting { try manager.stop(id:id) }
        else if current != nil { try manager.cancel(id:id) }
        guard try !manager.alarms.contains(where:{ $0.id == id }) else {
            throw LiveIssue("iOS hasn’t confirmed the cancellation.")
        }
    }
}

struct TimerCard: View {
    let receipt: TimerReceipt
    @Environment(\.scenePhase) private var phase
    @State private var state: Alarm.State?
    @State private var issue: String?

    private func refresh() {
        #if DEBUG && targetEnvironment(simulator)
        if PhoneTimer.testing {
            state = PhoneTimer.testTimers[receipt.id] == Double(receipt.seconds) ? .countdown : nil
            return
        }
        #endif
        do {
            state = try AlarmManager.shared.alarms.first(where: { $0.id == receipt.id })?.state
            issue = nil
        } catch {
            state = nil
            issue = "Timer status unavailable."
        }
    }

    private func cancel() {
        do {
            try PhoneTimer.cancel(receipt.id)
            refresh()
        } catch { issue = "Couldn’t stop the timer. Check its status." }
    }

    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Image(systemName:"timer")
                if let state {
                    if state == .alerting { Text("Time’s up") }
                    else if state == .paused { Text("Paused") }
                    else {
                        Text(timerInterval:receipt.end.addingTimeInterval(-Double(receipt.seconds))...receipt.end,
                             countsDown:true).font(.title2.monospacedDigit())
                    }
                    Spacer()
                    Button(state == .alerting ? "Stop" : "Cancel",role:.destructive,action:cancel)
                        .accessibilityIdentifier("timer.cancel").frame(minHeight:44)
                } else if issue == nil {
                    Text("Timer inactive").foregroundStyle(.secondary).accessibilityIdentifier("timer.inactive")
                }
            }
            if let issue { Text(issue).font(.footnote) }
        }
        .padding(.horizontal,16).padding(.vertical,10)
        .frame(maxWidth:.infinity,alignment:.leading)
        .background(.white.opacity(0.85),in:RoundedRectangle(cornerRadius:18))
        .task(id:phase) {
            guard phase == .active else { return }
            refresh()
            guard state != nil else { return }
            #if DEBUG && targetEnvironment(simulator)
            if PhoneTimer.testing { return }
            #endif
            for await alarms in AlarmManager.shared.alarmUpdates {
                guard !Task.isCancelled else { return }
                state = alarms.first(where:{ $0.id == receipt.id })?.state
                if state == nil { break }
            }
        }
    }
}
