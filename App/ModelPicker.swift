import SwiftUI
import UniformTypeIdentifiers

struct ModelPicker: View {
    @ObservedObject var agent:LiveAgent
    @State private var chooseFile = false
    @State private var errorText:String?
    @State private var importing = false
    @State private var importChoice = ChatEngine.qwen

    #if DEBUG
    @State private var showPlanCheck = CommandLine.arguments.contains("--check-chatgpt") || CommandLine.arguments.contains("--bench-plan")
    #endif

    var body:some View {
        SwiftUI.Menu {
            Section("ChatGPT") {
                Button {
                    if SolSession.connected { agent.selectModel(.sol) }
                    else { agent.showChatGPT = true }
                } label: {
                    Label(ChatEngine.sol.title,systemImage:agent.chatEngine == .sol ? "checkmark" : "cloud")
                    Text("Uses your ChatGPT plan")
                }.accessibilityIdentifier("model.sol")
                Button("Settings…",systemImage:"gearshape") { agent.showChatGPT = true }
            }
            Section("On this iPhone") {
                ForEach(ChatEngine.allCases.filter { $0 != .sol }) { choice in
                    Button {
                        if choice.runner?.weights.present == false { importChoice = choice; chooseFile = true }
                        else { agent.selectModel(choice) }
                    } label: {
                        let missing = choice.runner?.weights.present == false
                        Label(missing ? "Import " + choice.title + "…" : choice.title,
                              systemImage: missing ? "square.and.arrow.down" :
                                agent.chatEngine == choice ? "checkmark" : choice == .apple ? "apple.intelligence" : "cpu")
                        Text(choice == .apple ? "System model" : missing ? (choice == .qwen35 ? "2.65 GB GGUF from Files" : "2.5 GB GGUF from Files") : "4-bit · Text and controls")
                    }.accessibilityIdentifier("model."+choice.rawValue)
                    #if targetEnvironment(simulator)
                    .disabled(choice != .apple)
                    #endif
                }
            }
            if ChatEngine.allCases.contains(where:{ $0.runner?.weights.present == true }) {
                SwiftUI.Menu("Reimport weights…",systemImage:"folder") {
                    ForEach(ChatEngine.allCases.filter { $0.runner?.weights.present == true }) { choice in
                        Button(choice.title) { importChoice = choice; chooseFile = true }
                    }
                }
            }
            #if DEBUG
            Button("Check ChatGPT access…", systemImage:"person.badge.key") { showPlanCheck = true }
            #endif
        } label: {
            HStack(spacing:6) {
                Text(importing ? "Verifying Qwen…" : agent.chatEngine.title)
                    .font(.headline).lineLimit(1).minimumScaleFactor(0.75)
                Image(systemName:"chevron.down").font(.caption.bold()).foregroundStyle(.secondary)
            }.frame(minHeight:44).contentShape(Rectangle())
        }.accessibilityLabel("Model").accessibilityValue(agent.chatEngine.title)
        .accessibilityIdentifier("live.model").disabled(agent.busy || importing)
        #if DEBUG
        .sheet(isPresented:$showPlanCheck) { PlanProbe() }
        #endif
        .sheet(isPresented:$agent.showChatGPT) { ChatGPTAccount(agent:agent) }
        .fileImporter(isPresented:$chooseFile,allowedContentTypes:[.data]) { result in
            guard case .success(let url) = result, let runner = importChoice.runner else { return }
            importing = true
            Task {
                defer { importing = false }
                do {
                    try await runner.importFile(url)
                    agent.selectModel(importChoice)
                } catch {
                    errorText = (error as? LiveIssue)?.message ?? "Check that the file is available locally and there is enough free space."
                }
            }
        }
        .alert("Couldn’t import Qwen",isPresented:Binding(get:{errorText != nil},set:{ if !$0 {errorText = nil} })) {
            Button("OK") { errorText = nil }
        } message: { Text(errorText ?? "") }
    }
}
