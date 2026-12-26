import SwiftUI
import RalphCore

@MainActor final class ChatSession: ObservableObject {
    @Published var draft = ""
    @Published private(set) var lines: [TicketChat.Line] = []
    @Published private(set) var pending: [TicketChat.Move] = []
    @Published private(set) var thinking = false
    @Published private(set) var moving = [String:String]()
    private var request: Task<Void,Never>?
    private var generation = UUID()
    var busy: Bool { thinking || !moving.isEmpty }

    func clear() {
        generation = UUID()
        request?.cancel()
        request = nil
        draft = ""
        lines = []
        pending = []
        thinking = false
        moving = [:]
    }

    func send(_ store: Store) {
        let question = draft.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !busy, store.canAsk, store.route == .chat, !question.isEmpty, question.count <= 4000 else { return }
        guard let cli = CodexAsk.findCLI() else {
            lines.append(.init(.result,"Install ChatGPT or Codex CLI and sign in with ChatGPT, then send again."))
            return
        }
        let stale = store.staleTickets
        var findings = [String:String]()
        for row in stale { findings[row.id] = store.finding(row)?.verdict.label }
        let held = Set(store.state.overlays.filter { $0.value.blocked }.keys)
        var queue = store.ranked.map(\.item)
        let rankedIDs = Set(queue.map(\.id))
        queue += store.state.items.filter {
            !rankedIDs.contains($0.id) && $0.assignedToMe == true && TicketChat.mentions($0.identifier,in:question)
        }
        let snapshot = TicketChat(items:queue,blocked:held,stale:stale,findings:findings,request:question)
        pending = []
        draft = ""
        lines.append(.init(.user,question))
        let history = lines
        let fast = store.state.preferences.takeSpeed == "Fast"
        thinking = true
        request = Task { [weak self, weak store] in
            do {
                let reply = try await snapshot.reply(to:history,cli:cli,fast:fast)
                guard let self, !Task.isCancelled else { return }
                thinking = false
                guard let store, store.canAsk else { clear(); return }
                lines.append(.init(.ralph,reply.text))
                pending = reply.moves
                if store.route == .chat && !store.syncing && store.selectedItem == nil {
                    for move in reply.moves where move.automatic {
                        Task { await self.confirm(move,store:store) }
                    }
                }
            } catch {
                guard let self, !Task.isCancelled else { return }
                thinking = false
                if draft.isEmpty { draft = question }
                lines.append(.init(.result,error.localizedDescription))
            }
        }
    }

    func dismiss(_ move: TicketChat.Move) {
        guard !thinking else { return }
        pending.removeAll { $0.id == move.id }
        lines.append(.init(.result,"Skipped \(move.item.projectGroupName) \(move.item.identifier)."))
    }

    func confirm(_ move: TicketChat.Move, store: Store) async {
        guard !thinking, store.canAsk, store.route == .chat, !store.syncing, !store.movingIDs.contains(move.id),
              store.selectedItem == nil, pending.contains(where:{ $0.item == move.item && $0.destination == move.destination }) else { return }
        let item = move.item, session = generation
        pending.removeAll { $0.id == item.id }
        moving[item.id] = item.identifier
        defer { if generation == session { moving[item.id] = nil } }
        do {
            let invalid = AppError.message("That ticket changed. Refresh and ask again.")
            guard store.state.items.first(where:{ $0.id == item.id }) == item,
                  (item.assignedToMe == true || item.workspace == .personal && !item.isClosed) else { throw invalid }
            switch item.workspace {
            case .personal:
                guard move.destination == "Done" else { throw invalid }
                store.togglePersonal(item.id)
                store.flush()
            case .linear:
                guard let target = LinearCompletion.destinations(for:item).first(where:{ $0.rawValue == move.destination }) else { throw invalid }
                try await store.finishTicket(item,to:target,fromChat:true)
            }
            guard session == generation else { return }
            lines.append(.init(.result,"Moved \(item.projectGroupName) \(item.identifier) from \(item.status) to \(move.destination)."))
        } catch {
            guard session == generation else { return }
            lines.append(.init(.result,"\(item.identifier) · \(error.localizedDescription)"))
        }
    }
}

struct ChatView: View {
    @EnvironmentObject private var store: Store
    @ObservedObject var session: ChatSession
    @FocusState private var focused: Bool

    private var empty: Bool { session.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }
    private var hint: String {
        if store.demo { return "Chat is unavailable in the demo." }
        if store.readOnly { return "Chat is unavailable while the desk is read-only." }
        if !store.canAsk { return "Enable “Write the snapshot for ChatGPT” in Settings to use chat." }
        if session.draft.count > 4000 { return "Shorten your message to 4,000 characters." }
        return "Send shares recent messages and task summaries with ChatGPT. Locking Ralph clears this chat."
    }

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("TALK TO RALPH").smallLabel(Palette.green)
                Spacer()
                if !session.lines.isEmpty {
                    Button(session.thinking ? "Stop & clear" : "Clear chat") { session.clear() }
                        .buttonStyle(GhostButton()).disabled(!session.moving.isEmpty)
                }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment:.leading,spacing:16) {
                        if session.lines.isEmpty { welcome }
                        ForEach(session.lines) { line in
                            let mine = line.role == .user
                            VStack(alignment:.leading,spacing:6) {
                                Text(mine ? "YOU" : (line.role == .ralph ? "RALPH" : "DESK")).smallLabel(mine ? Palette.plum : Palette.green)
                                Text(verbatim:line.text).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                            }.sticker(mine ? Palette.sidebar : Palette.panel,padding:14,shadow:2,line:1.5)
                                .frame(maxWidth:.infinity,alignment:mine ? .trailing:.leading)
                                .padding(mine ? .leading:.trailing,48)
                        }
                        if session.thinking || !session.moving.isEmpty {
                            HStack {
                                ProgressView().controlSize(.small)
                                Text(session.thinking ? "Thinking…" : "Moving \(session.moving.values.sorted().joined(separator:", "))…").foregroundStyle(Palette.secondary)
                            }
                        }
                        if !session.pending.isEmpty {
                            Text("CONFIRM MOVES").smallLabel(Palette.crust)
                            ForEach(session.pending) { move in proposal(move) }
                        }
                        Color.clear.frame(height:1).id("end")
                    }.padding(5).frame(maxWidth:.infinity,alignment:.leading)
                }
                .onChange(of:session.lines.last?.id,initial:true) { _,_ in
                    if !session.lines.isEmpty { proxy.scrollTo("end",anchor:.bottom) }
                }
            }
            HStack(alignment:.bottom,spacing:14) {
                TextField("Ask Ralph or describe a ticket move",text:$session.draft,axis:.vertical)
                    .textFieldStyle(.plain).lineLimit(1...5).focused($focused)
                    .onSubmit { session.send(store) }
                    .disabled(!store.canAsk)
                    .sticker(Palette.panel,padding:12,shadow:2,line:1.5,outline:focused ? Palette.green : Palette.ink)
                Button { session.send(store); focused = true } label: { Label("Send",systemImage:"arrow.up") }
                    .buttonStyle(PixelButton()).keyboardShortcut(.return,modifiers:.command)
                    .disabled(!store.canAsk || session.busy || empty || session.draft.count > 4000)
            }
            Text(hint).font(Type.body(size:12)).foregroundStyle(Palette.secondary).fixedSize(horizontal:false,vertical:true)
        }.font(Type.body(size:15)).padding(24).frame(maxWidth:920)
            .onAppear { focused = true }
    }

    private var moveExample: String {
        if let item = store.ranked.map(\.item).first(where: {
            $0.workspace != .personal && $0.status != "In Progress" && store.state.overlays[$0.id]?.blocked != true
        }) {
            return "Move \(item.projectGroupName) \(item.identifier) to In Progress"
        }
        return "Which of my tasks can I move?"
    }

    private var welcome: some View {
        HStack(alignment:.top,spacing:18) {
            RalphSprite(mood:.letter).frame(width:68,height:68)
            VStack(alignment:.leading,spacing:13) {
                Text("What do you want to work on?").font(Type.body(size:25,weight:.bold))
                Text("Ask about your queue or tell me where to move a ticket. I’ll move it right away and ask before closing or cancelling it.")
                    .fixedSize(horizontal:false,vertical:true)
                InkRule()
                ForEach(["Which stale tickets have a merged PR?", "What should I tackle first and why?", moveExample],id:\.self) { example in
                    Button {
                        session.draft = example
                        focused = true
                    } label: { Label(example,systemImage:"arrow.up.left") }
                    .buttonStyle(GhostButton()).disabled(!store.canAsk)
                }
            }
        }.frame(maxWidth:.infinity,alignment:.leading).panel()
    }

    private func proposal(_ move: TicketChat.Move) -> some View {
        let item = move.item
        return VStack(alignment:.leading,spacing:9) {
            Text(verbatim:"\(item.workspace.displayName) · \(item.projectGroupName) · \(item.identifier)").font(Type.code(13,weight:.bold))
            Text(verbatim:item.title).font(Type.body(size:16,weight:.semibold)).fixedSize(horizontal:false,vertical:true)
            HStack(spacing:14) {
                Text(verbatim:"\(item.status) → \(move.destination)").foregroundStyle(Palette.green)
                Spacer()
                Button("Skip") { session.dismiss(move) }.buttonStyle(GhostButton())
                Button("Move to \(move.destination)") { Task { await session.confirm(move,store:store) } }
                    .buttonStyle(PixelButton(color:move.destination == "Cancelled" ? Palette.recordFill : Palette.greenFill,compact:true))
                    .disabled(store.syncing || store.movingIDs.contains(item.id) || !store.canAsk)
            }.disabled(session.thinking)
        }.frame(maxWidth:.infinity,alignment:.leading).panel()
    }
}
