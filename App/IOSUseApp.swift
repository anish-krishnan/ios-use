import SwiftUI

@main
struct IOSUseApp: App {
    var body: some Scene {
        WindowGroup {
            #if DEBUG && !targetEnvironment(simulator)
            if CommandLine.arguments.contains("--check-scroll") {
                ScrollFixture()
            } else {
                Dashboard()
            }
            #else
            Dashboard()
            #endif
        }
    }
}

private let paper = Color(red: 0.963, green: 0.958, blue: 0.93)
private let ink = Color(red: 0.07, green: 0.16, blue: 0.17)

struct Dashboard: View {
    @Environment(\.scenePhase) private var phase
    @StateObject private var agent = LiveAgent()
    @State private var liveTestStarted = false
    @State private var historyShown = false

    private func receiveVoice() {
        guard phase == .active, !agent.busy, let request = VoiceInbox.shared.take() else { return }
        historyShown = false
        agent.request = request
        agent.run()
    }

    var body: some View {
        LivePanel(agent:agent, historyShown:$historyShown)
            .background(paper.ignoresSafeArea()).tint(ink).foregroundStyle(ink).preferredColorScheme(.light)
        .onReceive(NotificationCenter.default.publisher(for:VoiceInbox.wake)) { _ in receiveVoice() }
        .onChange(of:phase) { _, state in if state == .active { receiveVoice() } }
        .onAppear {
            receiveVoice()
            #if DEBUG && !targetEnvironment(simulator)
            if !liveTestStarted && CommandLine.arguments.contains("--connect-sol") {
                liveTestStarted = true
                agent.showChatGPT = true
            } else if !liveTestStarted && CommandLine.arguments.contains("--bench-sol-policies") {
                liveTestStarted = true
                agent.contractTest(policies:true)
            } else if !liveTestStarted && CommandLine.arguments.contains("--check-sol-contracts") {
                liveTestStarted = true
                agent.contractTest()
            } else if !liveTestStarted && CommandLine.arguments.contains("--check-sol") {
                liveTestStarted = true
                agent.solTest()
            } else if !liveTestStarted && CommandLine.arguments.contains("--bench-interactions") {
                liveTestStarted = true
                agent.interactionTest()
            } else if !liveTestStarted && CommandLine.arguments.contains("--bench-general") {
                liveTestStarted = true
                agent.generalTest()
            } else if !liveTestStarted && CommandLine.arguments.contains("--bench-fare-inputs") {
                liveTestStarted = true
                agent.fareInputTest()
            } else if !liveTestStarted && CommandLine.arguments.contains("--check-indexed") {
                liveTestStarted = true
                agent.indexedTest()
            } else if !liveTestStarted, let probe = CommandLine.arguments.first(where:{ ["--check-vision-native","--check-clock-recovery","--check-loop-route","--check-loop-local","--test-countdown-and-cancel","--check-natural-weather","--check-natural-forecast","--check-original-weather","--probe-notes","--probe-camera","--check-tool-web","--check-tool-open","--check-planned-web","--check-planned-open"].contains($0) }) {
                liveTestStarted = true
                Task { try? await Task.sleep(for:.milliseconds(600)); agent.toolProbe(probe) }
            } else if !liveTestStarted, let flag = CommandLine.arguments.first(where:{ ["--bench-q35","--bench-vl"].contains($0) }) {
                liveTestStarted = true
                Task { try? await Task.sleep(for:.milliseconds(550)); agent.benchmark(flag == "--bench-q35" ? .qwen35 : .qwen) }
            } else if !liveTestStarted && CommandLine.arguments.contains("--check-cleanup") {
                liveTestStarted = true
                Task { try? await Task.sleep(for:.milliseconds(550)); agent.cleanupTest() }
            } else if !liveTestStarted && CommandLine.arguments.contains("--check-q35-city") {
                liveTestStarted = true
                Task { try? await Task.sleep(for:.milliseconds(550)); agent.cityModelTest() }
            } else if !liveTestStarted && CommandLine.arguments.contains("--check-qwen") {
                liveTestStarted = true
                Task { try? await Task.sleep(for:.milliseconds(550)); agent.qwenTest() }
            } else if !liveTestStarted && CommandLine.arguments.contains("--check-replay") {
                liveTestStarted = true
                Task { try? await Task.sleep(for:.milliseconds(550)); agent.replayTest() }
            } else if !liveTestStarted && CommandLine.arguments.contains("--check-navigation") {
                liveTestStarted = true
                Task { try? await Task.sleep(for:.milliseconds(550)); agent.navigationTest() }
            } else if !liveTestStarted && CommandLine.arguments.contains("--check-conversation") {
                liveTestStarted = true
                Task { try? await Task.sleep(for:.milliseconds(550)); agent.conversationTest() }
            } else if !liveTestStarted && CommandLine.arguments.contains("--check-waymo") {
                liveTestStarted = true
                Task { try? await Task.sleep(for:.milliseconds(550)); agent.centerTest(waymoOnly:true) }
            } else if !liveTestStarted && CommandLine.arguments.contains("--check-citylyft") {
                liveTestStarted = true
                Task { try? await Task.sleep(for:.milliseconds(550)); agent.centerTest(city:true,lyftOnly:true) }
            } else if !liveTestStarted && CommandLine.arguments.contains("--check-cityread") {
                liveTestStarted = true
                Task { try? await Task.sleep(for:.milliseconds(550)); agent.centerTest(waymoOnly:true,city:true,inspectOnly:true) }
            } else if !liveTestStarted && CommandLine.arguments.contains("--check-citywaymo") {
                liveTestStarted = true
                Task { try? await Task.sleep(for:.milliseconds(550)); agent.centerTest(waymoOnly:true,city:true) }
            } else if !liveTestStarted && CommandLine.arguments.contains("--check-city") {
                liveTestStarted = true
                Task { try? await Task.sleep(for:.milliseconds(550)); agent.centerTest(city:true) }
            } else if !liveTestStarted && CommandLine.arguments.contains("--check-center") {
                liveTestStarted = true
                Task { try? await Task.sleep(for:.milliseconds(550)); agent.centerTest() }
            } else if !liveTestStarted && CommandLine.arguments.contains("--check-menu") {
                liveTestStarted = true
                Task { try? await Task.sleep(for:.milliseconds(550)); agent.rideTest(menu:true) }
            } else if !liveTestStarted && CommandLine.arguments.contains("--check-transit") {
                liveTestStarted = true
                Task { try? await Task.sleep(for:.milliseconds(550)); agent.transitTest() }
            } else if !liveTestStarted && CommandLine.arguments.contains("--check-multiple") {
                liveTestStarted = true
                Task { try? await Task.sleep(for:.milliseconds(550)); agent.readerTest(multiple:true) }
            } else if !liveTestStarted && CommandLine.arguments.contains("--check-rides") {
                liveTestStarted = true
                Task { try? await Task.sleep(for:.milliseconds(550)); agent.rideTest() }
            } else if !liveTestStarted && CommandLine.arguments.contains("--check-reader") {
                liveTestStarted = true
                Task { try? await Task.sleep(for:.milliseconds(550)); agent.readerTest() }
            } else if !liveTestStarted && CommandLine.arguments.contains("--read-existing-preview") {
                liveTestStarted = true
                Task { try? await Task.sleep(for: .milliseconds(600)); agent.checkExistingPreview() }
            } else if !liveTestStarted && CommandLine.arguments.contains("--live-route-check") {
                liveTestStarted = true
                Task { try? await Task.sleep(for: .milliseconds(600)); agent.test(.uber, route:true) }
            } else if !liveTestStarted && CommandLine.arguments.contains("--live-map-check") {
                liveTestStarted = true
                Task { try? await Task.sleep(for: .milliseconds(600)); agent.test(.maps) }
            } else if !liveTestStarted && CommandLine.arguments.contains("--live-uber-check") {
                liveTestStarted = true
                Task { try? await Task.sleep(for: .milliseconds(600)); agent.test(.uber) }
            }
            #endif
        }
    }
}

#if DEBUG && !targetEnvironment(simulator)
// Keep this screen isolated from the user's conversations. No buttons, web
// content or editable fields. Test against the actual native list on iPhone.
private struct ScrollFixture:View {
    @StateObject private var agent = LiveAgent()
    var body:some View {
        List(1...60,id:\.self) { number in
            Text("Trail \(number) · Elevation \(number * 11) m")
                .frame(minHeight:58)
        }
        .listStyle(.plain)
        .task { agent.scrollTest() }
    }
}
#endif
