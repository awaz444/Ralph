import SwiftUI
import RalphCore

extension Store {
    func finding(_ row:TicketReview) -> AuditFinding? {
        auditBook.finding(row,now:now)
    }

    func saveAudit(_ updated:AuditBook) throws {
        try updated.save(repository.root)
        auditBook = updated
    }

    // Refresh assignments without occupying the desk-wide sync lock. If a
    // move or a full sync wins the race, its newer state takes precedence.
    private func updateQueue(_ workspace: Workspace, fetch: () async throws -> [WorkItem]) async -> Bool {
        let before = state.items.filter { $0.workspace == workspace }
        do {
            let fresh = try await fetch()
            guard !Task.isCancelled, canAsk, !syncing, movingIDs.isEmpty,
                  before == state.items.filter({ $0.workspace == workspace }) else { return false }
            state.replaceItems(fresh,workspace:workspace)
            let key = workspace == .linear ? "Linear" : workspace.rawValue
            state.sync[key] = SyncStamp(label:"Live read",count:fresh.count)
            errors.removeValue(forKey:key)
            return true
        } catch { return false }
    }

    func reviewCode(_ selection:[TicketReview], automatic:Bool = false) {
        guard canAsk, auditTask == nil, automatic || !selection.isEmpty, !auditUnavailable else { return }
        auditStatus = "Checking for new activity…"
        auditTask = Task {
            defer { auditTask = nil }
            guard let cli = CodexAsk.findCLI() else {
                auditStatus = "Install Codex and sign in with ChatGPT to review tickets."
                return
            }
            let linear = await keychainToken("linear",allowPrompt:false)
            let token = await keychainToken("github",allowPrompt:false) ?? ""
            let session = TicketAudit(token:token,cli:cli,linearToken:linear)
            var missed = [String]()
            if automatic, let linear, !Task.isCancelled {
                let ok = await updateQueue(.linear) { try await LinearService.fetchAPI(token:linear) }
                if !ok { missed.append("Linear") }
            }
            if automatic && !Task.isCancelled { await checkMerges() }
            let rows = automatic ? staleTickets : selection
            let groups = Dictionary(grouping:rows,by:{ $0.item.projectGroupKey })
            var seen = Set<String>()
            var todo = rows.map { $0.item.projectGroupKey }.filter { seen.insert($0).inserted }
                .flatMap { groups[$0] ?? [] }
            var changed = 0, skipped = 0, failures = 0
            var lastError = ""
            while let first = todo.first {
                if Task.isCancelled || !canAsk { break }
                let group = todo.prefix(5).prefix { $0.item.projectGroupKey == first.item.projectGroupKey }
                auditStatus = "Checked \(rows.count - todo.count) of \(rows.count) · \(first.item.projectGroupName) · \(changed) new reviews"
                let batch = group.filter { !movingIDs.contains($0.id) }
                skipped += group.count - batch.count
                todo.removeFirst(group.count)
                if batch.isEmpty { continue }
                do {
                    let findings = try await session.review(Array(batch),book:auditBook,changedOnly:automatic)
                    guard !Task.isCancelled && canAsk else { break }
                    var next = auditBook
                    let counts = next.accept(findings,requested:Array(batch),current:staleTickets,moving:movingIDs)
                    if counts.updated > 0 { try saveAudit(next) }
                    changed += counts.updated
                    skipped += counts.skipped
                } catch is CancellationError { break }
                catch {
                    failures += batch.count
                    lastError = error.localizedDescription
                    if failures >= 10 { failures += todo.count; break }
                }
            }
            if Task.isCancelled || !canAsk { auditStatus = "Stopped. Completed reviews are saved."; return }
            var summary = ["\(changed) new reviews", "\(max(0,rows.count - changed - skipped - failures)) unchanged"]
            if skipped > 0 { summary.append("\(skipped) changed during review") }
            if failures > 0 { summary.append("\(failures) couldn’t be reviewed. " + lastError) }
            if !missed.isEmpty { summary.append("Used cached assignments for " + missed.joined(separator:", ")) }
            auditStatus = summary.joined(separator:" · ")
        }
    }

}

struct CodeReviewControls: View {
    @EnvironmentObject var store: Store
    let rows:[TicketReview]
    @Binding var result:String
    @Binding var automatic:Bool
    @State private var expanded = false

    var body: some View {
        let matched = rows.filter { row in
            !store.auditBook.scope(row).repos.isEmpty || row.mergedPR != nil || row.openPR != nil
        }
        VStack(alignment:.leading,spacing:9) {
            HStack {
                if store.auditTask != nil {
                    ProgressView().controlSize(.small)
                    Button("Stop") { store.auditTask?.cancel() }.buttonStyle(GhostButton())
                } else {
                    Button("Recheck \(rows.count) with ChatGPT") { store.reviewCode(rows) }
                        .buttonStyle(QuietButton(compact:true))
                        .disabled(!store.canAsk || rows.isEmpty || store.auditUnavailable)
                }
                Spacer()
                Picker("Result",selection:$result) {
                    ForEach(["All results","Likely done","Work remains","Needs a check","Follow up","Decide","Verify","Continue","Recent activity","Unchecked"],id:\.self) { Text($0) }
                }.frame(maxWidth:225)
            }
            Toggle("Check new or changed tickets when I open Stale",isOn:$automatic)
                .toggleStyle(PixelSwitch()).disabled(!store.canAsk || store.auditUnavailable)
            if !store.auditStatus.isEmpty {
                Text(store.auditStatus).font(Type.body(size:13,weight:.semibold)).fixedSize(horizontal:false,vertical:true)
            }
            Text("ChatGPT checks ticket details, recent comments, PRs and selected code. Reviews expire after seven days. No status changes.")
                .font(Type.body(size:12)).foregroundStyle(Palette.secondary).fixedSize(horizontal:false,vertical:true)
            if !store.state.preferences.agentSnapshot {
                Text("Enable the queue snapshot in Settings to use ChatGPT.").font(Type.body(size:12))
            }
            DisclosureGroup("GitHub repositories" + (matched.count == rows.count ? "" : " · \(rows.count - matched.count) without code context"),isExpanded:$expanded) {
                VStack(alignment:.leading,spacing:10) {
                    Text("Use owner/repository, separated by commas. Leave blank to check only linked PR repositories. Enter a prefix only for tickets with numeric IDs.")
                        .font(Type.body(size:12)).foregroundStyle(Palette.secondary)
                    ForEach(WorkItemGroup.groups(store.staleTickets.map(\.item))) { group in
                        ProjectRepoField(group:group,scope:store.auditBook.projects[group.id] ?? AuditScope())
                    }
                }.padding(.top,8)
            }.font(Type.body(size:12,weight:.semibold))
                .disabled(store.auditTask != nil || store.readOnly || store.auditUnavailable)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}

private struct ProjectRepoField: View {
    @EnvironmentObject var store:Store
    let group:WorkItemGroup
    @State private var repos:String
    @State private var prefix:String
    init(group:WorkItemGroup,scope:AuditScope) {
        self.group = group
        _repos = State(initialValue:scope.repos.joined(separator:", "))
        _prefix = State(initialValue:scope.prefix)
    }
    var body: some View {
        let scope = AuditScope(repos:repos.split(separator:",").map { $0.trimmingCharacters(in:.whitespaces) },prefix:prefix)
        VStack(alignment:.leading,spacing:4) {
            Text(group.title)
            HStack {
                TextField("owner/repository",text:$repos)
                if group.items.contains(where:{ $0.identifier.hasPrefix("#") }) {
                    TextField("Prefix",text:$prefix).frame(width:80)
                }
                Button("Save") {
                    var next = store.auditBook
                    next.projects[group.id] = scope
                    do {
                        try store.saveAudit(next)
                        store.auditStatus = "Saved repositories for \(group.name)."
                    } catch { store.auditStatus = "Couldn’t save repository settings." }
                }.disabled(!scope.valid || scope == store.auditBook.projects[group.id])
            }
            if !scope.valid { Text("Use up to 12 GitHub owner/repository names and a short alphanumeric prefix.").foregroundStyle(Palette.crust) }
        }
    }
}

struct CodeFindingView: View {
    @EnvironmentObject var store:Store
    let finding:AuditFinding
    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            HStack {
                Badge(text:finding.verdict.label,color:finding.verdict == .likely ? Palette.green : Palette.plum)
                Text("ChatGPT · \(finding.date.formatted(date:.abbreviated,time:.shortened))")
                    .font(Type.body(size:11)).foregroundStyle(Palette.secondary)
            }
            Text(verbatim:finding.reason).font(Type.body(size:13)).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
            if let step = finding.nextStep, let action = finding.action {
                HStack(alignment:.firstTextBaseline,spacing:10) {
                    Text(action.rawValue.uppercased()).smallLabel(Palette.green)
                    Text(verbatim:step).font(Type.body(size:14,weight:.semibold))
                        .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,5)
            }
            ForEach(finding.links,id:\.url) { link in
                Button { store.open(link.url) } label: {
                    Label(link.label,systemImage:"arrow.up.right").font(Type.body(size:12,weight:.semibold))
                        .foregroundStyle(Palette.plum).lineLimit(1).truncationMode(.middle)
                }.buttonStyle(.plain).help(link.label)
            }
        }.padding(.vertical,4)
    }
}
