import SwiftUI

struct ChatDrawer: View {
    @ObservedObject var agent: LiveAgent
    let close: () -> Void
    @State private var search = ""
    @State private var loading = true
    @State private var deleting: ChatSummary?
    private let paper = Color(red:0.963,green:0.958,blue:0.93)

    private var matches: [ChatSummary] {
        let term = search.trimmingCharacters(in:.whitespacesAndNewlines)
        return term.isEmpty ? agent.history : agent.history.filter { $0.title.localizedStandardContains(term) }
    }

    private func row(_ item: ChatSummary) -> some View {
        let selected = item.id == agent.conversationID
        return HStack(spacing:0) {
            Button {
                if agent.switchChat(to:item.id) { close() }
            } label: {
                VStack(alignment:.leading,spacing:5) {
                    Text(verbatim:item.title).font(.body.weight(selected ? .semibold : .regular))
                        .multilineTextAlignment(.leading).lineLimit(2)
                    Text(item.updated,format:.dateTime.month(.abbreviated).day().hour().minute())
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth:.infinity,alignment:.leading)
                .padding(.vertical,12).padding(.leading,14).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("chat.row")
            SwiftUI.Menu {
                Button("Delete chat",systemImage:"trash",role:.destructive) { deleting = item }
            } label: {
                Image(systemName:"ellipsis").frame(width:44,height:44)
            }.accessibilityLabel("Chat options")
        }
        .background(selected ? Color.white.opacity(0.9) : Color.clear,in:RoundedRectangle(cornerRadius:15))
        .listRowBackground(Color.clear).listRowSeparator(.hidden)
        .listRowInsets(EdgeInsets(top:1,leading:9,bottom:1,trailing:9))
        .swipeActions {
            Button("Delete",systemImage:"trash",role:.destructive) { deleting = item }
        }
    }

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Text("Chats").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    if agent.switchChat() { close() }
                } label: {
                    Image(systemName:"square.and.pencil").font(.title3).frame(width:44,height:44)
                }.accessibilityLabel("New chat")
                Button(action:close) {
                    Image(systemName:"xmark").font(.body.weight(.medium)).frame(width:44,height:44)
                }.accessibilityLabel("Close history")
            }.padding(.leading,20).padding(.trailing,10).padding(.top,6)
            HStack(spacing:10) {
                Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                TextField("Search chats",text:$search).autocorrectionDisabled()
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName:"xmark.circle.fill") }
                        .foregroundStyle(.secondary).accessibilityLabel("Clear search")
                }
            }.padding(.horizontal,14).frame(minHeight:44)
                .background(.white.opacity(0.85),in:Capsule()).padding(.horizontal,16)

            if loading {
                ProgressView().frame(maxWidth:.infinity,maxHeight:.infinity)
            } else if matches.isEmpty {
                ContentUnavailableView(agent.history.isEmpty ? "No chats yet" : "No matches",
                                       systemImage:agent.history.isEmpty ? "bubble.left.and.bubble.right" : "magnifyingglass")
            } else {
                List(matches) { item in
                    row(item)
                }
                .listStyle(.plain).scrollContentBackground(.hidden).scrollDismissesKeyboard(.interactively)
            }
            #if DEBUG && !targetEnvironment(simulator)
            DemoLocationToggle()
                .padding(.horizontal,16).padding(.bottom,8)
            #endif
        }
        .frame(maxHeight:.infinity,alignment:.top)
        .background(paper.ignoresSafeArea())
        .task { await agent.loadHistory(); loading = false }
        .accessibilityAction(.escape,close)
        .alert("Delete this chat?",isPresented:Binding(get:{ deleting != nil },set:{ if !$0 { deleting = nil } }),presenting:deleting) { item in
            Button("Delete",role:.destructive) { agent.deleteChat(item.id) }
            Button("Cancel",role:.cancel) {}
        } message: { item in Text("“" + item.title + "” will be removed from this iPhone.") }
    }
}

#if DEBUG && !targetEnvironment(simulator)
// The paired Mac reads only this switch's request, outside the agent loop.
// Keep the last command across drawer closures and app restarts. An elapsed
// deadline alone isn't proof that Xcode has cleared a device-wide simulation.
private struct DemoLocationToggle: View {
    private struct Request: Codable {
        let id: UUID
        let enabled: Bool
        let created: TimeInterval
    }
    private struct Receipt: Decodable {
        let id: UUID
        let status: String
        let until: TimeInterval
    }
    private let requestURL = URL.applicationSupportDirectory.appending(path:"ios-use-demo-request.json")
    private let receiptURL = URL.applicationSupportDirectory.appending(path:"ios-use-demo-receipt.json")
    @State private var request: Request?
    @State private var receipt: Receipt?
    @State private var now = Date.now.timeIntervalSince1970
    @State private var writeFailed = false

    private var status: String {
        guard let request else { return "off" }
        if let receipt, receipt.id == request.id {
            if receipt.status == "on", now >= receipt.until { return "clearing" }
            return receipt.status
        }
        if now - request.created > 15 { return "unknown" }
        return request.enabled ? "starting" : "stopping"
    }

    private var detail: String {
        if writeFailed { return "Couldn’t save the change. Try again." }
        switch status {
        case "off": return "Ferry Building · All apps · 10 min. May trigger Find My alerts."
        case "starting": return "Waiting for your Mac…"
        case "stopping": return "Restoring location…"
        case "on":
            let end = Date(timeIntervalSince1970:receipt?.until ?? now)
            return "Ferry Building · All apps until " + end.formatted(date:.omitted,time:.shortened)
        case "failed": return "Couldn’t start. Check the Mac helper and try again."
        default: return "No confirmation. Open Location Demo on your Mac and reset."
        }
    }

    private func change(_ enabled: Bool) {
        let next = Request(id:UUID(),enabled:enabled,created:Date.now.timeIntervalSince1970)
        do {
            try FileManager.default.createDirectory(at:URL.applicationSupportDirectory,withIntermediateDirectories:true)
            try JSONEncoder().encode(next).write(to:requestURL,options:.atomic)
            request = next
            receipt = nil
            writeFailed = false
        } catch { writeFailed = true }
    }

    var body: some View {
        let busy = status == "starting" || status == "stopping"
        HStack {
            VStack(alignment:.leading,spacing:4) {
                Text("Simulate location").font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            }
            Spacer(minLength:4)
            if busy {
                ProgressView().frame(width:52,height:34)
            } else if status == "unknown" || status == "clearing" {
                Button("Reset") { change(false) }.buttonStyle(.bordered)
            } else {
                Toggle("Simulate location",isOn:Binding(get:{ status == "on" },set:change))
                    .labelsHidden().accessibilityIdentifier("demo.location")
            }
        }
        .padding(14).background(.white,in:RoundedRectangle(cornerRadius:16))
        .task {
            if let data = try? Data(contentsOf:requestURL) {
                request = try? JSONDecoder().decode(Request.self,from:data)
            }
            while !Task.isCancelled {
                now = Date.now.timeIntervalSince1970
                if let data = try? Data(contentsOf:receiptURL),
                   let reply = try? JSONDecoder().decode(Receipt.self,from:data), reply.id == request?.id {
                    receipt = reply
                }
                try? await Task.sleep(for:.milliseconds(400))
            }
        }
    }
}
#endif
