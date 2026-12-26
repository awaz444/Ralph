import SwiftUI
import RalphCore

extension Store {
    func checkMerges() async {
        guard !demo, !locked else { return }
        let user = state.preferences.githubUsername
        recentMerges = []
        guard !user.isEmpty, let token = await keychainToken("github",allowPrompt:false) else {
            mergeStatus = "Connect GitHub for merged PRs."
            return
        }
        mergeStatus = "Checking GitHub…"
        do {
            let matches = try await GitHubService.recentMerges(token:token,username:user)
            guard !Task.isCancelled, user == state.preferences.githubUsername else { return }
            recentMerges = matches
            mergeStatus = "Checked \(matches.count) recent merges by you."
        } catch {
            if !Task.isCancelled { mergeStatus = "Couldn’t check merged PRs. Refresh to retry." }
        }
    }

    func finishTicket(_ item: WorkItem, to destination: LinearCompletion.Destination = .done, fromChat: Bool = false) async throws {
        func current() -> Bool {
            !demo && !locked && !readOnly && !syncing && (fromChat ? route == .chat && canAsk && selectedItem == nil : route == .stale) &&
            state.items.first(where:{ $0.id == item.id }) == item &&
            (fromChat || state.overlays[item.id]?.blocked != true)
        }
        guard current(), !movingIDs.contains(item.id) else { throw AppError.message("Review the latest ticket first.") }
        movingIDs.insert(item.id)
        defer { movingIDs.remove(item.id) }
        guard let token = await keychainToken("linear",allowPrompt:false), current() else {
            throw AppError.message("Check your Linear connection and review the ticket again.")
        }
        let finished = try await LinearCompletion.finish(item,to:destination,token:token,stillAllowed:current)
        guard let index = state.items.firstIndex(where:{ $0 == item }) else {
            throw AppError.message("Linear updated the ticket. Refresh to see the current list.")
        }
        state.items[index] = finished
        if finished.statusType == "completed" { recordWorkDay() }
        flush()
        notice = "\(item.identifier) moved to \(finished.status) in Linear"
    }
}

struct TicketReviewView: View {
    @EnvironmentObject private var store: Store
    @State private var filter = "All"
    @State private var result = "All results"
    @AppStorage("smartStaleOnOpen") private var automatic = false
    private struct Request {
        let item: WorkItem
        let destination: LinearCompletion.Destination
    }
    @State private var pending: Request?
    @State private var problem: String?
    @State private var deferredID: String?

    var body: some View {
        let all = store.staleTickets
        let rows = all.filter { row in
            guard store.matching(row.item) else { return false }
            if result != "All results" {
                let finding = store.finding(row)
                if result == "Recent activity" {
                    guard finding?.recentActivity(row,now:store.now,days:store.state.preferences.staleDays) == true else { return false }
                } else if (finding?.verdict.label ?? "Unchecked") != result && finding?.action?.rawValue != result { return false }
            }
            switch filter {
            case "Merged PR": return row.mergedPR != nil
            case "In progress": return row.item.statusType == "started" && !row.item.awaitingReview
            case "All": return true
            default: return row.item.workspace.rawValue == filter
            }
        }
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                HStack {
                    Text("Stale tickets").font(Type.pixel(18))
                    Badge(text:"\(all.count) to review",color:Palette.plum)
                    Spacer()
                    RalphStepper(label:"Days idle",value:$store.state.preferences.staleDays,range:1...90,labelWidth:70)
                }
                ChipBar(selection:$filter,options:[("All","All"),("Merged PR","Merged PR"),("In progress","In progress")] +
                        Workspace.allCases.filter { $0 != .personal }.map { ($0.displayName,$0.rawValue) })
                VStack(alignment:.leading,spacing:6) {
                    Text("Likely done comes first. Recent discussions move down the list.")
                        .font(Type.body(size:14,weight:.semibold))
                    Text("Ralph checks linked PRs and ticket IDs in PR titles. Blocked and snoozed tickets stay out of this list. " + store.mergeStatus)
                        .font(Type.body(size:12)).foregroundStyle(Palette.secondary)
                    if let date = store.state.sync["Linear"]?.date {
                        Text("Linear last synced \(date.formatted(date:.abbreviated,time:.shortened))").font(Type.body(size:11)).foregroundStyle(Palette.secondary)
                    }
                }
                if !store.demo { CodeReviewControls(rows:rows,result:$result,automatic:$automatic) }
                if let issue = problem {
                    HStack {
                        Text(issue).font(Type.body(size:13,weight:.semibold)).foregroundStyle(Palette.crust).fixedSize(horizontal:false,vertical:true)
                        Spacer()
                        Button("Dismiss") { problem = nil }.buttonStyle(GhostButton())
                    }
                }
                if let id = deferredID {
                    HStack {
                        Text("Review postponed for 7 days. The ticket stays on Today.").font(Type.body(size:12))
                        Button("Undo") { store.overlay(id) { $0.reviewAfter = nil }; deferredID = nil }.buttonStyle(GhostButton())
                    }
                }
                if rows.isEmpty {
                    EmptyState(icon:"checkmark.circle",title:all.isEmpty ? "Nothing to review" : "No matching tickets",
                               detail:all.isEmpty ? "Try fewer idle days or refresh your connections." : "Try a different filter or clear the search.")
                } else {
                    LazyVStack(alignment:.leading,spacing:14) {
                        ForEach(rows) { row in card(row) }
                    }
                }
            }.padding(28).frame(maxWidth:.infinity,alignment:.leading)
        }
        .task {
            if automatic && store.canAsk && !store.auditUnavailable { store.reviewCode([],automatic:true) }
            else { await store.checkMerges() }
        }
        .onChange(of:automatic) { _,enabled in
            if enabled { store.reviewCode([],automatic:true) } else { store.auditTask?.cancel() }
        }
        .alert("Move \(pending?.item.identifier ?? "ticket") to \(pending?.destination.rawValue ?? "")?",isPresented:Binding(
            get:{ pending != nil },set:{ if !$0 { pending = nil } }),presenting:pending) { request in
            Button("Keep current status",role:.cancel) {}
            Button("Move to \(request.destination.rawValue)",role:.destructive) { submit(request) }
        } message: { request in
            Text("\(request.item.projectGroupName) · \(request.item.title)\n\nThis changes the shared Linear status from \(request.item.status) to \(request.destination.rawValue).")
        }
    }

    private func submit(_ request: Request) {
        problem = nil
        Task {
            do { try await store.finishTicket(request.item,to:request.destination) }
            catch { problem = request.item.identifier + " · " + error.localizedDescription }
        }
    }

    private func card(_ row: TicketReview) -> some View {
        let item = row.item
        return VStack(alignment:.leading,spacing:10) {
            HStack(spacing:10) {
                Badge(text:item.workspace.displayName,color:Palette.workspace(item.workspace))
                Text(item.identifier).font(Type.code(12,weight:.bold))
                Text(item.status).font(Type.body(size:12,weight:.semibold)).foregroundStyle(Palette.secondary)
                Spacer()
                if store.finding(row)?.recentActivity(row,now:store.now,days:store.state.preferences.staleDays) == true {
                    Badge(text:"Recent activity",color:Palette.green)
                }
                Text(row.observed ? "Seen unchanged for \(row.days)d" : "Updated \(row.days)d ago")
                    .font(Type.body(size:12,weight:.bold)).foregroundStyle(Palette.plum)
                    .help(row.since.formatted(date:.complete,time:.shortened))
            }
            Button { store.selectedItem = item } label: {
                Text(item.title).font(Type.body(size:15,weight:.bold)).multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
            }.buttonStyle(.plain)
            Text(item.projectGroupName + (item.dueDate.map { " · Due " + $0 } ?? "") + (row.observed ? " · Based on local snapshots" : ""))
                .font(Type.body(size:12)).foregroundStyle(Palette.secondary)
            if let finding = store.finding(row) {
                if let date = finding.lastComment {
                    Text("Last comment \(date.formatted(.relative(presentation:.named)))").font(Type.body(size:12)).foregroundStyle(Palette.secondary)
                }
                CodeFindingView(finding:finding)
            }
            if !store.demo {
                Button(store.finding(row) == nil ? "Check with ChatGPT" : "Recheck with ChatGPT") {
                    store.reviewCode([row])
                }.buttonStyle(GhostButton()).disabled(!store.canAsk || store.auditTask != nil || store.auditUnavailable)
            }
            if let pr = row.openPR { link(pr,"Open PR",Palette.crust) }
            if let pr = row.mergedPR {
                link(pr,"Merged " + (pr.mergedAt?.formatted(date:.abbreviated,time:.omitted) ?? ""),Palette.green)
                if row.openPR == nil && store.finding(row) == nil {
                    Text("The PR merged and the ticket is still open. Check whether anything remains.")
                        .font(Type.body(size:12,weight:.medium)).foregroundStyle(Palette.green)
                }
            }
            HStack(spacing:12) {
                Button("Open original ↗") { store.open(item.url) }.buttonStyle(QuietButton(compact:true)).disabled(item.url == nil)
                Button("Review in 7 days") {
                    store.overlay(item.id) { $0.reviewAfter = Date().addingTimeInterval(7 * 86400) }
                    deferredID = item.id
                }.buttonStyle(GhostButton()).disabled(store.readOnly || store.movingIDs.contains(item.id))
                Spacer()
                if item.workspace == .linear {
                    if item.linearID == nil && !store.demo {
                        Text("Refresh Linear to move tickets").font(Type.body(size:11)).foregroundStyle(Palette.secondary)
                    } else {
                        Menu {
                            ForEach(LinearCompletion.destinations(for:item),id:\.self) { destination in
                                Button(role:destination.closes ? .destructive : nil) {
                                    let request = Request(item:item,destination:destination)
                                    if destination.closes { pending = request } else { submit(request) }
                                } label: { Text(destination.rawValue) }
                            }
                        } label: {
                            Label(store.movingIDs.contains(item.id) ? "Moving…" : "Move to…",systemImage:"arrow.right.square")
                                .font(Type.body(size:12,weight:.bold)).foregroundStyle(Palette.green)
                        }.menuStyle(.borderlessButton).fixedSize()
                            .disabled(store.movingIDs.contains(item.id) || store.syncing || store.demo || store.readOnly)
                    }
                }
            }
        }.frame(maxWidth:.infinity,alignment:.leading).sticker(Palette.panel,padding:16,shadow:3,line:1.5)
    }

    private func link(_ pr: PullRequest,_ label: String,_ color: Color) -> some View {
        Button { store.open(pr.url) } label: {
            Label("\(label) · \(pr.repository) #\(pr.number) · \(pr.title)",systemImage:"arrow.up.right")
                .font(Type.body(size:12,weight:.semibold)).lineLimit(2).foregroundStyle(color)
        }.buttonStyle(.plain)
    }
}

/// Outside the scroll view so the queue stays visible even when browsing the board.
struct StaleStrip: View {
    @EnvironmentObject var store: Store
    var body: some View {
        let rows = store.staleTickets
        if !rows.isEmpty {
            HStack(spacing:16) {
                VStack(alignment:.leading,spacing:5) {
                    Label("\(rows.count) stale",systemImage:"clock.arrow.circlepath")
                        .font(Type.body(size:13,weight:.bold)).foregroundStyle(Palette.crust)
                    Text("CHECK STATUS").smallLabel(Palette.secondary)
                }.fixedSize()
                VStack(alignment:.leading,spacing:5) {
                    ForEach(rows.prefix(2)) { row in
                        Button { store.selectedItem = row.item } label: {
                            HStack(spacing:8) {
                                Text(row.item.identifier).font(Type.code(11,weight:.bold))
                                Text(row.item.title).lineLimit(1).font(Type.body(size:12.5,weight:.semibold))
                                Spacer(minLength:0)
                                Text(summary(row)).font(Type.body(size:11,weight:.bold)).foregroundStyle(Palette.secondary).fixedSize()
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
                Button("Review all") { store.search = ""; store.route = .stale }.buttonStyle(QuietButton(compact:true))
            }.padding(.horizontal,26).padding(.vertical,11).background(Palette.ochre.opacity(0.09))
            InkRule()
        }
    }

    private func summary(_ row: TicketReview) -> String {
        let age = row.observed ? "Seen \(row.days)d" : "\(row.days)d idle"
        if let finding = store.finding(row) { return finding.verdict.label + " · " + age }
        if row.openPR != nil { return "PR open · " + age }
        if row.mergedPR != nil { return "PR merged · " + age }
        return age
    }
}
