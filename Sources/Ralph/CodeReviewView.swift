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

    func reviewCode(_ rows:[TicketReview]) {
        guard canAsk, auditTask == nil, !rows.isEmpty, !auditUnavailable else { return }
        auditTask = Task {
            defer { auditTask = nil }
            guard let cli = CodexAsk.findCLI(), let token = await keychainToken("github",allowPrompt:false) else {
                auditStatus = "Connect GitHub and sign in to Codex with ChatGPT to check code."
                return
            }
            let session = TicketAudit(token:token,cli:cli)
            var todo = rows
            do {
                while let first = todo.first {
                    try Task.checkCancellation()
                    guard canAsk else { throw CancellationError() }
                    let batch = Array(todo.prefix(5).prefix { $0.item.projectGroupKey == first.item.projectGroupKey })
                    auditStatus = "Checked \(rows.count - todo.count) of \(rows.count) · Reading \(first.item.projectGroupName)…"
                    let findings = try await session.review(batch,book:auditBook)
                    try Task.checkCancellation()
                    guard canAsk else { throw CancellationError() }
                    var next = auditBook
                    next.findings.merge(findings) { _,new in new }
                    next.findings = next.findings.filter { Date().timeIntervalSince($0.value.date) < 7*86400 }
                    try saveAudit(next)
                    todo.removeFirst(batch.count)
                }
                auditStatus = "Checked \(rows.count) · No tickets changed."
            } catch is CancellationError {
                auditStatus = "Stopped. Completed reviews are saved."
            } catch {
                auditStatus = "Checked \(rows.count - todo.count) of \(rows.count). " + error.localizedDescription
            }
        }
    }
}

struct CodeReviewControls: View {
    @EnvironmentObject var store: Store
    let rows:[TicketReview]
    @Binding var result:String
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
                    Button("Check \(matched.count) with ChatGPT") { store.reviewCode(matched) }
                        .buttonStyle(QuietButton(compact:true))
                        .disabled(!store.canAsk || matched.isEmpty || store.auditUnavailable)
                }
                Spacer()
                Picker("Result",selection:$result) {
                    ForEach(["All results","Likely done","Work remains","Needs a check","Unchecked"],id:\.self) { Text($0) }
                }.frame(maxWidth:225)
            }
            if !store.auditStatus.isEmpty {
                Text(store.auditStatus).font(Type.body(size:13,weight:.semibold)).fixedSize(horizontal:false,vertical:true)
            }
            Text("ChatGPT reads ticket text, matching PR titles, file paths and selected code from GitHub’s default branch. Results show here for seven days. Nothing closes automatically.")
                .font(Type.body(size:12)).foregroundStyle(Palette.secondary).fixedSize(horizontal:false,vertical:true)
            if !store.state.preferences.agentSnapshot {
                Text("Enable the queue snapshot in Settings to use ChatGPT.").font(Type.body(size:12))
            }
            DisclosureGroup("GitHub repositories" + (matched.count == rows.count ? "" : " · \(rows.count - matched.count) tickets need a repository"),isExpanded:$expanded) {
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
            ForEach(finding.links,id:\.url) { link in
                Button { store.open(link.url) } label: {
                    Label(link.label,systemImage:"arrow.up.right").font(Type.body(size:12,weight:.semibold))
                        .foregroundStyle(Palette.plum).lineLimit(1).truncationMode(.middle)
                }.buttonStyle(.plain).help(link.label)
            }
        }.padding(.vertical,4)
    }
}
