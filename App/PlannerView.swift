import SwiftUI

struct PlannerView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var question = SampleWorld.examples[0]
    @State private var response: Outcome?
    @State private var work: Task<Void, Never>?
    @Binding var didCheck: Bool
    @State private var disabled = Set<String>()
    private let sources = ["uber","lyft","waymo","books","rail"]
    @State private var progress = ""
    @State private var seconds: Double?
    @State private var ticket = UUID()
    @FocusState private var editing: Bool

    private func cancel() {
        ticket = UUID()
        work?.cancel()
        work = nil
    }

    private func ask() {
        cancel()
        editing = false
        let id = ticket
        let goal = question
        let excluded = disabled
        let pages = SampleWorld.pages
        response = nil
        seconds = nil
        work = Task {
            let start = Date()
            let result = await Explorer(AppleSelector()).explore(goal, disabled: excluded, status: { page in
                await MainActor.run {
                    guard id == ticket else { return }
                    progress = "Reading " + page + "…"
                }
            }) { pages[$0] }
            guard !Task.isCancelled, id == ticket else { return }
            progress = ""
            seconds = Date().timeIntervalSince(start)
            response = result
            work = nil
        }
    }

    #if DEBUG
    // Development launch only. The three questions come from the static samples.
    // A manual request is never written to the file, even after a diagnostic.
    private func checkSamples() {
        guard !didCheck else { return }
        didCheck = true
        let pages = SampleWorld.pages
        let file = URL.documentsDirectory.appending(path: "sample-check.txt")
        let id = ticket
        work = Task {
            var lines = ["Synthetic samples only"]
            func save() {
                try? lines.joined(separator:"\n").write(to: file, atomically:true, encoding:.utf8)
                var path = file
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try? path.setResourceValues(values)
            }
            save()
            for (index, sample) in SampleWorld.examples.enumerated() {
                if Task.isCancelled || ticket != id { return }
                progress = "Checking sample \(index + 1) of 3"
                question = sample
                let start = Date()
                let result = await Explorer(AppleSelector()).explore(sample) { pages[$0] }
                guard !Task.isCancelled, id == ticket else { return }
                let elapsed = Date().timeIntervalSince(start)
                let correct: Bool
                switch index {
                case 0: correct = result.minimum(in: pages) == "Waymo"
                case 1: correct = Set(result.findings.map(\.text)) == ["One copy available at North Branch.", "North Branch is open from 10 AM to 6 PM."]
                default: correct = result.findings.map(\.text) == ["7:20 to Harbor City • platform 5"]
                }
                let status = result.stop ?? (correct && !result.incomplete ? "PASS" : "INCOMPLETE")
                lines.append("Sample \(index + 1) • \(status) • " + String(format:"%.2f s", elapsed))
                save()
                response = result
                seconds = elapsed
                if AppleSelector().availability != nil { break }
            }
            progress = lines.dropFirst().joined(separator:"\n")
            work = nil
        }
    }
    #endif

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Label("Fictional data • On-device AI", systemImage: "lock.shield.fill")
                        .font(.subheadline.bold()).foregroundStyle(.teal)
                    if !progress.isEmpty { Text(progress).font(.caption.monospacedDigit()) }
                    Text("Try a request").font(.title.bold())
                    Text("The model explores sample menus. No real apps open, no rides are requested, and this demo saves no questions.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    HStack {
                        ForEach(0..<3) { index in
                            Button(["Rides","Library","Trains"][index]) {
                                question = SampleWorld.examples[index]
                                response = nil
                            }.buttonStyle(.bordered).disabled(work != nil)
                        }
                    }
                    TextField("Ask about the samples", text: $question, axis: .vertical)
                        .focused($editing).lineLimit(2...5).padding()
                        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 16))
                        .accessibilityIdentifier("planner.request")
                        .disabled(work != nil).onChange(of: question) { _,_ in response = nil }
                    SwiftUI.Menu {
                        ForEach(sources, id: \.self) { key in
                            Toggle(SampleWorld.pages[key]?.title ?? key, isOn: Binding(
                                get: { !disabled.contains(key) },
                                set: { enabled in
                                    if enabled { disabled.remove(key) } else { disabled.insert(key) }
                                    response = nil
                                    progress = ""
                                }
                            ))
                        }
                    } label: {
                        Label("Sample apps • \(sources.count - disabled.count) of \(sources.count)", systemImage: "slider.horizontal.3")
                    }.disabled(work != nil).accessibilityIdentifier("planner.sources")
                    if !disabled.isEmpty {
                        Text("Limited to enabled apps. A missing quote prevents a three-way price comparison.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if let message = AppleSelector().availability {
                        Text(message).font(.callout).foregroundStyle(.secondary)
                    }
                    Button {
                        if work == nil { progress = ""; ask() } else { cancel(); progress = "" }
                    } label: {
                        HStack {
                            if work != nil { ProgressView().tint(.white) }
                            Text(work == nil ? "Explore samples" : "Stop exploring").bold()
                        }.padding(.vertical,8).frame(maxWidth:.infinity)
                    }.buttonStyle(.borderedProminent).disabled(work == nil && (AppleSelector().availability != nil || question.isEmpty || disabled.count == sources.count))
                    if let result = response {
                        Divider()
                        if let reason = result.stop { Text(reason).font(.headline) }
                        if let winner = result.minimum(in: SampleWorld.pages) {
                            Text("Lowest sample fare • " + winner).font(.title3.bold())
                        }
                        if result.incomplete { Text("Some sample records did not match.").font(.footnote) }
                        ForEach(result.findings.indices, id: \.self) { i in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(result.findings[i].source).font(.headline)
                                Text(result.findings[i].text).font(.callout)
                            }
                        }
                        if !result.steps.isEmpty {
                            DisclosureGroup("Selected options") {
                                ForEach(result.steps.indices, id: \.self) { i in
                                    Text(result.steps[i]).frame(maxWidth:.infinity,alignment:.leading).font(.footnote).padding(.top,6)
                                }
                            }
                        }
                        if let seconds { Text(String(format: "Local model • %.2f s",seconds)).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                    }
                }.padding(22)
            }
            .navigationTitle("Planner lab").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { cancel(); dismiss() } }
            .onAppear {
                #if DEBUG && !targetEnvironment(simulator)
                if CommandLine.arguments.contains("--check-samples") { checkSamples() }
                #endif
            }
            .onDisappear { cancel() }
        }
    }
}
