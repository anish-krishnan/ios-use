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
