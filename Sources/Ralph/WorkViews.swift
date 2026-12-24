import SwiftUI
import RalphCore

/// One place to look: ChatGPT's take, everything in progress in ChatGPT's order, then everything
/// else that needs you by priority. No "current task": several tickets move at once.
struct TodayView: View {
    @EnvironmentObject var store: Store
    @State private var workspace = "All"
    @State private var status = "Open"
    @State private var grouped = true
    @State private var browsing = false
    @State private var collapsed = Set<String>()
    @State private var prsExpanded = true
    @State private var reviewsOnly = false

    var visibleRanked: [RankedItem] { store.ranked.filter { store.matching($0.item) } }
    var inProgress: Int { store.active.filter { $0.statusType == "started" && !$0.awaitingReview }.count }
    /// Everything in progress, in the order ChatGPT's take gives (its pick first), then Ralph's.
    var inProgressRanked: [RankedItem] {
        let started = visibleRanked.filter { $0.item.statusType == "started" && !$0.item.awaitingReview }
        guard let take = store.visibleTake else { return started }
        let order = ([take.pick].compactMap { $0 } + (take.order ?? [])).map { $0.lowercased() }
        let position = Dictionary(order.enumerated().map { ($0.element,$0.offset) },uniquingKeysWith:{ first,_ in first })
        func place(_ rank: RankedItem) -> Int { position[rank.item.id.lowercased()] ?? position[rank.item.identifier.lowercased()] ?? Int.max }
        return started.enumerated().sorted { (place($0.element),$0.offset) < (place($1.element),$1.offset) }.map(\.element)
    }
    var takeOrdered: Bool { store.visibleTake.map { $0.pick != nil || !($0.order ?? []).isEmpty } ?? false }
    /// Everything else you can move, most important first.
    var toDo: [RankedItem] { visibleRanked.filter { !($0.item.statusType == "started" && !$0.item.awaitingReview) && !$0.item.awaitingReview } }
    var linearReview: [RankedItem] { visibleRanked.filter { $0.item.awaitingReview && $0.item.workspace == .linear } }

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:24) {
                header
                // Both cards take the taller one's height, so there's no gap beside Ralph.
                HStack(alignment:.top,spacing:20) { judge.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading); ralphCard.frame(width:236) }
                    .fixedSize(horizontal:false,vertical:true)
                rankedSection("In progress",trailing:takeOrdered ? "IN RECOMMENDED ORDER" : "BY PRIORITY",rows:inProgressRanked,empty:"Nothing in progress.")
                if !store.reviewRequests.isEmpty { reviewsWaiting }
                rankedSection("To do",trailing:"EVERYTHING ELSE THAT NEEDS YOU · BY PRIORITY",rows:toDo,empty:store.search.isEmpty ? "Nothing else assigned and open." : "No tasks match your search.")
                if !linearReview.isEmpty { rankedSection("Linear in review",trailing:"STILL YOURS TO FOLLOW",rows:linearReview,empty:"") }
                board
                pullRequests
            }.padding(.horizontal,28).padding(.top,24).padding(.bottom,36)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment:.bottom,spacing:16) {
            VStack(alignment:.leading,spacing:9) {
                Text(store.shiftLabel.uppercased()).smallLabel(Palette.green)
                Text(store.dusk ? "Night desk." : "What now?").font(Type.pixel(20))
                HStack(spacing:8) {
                    statChip("\(store.active.count) open",color:Palette.text) { status = "Open"; workspace = "All" }
                    statChip("\(store.active.filter { !$0.awaitingReview }.count) need you",color:Palette.green) { status = "Needs me"; workspace = "All" }
                    statChip("\(inProgress) in progress",color:Palette.slate) { status = "In progress" }
                    if store.urgentCount > 0 { statChip("\(store.urgentCount) urgent",color:Palette.crust) { status = "Open" } }
                    statChip("\(store.reviewRequests.count) review\(store.reviewRequests.count == 1 ? "":"s")",color:store.reviewRequests.isEmpty ? Palette.secondary:Palette.crust) { prsExpanded = true; reviewsOnly = true }
                }
            }
            Spacer()
            VStack(alignment:.trailing,spacing:7) {
                Text("PRIORITY BOOST").smallLabel()
                ChipBar(selection:$store.state.preferences.shiftMode,options:[("Auto","Automatic"),("Linear","Linear"),("Local","Personal"),("All","All work")])
            }.help("Auto boosts Linear during the night shift and local tasks outside it")
        }
    }
    private func statChip(_ text: String,color: Color,action: @escaping () -> Void) -> some View {
        Button(action:action) { Text(text).font(Type.body(size:12,weight:.semibold)).foregroundStyle(color) }.buttonStyle(GhostButton(color:color))
            .overlay(PixelRect(notch:2).strokeBorder(Palette.line,lineWidth:1.5))
    }

    // MARK: Ranked sections

    private func rankedSection(_ title: String,trailing: String,rows: [RankedItem],empty: String) -> some View {
        let pick = store.visibleTake?.pickedItem(in:store.state.items)?.id
        return VStack(alignment:.leading,spacing:10) {
            HStack(alignment:.firstTextBaseline,spacing:10) {
                SectionHeading(title:"\(title) · \(rows.count)",trailing:trailing)
            }
            if rows.isEmpty { Text(empty).font(Type.body(size:12.5)).foregroundStyle(Palette.secondary).padding(.vertical,6) }
            else {
                LazyVStack(spacing:0) {
                    ForEach(Array(rows.enumerated()),id:\.element.id) { index,rank in
                        if index > 0 { InkRule() }
                        WorkRow(item:rank.item,rank:index+1,reason:rank.item.id == pick ? "Recommended pick" : rank.reasons.first ?? "")
                    }
                }.sticker(padding:0,shadow:3,line:1.5)
            }
        }
    }

    private var ralphCard: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:6) { PixelStar().frame(width:10,height:10); Text("\(store.streak)-DAY STREAK").smallLabel(Palette.ochre) }
            LiveRalph(mood:store.mood).frame(height:118).frame(maxWidth:.infinity)
            Text(moodTitle).font(Type.body(size:16,weight:.bold)).fixedSize(horizontal:false,vertical:true)
            Text(moodDetail).font(Type.body(size:12)).foregroundStyle(Palette.secondary).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
            InkRule()
            Button { QuickBar.shared.open() } label: { Label("Record a call",systemImage:"mic") }.buttonStyle(QuietButton(compact:true))
                .help(store.state.preferences.quickBarShortcut == "Off" ? "Open the quick bar" : "Or press \(store.state.preferences.quickBarShortcut) in any app")
        }.frame(maxHeight:.infinity,alignment:.top).sticker(Palette.panel,padding:18,shadow:4)
    }
    private var moodTitle: String {
        switch store.mood {
        case .alert: return "\(store.urgentCount) urgent or overdue."
        case .letter: return "A letter for you."
        case .happy: return "All clear."
        case .asleep: return "Off hours."
        case .idle: return "\(inProgress) moving, \(toDo.count) to do."
        }
    }
    private var moodDetail: String {
        switch store.mood {
        case .alert: return "Urgent and overdue work can interrupt the shift. Blocked work moves down."
        case .letter: return "\(store.reviewRequests.count) pull request\(store.reviewRequests.count == 1 ? "" : "s") waiting for your review."
        case .happy: return "Pick the next thing, or take a real break."
        case .asleep: return "Your work day starts at \(String(format:"%02d:00",store.state.preferences.workdayStart)). The queue will keep."
        case .idle: return "ChatGPT's take sets the order of what's in progress. Everything else is sorted by priority."
        }
    }

    // MARK: ChatGPT's take

    @ViewBuilder private var judge: some View {
        if let take = store.visibleTake {
            let status = store.takeStatus ?? .fresh
            VStack(alignment:.leading,spacing:12) {
                HStack(spacing:10) {
                    Text("\(take.displayAuthor.uppercased())'S TAKE").font(Type.body(size:10,weight:.heavy)).tracking(0.9).foregroundStyle(Palette.plum)
                    Text("written \(take.writtenAt.formatted(date:.omitted,time:.shortened)) · until \(Dates.dayString(take.expiry(store.state.preferences),timeZone:store.state.preferences.timeZone) == Dates.dayString(store.now,timeZone:store.state.preferences.timeZone) ? "":"tomorrow ")\(take.expiry(store.state.preferences).formatted(date:.omitted,time:.shortened))").font(Type.body(size:11)).foregroundStyle(Palette.secondary)
                    if status == .shiftChanged { Badge(text:"Shift changed",color:Palette.ochre) }
                    if status == .pickClosed { Badge(text:"Pick closed",color:Palette.ochre) }
                    Spacer()
                    Button { store.askChatGPTForTake() } label: { Label(store.askingChatGPT ? "Asking…" : "Ask again",systemImage:"arrow.clockwise") }
                        .buttonStyle(GhostButton(color:Palette.plum)).disabled(!store.canAsk || store.askingChatGPT).help("Ask ChatGPT for a fresh take (⌘J)")
                    Button { store.dismissTake() } label: { Image(systemName:"xmark").font(.system(size:11,weight:.bold)) }.buttonStyle(GhostButton(color:Palette.secondary)).help("Dismiss this take")
                }
                Text(take.headline).font(Type.body(size:16,weight:.semibold)).fixedSize(horizontal:false,vertical:true)
                if let item = take.pickedItem(in:store.state.items) {
                    Button { store.selectedItem = item } label: {
                        HStack(spacing:8) { Image(systemName:"arrow.right"); Text(item.identifier).font(Type.code(11.5,weight:.semibold)); Text(item.title).lineLimit(1) }.font(Type.body(size:12.5,weight:.semibold))
                    }.buttonStyle(GhostButton(color:Palette.plum))
                }
                if !take.reasons.isEmpty {
                    VStack(alignment:.leading,spacing:6) { ForEach(take.reasons,id:\.self) { reason in HStack(alignment:.firstTextBaseline,spacing:9) { PixelDot(color:Palette.plum); Text(reason).font(Type.body(size:12.5)).foregroundStyle(Palette.secondary).fixedSize(horizontal:false,vertical:true) } } }
                }
                askStatus
                if status == .shiftChanged { Text("Written before the night shift — Linear has joined the ranking since. Ask for a fresh take.").font(Type.body(size:11.5)).foregroundStyle(Palette.ochre) }
                if status == .pickClosed { Text("The pick is closed or no longer assigned to you.").font(Type.body(size:11.5)).foregroundStyle(Palette.ochre) }
            }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).opacity(status == .fresh ? 1:0.82)
                .sticker(Palette.panel,padding:18,shadow:4,outline:Palette.plum)
        } else if store.state.preferences.agentSnapshot {
            VStack(alignment:.leading,spacing:12) {
                Text("CHATGPT'S TAKE").font(Type.body(size:10,weight:.heavy)).tracking(0.9).foregroundStyle(Palette.plum)
                Text("No take yet. ChatGPT reads your queue and picks what to take on next, then orders everything in progress.").font(Type.body(size:15,weight:.semibold)).fixedSize(horizontal:false,vertical:true)
                HStack(spacing:10) {
                    Button { store.askChatGPTForTake() } label: { Label(store.askingChatGPT ? "Asking ChatGPT…" : "Ask ChatGPT now",systemImage:"sparkles") }
                        .buttonStyle(PixelButton(color:Palette.plum)).disabled(!store.canAsk || store.askingChatGPT).help("⌘J")
                    Button { store.copy(store.askCodexPrompt,message:"Prompt copied — paste it into Codex") } label: { Label("Copy ask",systemImage:"doc.on.doc") }.buttonStyle(QuietButton(compact:true))
                        .help("Paste into a Codex session instead, if you want to talk it through")
                }
                askStatus
            }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                .sticker(Palette.panel,padding:18,shadow:4,outline:Palette.plum)
        }
    }

    @ViewBuilder private var askStatus: some View {
        if store.askingChatGPT {
            HStack(spacing:8) {
                ProgressView().controlSize(.small)
                Text("ChatGPT is reading your queue…")
                    .font(Type.body(size:11.5)).foregroundStyle(Palette.secondary)
            }
        } else if let problem = store.askProblem {
            Text(problem).font(Type.body(size:11.5,weight:.semibold)).foregroundStyle(Palette.crust).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
        }
    }

    // MARK: Reviews and then

    private var reviewsWaiting: some View {
        VStack(alignment:.leading,spacing:10) {
            SectionHeading(title:"Reviews waiting",trailing:"\(store.reviewRequests.count) FROM GITHUB")
            VStack(spacing:0) {
                ForEach(Array(store.reviewRequests.enumerated()),id:\.element.id) { index,pr in
                    if index > 0 { InkRule() }
                    PRRow(pr:pr)
                }
            }.sticker(padding:0,shadow:3,line:1.5,outline:Palette.crust)
        }
    }

    // MARK: Everything assigned to you

    var filtered: [WorkItem] {
        let order = Dictionary(uniqueKeysWithValues:store.ranked.enumerated().map { ($0.element.id,$0.offset) })
        let overlays = store.state.overlays
        return store.myItems.filter { item in
            guard store.visibleInHistory(item), store.matching(item) else { return false }
            if workspace != "All" && item.workspace.rawValue != workspace { return false }
            switch status {
            case "Open": return !item.isClosed
            case "Needs me": return !item.isClosed && !item.awaitingReview && overlays[item.id]?.blocked != true
            case "In progress": return item.status == "In Progress"
            case "Waiting / review": return ["Under Review","Shipped","In Review"].contains(item.status)
            case "Closed · 7 days": return item.isClosed
            case "Pinned": return overlays[item.id]?.pinned == true
            case "Blocked": return overlays[item.id]?.blocked == true && !item.isClosed
            case "Snoozed": return (overlays[item.id]?.snoozedUntil ?? .distantPast) > Date()
            default: return true
            }
        }.sorted { (order[$0.id] ?? Int.max,$0.title) < (order[$1.id] ?? Int.max,$1.title) }
    }
    private var board: some View {
        let items = filtered, groups = WorkItemGroup.groups(items)
        let counts = Dictionary(grouping:store.active,by:\.workspace.rawValue).mapValues(\.count)
        return VStack(alignment:.leading,spacing:14) {
            HStack(alignment:.firstTextBaseline) {
                GroupHeader(title:"Browse everything assigned to you",count:items.count,color:Palette.slate,collapsed:!browsing) { browsing.toggle() }
                Spacer()
                Button { store.showingNewTask = true } label: { Label("New task",systemImage:"plus") }.buttonStyle(QuietButton(compact:true)).help("Add a local task (⌘T)")
            }
            if browsing {
            HStack(spacing:12) {
                ChipBar(selection:$workspace,options:[("All","All")] + Workspace.allCases.map { ($0.displayName,$0.rawValue) },counts:counts.merging(["All":store.active.count]) { $1 })
                RalphPicker(label:"Status",selection:$status,options:["Open","Needs me","In progress","Waiting / review","Pinned","Blocked","Snoozed","Closed · 7 days","Everything"].map { ($0,$0) },compact:true).frame(width:210)
                Spacer(minLength:0)
            }
            HStack(spacing:14) {
                Toggle("Group by project",isOn:$grouped).toggleStyle(PixelSwitch())
                if grouped {
                    Button(groups.allSatisfy { collapsed.contains($0.id) } ? "Expand all" : "Collapse all") {
                        collapsed = groups.allSatisfy { collapsed.contains($0.id) } ? [] : Set(groups.map(\.id))
                    }.buttonStyle(GhostButton()).disabled(groups.isEmpty)
                }
                Spacer()
                Text("Assigned to you, including shared · closed history 7 days").font(Type.body(size:11)).foregroundStyle(Palette.secondary)
            }
            if items.isEmpty { EmptyState(icon:"tray",title:"Nothing here",detail:"Try another filter, or connect a workspace in Settings.").sticker(padding:0,shadow:3,line:1.5) }
            else if grouped {
                ForEach(groups) { group in
                    VStack(alignment:.leading,spacing:8) {
                        GroupHeader(title:group.title,count:group.items.count,color:Palette.workspace(group.workspace),collapsed:collapsed.contains(group.id)) {
                            if !collapsed.insert(group.id).inserted { collapsed.remove(group.id) }
                        }
                        if !collapsed.contains(group.id) { RowStack(items:group.items) }
                    }
                }
            } else { RowStack(items:items) }
            } else { Text("Filters for waiting, review, pinned, blocked, snoozed and closed work, by project.").font(Type.body(size:11.5)).foregroundStyle(Palette.secondary) }
        }.onChange(of:workspace) { _,_ in collapsed = [] }
            .onChange(of:store.search) { _,_ in collapsed = [] }
    }

    // MARK: Pull requests

    private var pullRequests: some View {
        let prs = store.state.pullRequests.filter { (!reviewsOnly || $0.reviewRequested) && (store.search.isEmpty || "\($0.title) \($0.repository)".localizedCaseInsensitiveContains(store.search)) }
        return VStack(alignment:.leading,spacing:10) {
            HStack(spacing:12) {
                GroupHeader(title:"Pull requests · \(store.state.preferences.githubUsername)",count:prs.count,color:Palette.green,collapsed:!prsExpanded) { prsExpanded.toggle() }
                Toggle("Reviews only",isOn:$reviewsOnly).toggleStyle(PixelCheckbox()).fixedSize()
            }
            if prsExpanded {
                if prs.isEmpty { Text(store.state.sync["GitHub"] == nil ? "Connect GitHub in Settings to bring in your PRs and review requests." : "No open pull requests in this view.").font(Type.body(size:12.5)).foregroundStyle(Palette.secondary) }
                else { VStack(spacing:0) { ForEach(Array(prs.enumerated()),id:\.element.id) { index,pr in if index > 0 { InkRule() }; PRRow(pr:pr) } }.sticker(padding:0,shadow:3,line:1.5) }
                Text("Listing a PR here isn't a merge-readiness check. CI, approvals and previews stay in GitHub.").font(Type.body(size:11)).foregroundStyle(Palette.secondary)
            }
        }
    }
}

struct GroupHeader: View {
    var title: String; var count: Int; var color: Color; var collapsed: Bool; var action: () -> Void
    var body: some View {
        Button(action:action) {
            HStack(spacing:10) {
                PixelChevron().frame(width:9,height:5).rotationEffect(.degrees(collapsed ? -90:0))
                Text(title).font(Type.body(size:14,weight:.bold))
                Text("\(count)").font(Type.body(size:10.5,weight:.bold,design:.monospaced)).foregroundStyle(color).padding(.horizontal,6).padding(.vertical,2)
                    .background(PixelRect(notch:1.5).fill(color.opacity(0.12)))
                Spacer(minLength:0)
            }.padding(.vertical,4).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("\(collapsed ? "Expand" : "Collapse") \(title), \(count)")
    }
}

/// Rows inside one sticker, separated by rules.
struct RowStack: View {
    var items: [WorkItem]
    var body: some View {
        VStack(spacing:0) { ForEach(Array(items.enumerated()),id:\.element.id) { index,item in if index > 0 { InkRule() }; WorkRow(item:item) } }
            .sticker(padding:0,shadow:3,line:1.5)
    }
}

struct WorkRow: View {
    @EnvironmentObject var store: Store
    let item: WorkItem
    var rank: Int? = nil
    var reason: String = ""
    @State private var hovering = false
    var body: some View {
        let overlay = store.state.overlays[item.id]
        Button { store.selectedItem = item } label: {
            HStack(spacing:13) {
                if let rank { Text("\(rank)").font(Type.code(11,weight:.bold)).foregroundStyle(Palette.secondary).frame(width:16) }
                Image(systemName:overlay?.pinned == true ? "pin.fill" : overlay?.blocked == true ? "hand.raised.fill" : item.isClosed ? "checkmark.circle.fill" : item.statusType == "started" ? "circle.lefthalf.filled":"circle")
                    .font(.system(size:13,weight:.semibold)).foregroundStyle(overlay?.blocked == true ? Palette.crust:Palette.workspace(item.workspace)).frame(width:18)
                VStack(alignment:.leading,spacing:5) {
                    Text(item.title).font(Type.body(size:13.5,weight:.semibold)).lineLimit(2).multilineTextAlignment(.leading).strikethrough(item.isClosed,color:Palette.secondary)
                    HStack(spacing:8) {
                        Text(item.identifier).font(Type.code(10.5,weight:.medium))
                        Text(item.projectGroupName).font(Type.body(size:11))
                        if let due = item.dueDate { Text("Due \(due)").font(Type.body(size:11,weight:.semibold)).foregroundStyle(Palette.crust) }
                        if item.workspace != .personal, item.assigneeLabel != "Assigned to you" { Text(item.assigneeLabel).font(Type.body(size:11)).lineLimit(1) }
                        if !reason.isEmpty { Text("· \(reason)").font(Type.body(size:11)).lineLimit(1) }
                    }.foregroundStyle(Palette.secondary)
                }
                Spacer(minLength:8)
                Badge(text:item.workspace.displayName,color:Palette.workspace(item.workspace))
                VStack(alignment:.trailing,spacing:4) {
                    Text(item.priorityName).font(Type.body(size:11,weight:.bold)).foregroundStyle(item.priority == 1 ? Palette.crust:Palette.secondary)
                    Text(item.status).font(Type.body(size:11)).foregroundStyle(Palette.secondary)
                }.frame(width:96,alignment:.trailing)
                Image(systemName:"chevron.right").font(.system(size:10,weight:.bold)).foregroundStyle(Palette.secondary.opacity(hovering ? 1:0.5))
            }.padding(.horizontal,16).padding(.vertical,12).background(hovering ? Palette.raised.opacity(0.75):Color.clear).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovering = $0 }
    }
}

struct PRRow: View {
    @EnvironmentObject var store: Store
    let pr: PullRequest
    @State private var hovering = false
    var body: some View {
        HStack(spacing:14) {
            Image(systemName:"arrow.triangle.pull").font(.system(size:14,weight:.semibold)).foregroundStyle(pr.reviewRequested ? Palette.crust:Palette.green).frame(width:18)
            VStack(alignment:.leading,spacing:4) {
                Text(pr.title).font(Type.body(size:13.5,weight:.semibold)).lineLimit(1)
                Text("\(pr.repository) #\(pr.number)").font(Type.code(10.5)).foregroundStyle(Palette.secondary)
            }
            Spacer()
            Badge(text:pr.draft ? "Draft":pr.reviewRequested ? "Review requested":"Open",color:pr.reviewRequested ? Palette.crust:Palette.green)
            Button("Open ↗") { store.open(pr.url) }.buttonStyle(QuietButton(compact:true))
        }.padding(.horizontal,16).padding(.vertical,11).background(hovering ? Palette.raised.opacity(0.75):Color.clear).onHover { hovering = $0 }
    }
}

struct TaskDetail: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let itemID: String
    var item: WorkItem? { store.state.items.first { $0.id == itemID } }
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            if let item {
                HStack(spacing:8) { Badge(text:item.workspace.displayName,color:Palette.workspace(item.workspace)); Text(item.identifier).font(Type.code(11.5,weight:.semibold)).foregroundStyle(Palette.secondary); Spacer(); Button { dismiss() } label: { Image(systemName:"xmark") }.buttonStyle(QuietButton(compact:true)).keyboardShortcut(.cancelAction) }
                Text(item.title).font(Type.body(size:24,weight:.bold)).fixedSize(horizontal:false,vertical:true)
                HStack(spacing:8) { Badge(text:item.status,color:Palette.slate); Badge(text:item.priorityName,color:item.priority == 1 ? Palette.crust:Palette.secondary); Text(item.projectGroupName).font(Type.body(size:12)).foregroundStyle(Palette.secondary); Spacer() }
                if item.workspace != .personal { Label(item.assigneeLabel,systemImage:"person").font(Type.body(size:12)).foregroundStyle(Palette.secondary) }
                if !item.detail.isEmpty { ScrollView { Text(item.detail).font(Type.body(size:13)).lineSpacing(3).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading) }.frame(maxHeight:150).padding(12).background(PixelRect(notch:2).fill(Palette.raised.opacity(0.6))) }
                if let rank = store.ranked.first(where: { $0.id == item.id }) {
                    VStack(alignment:.leading,spacing:7) {
                        Text("PRIORITY EXPLAINED · \(rank.score) POINTS").smallLabel()
                        ForEach(rank.reasons,id:\.self) { reason in HStack(spacing:9) { PixelDot(); Text(reason).font(Type.body(size:12.5)).foregroundStyle(Palette.secondary) } }
                    }.frame(maxWidth:.infinity,alignment:.leading).sticker(Palette.raised.opacity(0.6),padding:14,shadow:0,line:1.5,outline:Palette.line)
                }
                HStack(spacing:18) {
                    Toggle("Pin for me",isOn:Binding(get:{store.state.overlays[itemID]?.pinned ?? false},set:{ value in store.overlay(itemID) { $0.pinned = value } })).toggleStyle(PixelCheckbox())
                    Toggle("Blocked",isOn:Binding(get:{store.state.overlays[itemID]?.blocked ?? false},set:{value in store.overlay(itemID) { $0.blocked = value }})).toggleStyle(PixelCheckbox())
                    Spacer()
                }
                VStack(alignment:.leading,spacing:6) {
                    FieldLabel(text:"Private note")
                    RalphEditor(text:Binding(get:{store.state.overlays[itemID]?.note ?? ""},set:{value in store.overlay(itemID) { $0.note = value }}),placeholder:"Only on this Mac. Never synced or shared with ChatGPT.",minHeight:90)
                }
                HStack(spacing:10) {
                    if item.workspace == .personal { Button(item.isClosed ? "Reopen":"Complete task") { store.togglePersonal(item.id) }.buttonStyle(PixelButton()) }
                    else { Button { store.open(item.url) } label: { Label("Open original",systemImage:"arrow.up.right") }.buttonStyle(PixelButton()) }
                    let card = store.prompt(for:item)
                    Button("Copy “\(card.title)” prompt") {
                        let context = "Task: \(item.title)\nTicket: \(item.url ?? item.identifier)\nProject: \(item.project)\n\(item.detail)"
                        store.copy(card.rendered(context:context))
                    }.buttonStyle(GhostButton())
                    Spacer()
                }
            } else {
                EmptyState(icon:"tray",title:"Task no longer in this snapshot",detail:"It may have been completed or reassigned in its source workspace.")
                Button("Close") { dismiss() }.buttonStyle(QuietButton())
            }
        }.padding(28).frame(width:660).background(Palette.background).foregroundStyle(Palette.text)
    }
}

struct NewTaskView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State private var title = ""
    @State private var project = "Personal"
    @State private var due = ""
    @State private var priority = 3
    var dueValid: Bool { due.isEmpty || Dates.day(due) != nil }
    var valid: Bool { !title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && dueValid }
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            HStack(spacing:12) {
                RalphSprite(mood:.letter).frame(width:44,height:44)
                VStack(alignment:.leading,spacing:4) {
                    Text("A task for you.").font(Type.pixel(14))
                    Text("Local tasks stay on this Mac. Work tickets stay in their own boards.").font(Type.body(size:12)).foregroundStyle(Palette.secondary)
                }
            }
            RalphTextField(title:"What needs doing?",placeholder:"e.g. Reply to the Ledger invoice thread",text:$title,onSubmit:add)
            HStack(alignment:.top,spacing:12) {
                RalphTextField(title:"Project",placeholder:"Personal",text:$project)
                VStack(alignment:.leading,spacing:6) {
                    RalphTextField(title:"Due date",placeholder:"YYYY-MM-DD, optional",text:$due,icon:"calendar")
                    if !dueValid { Text("Use YYYY-MM-DD, like \(Dates.dayString()).").font(Type.body(size:11)).foregroundStyle(Palette.crust) }
                }
            }
            VStack(alignment:.leading,spacing:6) {
                FieldLabel(text:"Priority")
                ChipBar(selection:$priority,options:[("Urgent",1),("High",2),("Medium",3),("Low",4),("None",0)])
            }
            HStack { Button("Cancel") { dismiss() }.buttonStyle(GhostButton(color:Palette.secondary)).keyboardShortcut(.cancelAction); Spacer(); Button("Add task",action:add).buttonStyle(PixelButton()).disabled(!valid).keyboardShortcut(.defaultAction) }
        }.padding(28).frame(width:520).background(Palette.background).foregroundStyle(Palette.text)
    }
    private func add() { guard valid else { return }; store.addTask(title:title,project:project,priority:priority,due:due.isEmpty ? nil:due); dismiss() }
}
