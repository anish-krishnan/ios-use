import SwiftUI

struct LivePanel: View {
    @ObservedObject var agent: LiveAgent
    @FocusState private var editing: Bool
    @State private var follow = true
    @State private var expanded = Set<UUID>()
    @Binding var historyShown: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let ink = Color(red:0.07,green:0.16,blue:0.17)

    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:8) {
                Button { editing = false; historyShown = true } label: { headerBubble(historyIcon) }
                    .accessibilityLabel("Chat history").disabled(agent.busy)
                Spacer(minLength:0)
                ModelPicker(agent:agent)
                Spacer(minLength:0)
                Button { editing = false; agent.switchChat() } label: {
                    headerBubble(
                        Image(systemName:"square.and.pencil")
                            .font(.system(size:19,weight:.medium))
                            // Center the visible strokes without shifting the glass or tap area.
                            .offset(x:-0.67, y:-1)
                    )
                }
                .accessibilityLabel("New chat").disabled(agent.busy || (agent.turns.isEmpty && agent.draft.isEmpty))
            }.padding(.horizontal,10).padding(.vertical,4)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:22) {
                        ForEach(agent.turns) { turn in
                            let showSavedPlaces = !turn.mapResults.isEmpty && (turn.id != agent.turns.last?.id || agent.places.isEmpty)
                            exchange(turn.id,turn.question,turn.calls,turn.answer,
                                     turn.details + (showSavedPlaces ? turn.mapResults : []),
                                     turn.fares,running:false,sources:turn.sources,evidence:turn.phoneResult?.facts ?? [])
                            if let receipt = turn.timer { TimerCard(receipt:receipt) }
                        }
                        if agent.busy {
                            exchange(agent.activeID,agent.request,agent.calls,agent.status,[],agent.fareRows,running:true)
                        } else {
                            ForEach(agent.places) { place in
                                Button { agent.choose(place) } label: {
                                    HStack {
                                        VStack(alignment:.leading,spacing:3) {
                                            Text(place.name).bold()
                                            Text(place.address).font(.caption)
                                        }
                                        Spacer()
                                        Image(systemName:"map")
                                    }.padding(14).background(.white,in:RoundedRectangle(cornerRadius:16))
                                }.buttonStyle(.plain).disabled(!agent.allowed.contains(.maps))
                            }
                        }
                        Color.clear.frame(height:1).id("end")
                    }.padding(20)
                }.scrollDismissesKeyboard(.interactively)
                .onScrollPhaseChange { _,phase,context in
                    if phase == .interacting { follow = false }
                    if phase == .idle {
                        follow = context.geometry.contentSize.height - context.geometry.visibleRect.maxY < 75
                    }
                }
                .onChange(of:agent.conversationID) { _,_ in
                    follow = true
                    expanded.removeAll()
                    if !agent.turns.isEmpty { proxy.scrollTo("end",anchor:.bottom) }
                }
                .onChange(of:agent.busy) { _,busy in
                    if busy { follow = true }
                    if follow { proxy.scrollTo("end",anchor:.bottom) }
                }
                .onScrollGeometryChange(for:CGFloat.self,of:{ $0.contentSize.height }) { _,_ in
                    if follow && (agent.busy || !agent.turns.isEmpty) { proxy.scrollTo("end",anchor:.bottom) }
                }
            }
            .safeAreaInset(edge:.bottom,spacing:0) {
                composer
                    .padding(.horizontal,19)
                    .padding(.bottom,editing ? 8 : 24)
            }
        }
        .ignoresSafeArea(.container, edges:.bottom)
        .overlay {
            if agent.turns.isEmpty && !agent.busy {
                VStack(spacing:8) {
                    Text("Welcome, Anish!")
                        .font(.title.weight(.regular))
                        .accessibilityAddTraits(.isHeader)
                    Text("What can we work on today?")
                        .font(.title3.weight(.regular))
                        .foregroundStyle(Color(white:0.39))
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal,20)
                .frame(maxWidth:.infinity, maxHeight:.infinity)
                .ignoresSafeArea(.container, edges:.vertical)
                .allowsHitTesting(false)
            }
        }
        .disabled(historyShown)
        .accessibilityHidden(historyShown)
        .overlay(alignment:.leading) {
            if historyShown {
                Color.black.opacity(0.24).ignoresSafeArea()
                    .onTapGesture { historyShown = false }
                    .accessibilityHidden(true)
                    .transition(.opacity)
                GeometryReader { bounds in
                    ChatDrawer(agent:agent) { historyShown = false }
                        .frame(width:min(368,bounds.size.width * 0.87))
                        .shadow(color:.black.opacity(0.08),radius:12,x:4)
                }
                .transition(reduceMotion ? .opacity : .move(edge:.leading))
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration:0.22),value:historyShown)
        .alert("Allow this action?",isPresented:Binding(get:{ agent.actionPrompt != nil },set:{ _ in }),presenting:agent.actionPrompt) { _ in
            Button("Allow once") { agent.chooseAction(true) }
            Button("Cancel",role:.cancel) { agent.chooseAction(false) }
        } message: { prompt in Text(verbatim:prompt) }
        .alert("Chat history",isPresented:Binding(get:{ agent.historyIssue != nil },set:{ if !$0 { agent.historyIssue = nil } })) {
            Button("OK",role:.cancel) {}
        } message: { Text(agent.historyIssue ?? "") }
    }

    private var composer: some View {
        let empty = agent.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
        let placeholder = agent.turns.isEmpty && !agent.busy ? "Ask a question…" : "Follow up"
        return HStack(alignment:.bottom,spacing:0) {
            TextField(placeholder, text:$agent.draft,
                      prompt:Text(placeholder).foregroundColor(Color(white:0.50)), axis:.vertical)
                .textFieldStyle(.plain)
                .accessibilityIdentifier("live.prompt")
                .lineLimit(1...5).focused($editing)
                .padding(.vertical,10)
                .frame(minHeight:44)
                .padding(.leading,19)
            if !agent.draft.isEmpty {
                Button { agent.draft = "" } label: {
                    Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)
                        .frame(width:44,height:44).contentShape(Rectangle())
                }.accessibilityLabel("Clear")
            }
            Button {
                if agent.busy { agent.cancel() } else { editing = false; agent.send() }
            } label: {
                Image(systemName:agent.busy ? "stop.fill" : "arrow.up")
                    .font(.system(size:agent.busy ? 14 : 17,weight:.semibold))
                    .foregroundStyle(.white)
                    .frame(width:32,height:32)
                    .background(agent.busy || !empty ? Color.blue : Color.secondary.opacity(0.42),in:Circle())
                    .frame(width:44,height:44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(agent.busy ? "Stop" : "Send").accessibilityIdentifier("live.go")
            .disabled(!agent.busy && empty)
        }
        .padding(2)
        .background {
            Color.clear
                .glassEffect(.regular, in:RoundedRectangle(cornerRadius:24,style:.continuous))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var historyIcon: some View {
        VStack(alignment:.leading, spacing:5.5) {
            Capsule().frame(width:17, height:2)
            Capsule().frame(width:11.5, height:2)
        }
    }

    private func headerBubble(_ icon: some View) -> some View {
        icon.frame(width:44, height:44)
            .glassEffect(.regular.interactive(), in:Circle())
            .frame(width:48, height:48)
            .contentShape(Rectangle())
    }

    private func fareList(_ fares: [FareRow]) -> some View {
        VStack(spacing:0) {
            ForEach(fares) { fare in
                if fare.id != fares.first?.id { Divider() }
                HStack(alignment:.firstTextBaseline,spacing:9) {
                    if !fare.verified && !fare.isObservation {
                        Image(systemName:"exclamationmark.circle").foregroundStyle(Color(red:0.63,green:0.36,blue:0.05))
                    }
                    VStack(alignment:.leading,spacing:4) {
                        Text(fare.title).font(.subheadline.bold())
                            .foregroundStyle(fare.lowest ? Color(red:0.05,green:0.39,blue:0.27) : ink)
                        if !fare.tripNote.isEmpty {
                            Text(fare.tripNote).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                        }
                    }
                    Spacer(minLength:4)
                    VStack(alignment:.trailing,spacing:4) {
                        Text(verbatim:fare.amount ?? "—").font(.headline).monospacedDigit()
                            .foregroundStyle(fare.lowest ? Color(red:0.05,green:0.39,blue:0.27) : ink)
                        if fare.amount != nil {
                            Text(fare.observed,format:Calendar.current.isDateInToday(fare.observed) ? .dateTime.hour().minute() : .dateTime.month(.abbreviated).day().hour().minute()).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }.padding(.vertical,13).accessibilityElement(children:.combine)
                    .accessibilityIdentifier("fare." + fare.id)
            }
        }.padding(.horizontal,14).background(.white,in:RoundedRectangle(cornerRadius:17))
    }

    private func exchange(_ id:UUID,_ question:String,_ calls:[String],_ answer:String,_ details:[String],_ fares:[FareRow],running:Bool,sources:[WebHit] = [],
                          evidence:[PhoneResult.Fact] = []) -> some View {
        let summary = FareRow.tableSummary(answer,rows:fares,facts:evidence)
        return VStack(alignment:.leading,spacing:13) {
            HStack {
                Spacer(minLength:30)
                Text(question).padding(.vertical,12).padding(.horizontal,16).background(ink,in:RoundedRectangle(cornerRadius:20)).foregroundStyle(.white)
            }
            if !calls.isEmpty {
                DisclosureGroup(isExpanded:Binding(get:{ expanded.contains(id) },set:{ show in
                    if show { expanded.insert(id) } else { expanded.remove(id) }
                })) {
                    VStack(alignment:.leading,spacing:9) {
                        ForEach(calls.indices,id:\.self) { index in
                            HStack(alignment:.firstTextBaseline) {
                                Text(String(index+1)).monospacedDigit().foregroundStyle(.secondary)
                                Text(verbatim:calls[index])
                            }
                        }
                        if !evidence.isEmpty {
                            Divider()
                            Text("Phone results").font(.footnote.weight(.semibold))
                            ForEach(evidence.indices,id:\.self) { index in
                                let fact = evidence[index]
                                VStack(alignment:.leading,spacing:3) {
                                    Text(verbatim:fact.source).foregroundStyle(.secondary)
                                    Text(verbatim:fact.value).textSelection(.enabled)
                                }
                            }
                        }
                    }.font(.footnote).frame(maxWidth:.infinity,alignment:.leading).padding(.top,8)
                } label: {
                    Label("ios-use · " + String(calls.count) + (calls.count == 1 ? " step" : " steps"),systemImage:"wrench.and.screwdriver").font(.subheadline.bold())
                }.accessibilityIdentifier("chat.tools").padding(13).background(.white.opacity(0.82),in:RoundedRectangle(cornerRadius:15))
            }
            HStack(alignment:.center, spacing:8) {
                if running { ProgressView().controlSize(.small) }
                Text(verbatim:summary).font(.body.weight(.medium)).accessibilityIdentifier("live.status")
            }
            if !fares.isEmpty { fareList(fares) }
            if !sources.isEmpty {
                VStack(alignment:.leading,spacing:12) {
                    Text("Sources · " + WebLookup.provider).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(sources) { hit in
                        Link(destination:hit.url) {
                            HStack {
                                VStack(alignment:.leading,spacing:3) {
                                    Text(verbatim:hit.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                                    Text(verbatim:hit.url.host ?? "").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName:"arrow.up.right").font(.caption)
                            }
                        }
                    }
                }.padding(15).background(.white,in:RoundedRectangle(cornerRadius:17))
            }
            ForEach(details.indices,id:\.self) { index in
                if fares.isEmpty || !summary.hasPrefix(details[index] + " · ") {
                    Text(verbatim:details[index]).font(.callout).textSelection(.enabled)
                }
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}
