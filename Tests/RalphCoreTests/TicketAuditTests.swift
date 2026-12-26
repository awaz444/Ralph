import Foundation
import Testing
@testable import RalphCore

@Suite struct TicketAuditTests {
    private let scope = AuditScope(repos:["sample/mobile"],prefix:"APP")
    private var row: TicketReview {
        let item = WorkItem(id:"id",identifier:"#6",title:"Limit thumbnails",workspace:.linear)
        return TicketReview(item:item,days:8,since:item.updatedAt,observed:false,openPR:nil,mergedPR:nil)
    }
    private func packet(open:Bool = false, gaps:[String] = []) -> AuditPacket {
        AuditPacket(ticket:"APP-6",title:"Limit thumbnails",detail:"",evidence:[
            AuditEvidence(label:"Merged",excerpt:"Fix",url:"https://github.com/sample/mobile/pull/8",code:false),
            AuditEvidence(label:"Code",excerpt:"if count > limit { trim() }",url:"https://github.com/sample/mobile/blob/abc/thumbs.swift#L10",code:true)
        ],limitations:gaps,open:open)
    }
    private func likely(_ sources:[Int]) -> AuditPacket.Answer.Row {
        .init(index:0,verdict:.likely,reason:"The cache evicts old thumbnails.",sources:sources)
    }

    @Test func numericTicketsNeedAProjectKey() {
        #expect(scope.key(row.item) == "APP-6")
        #expect(AuditScope().key(row.item).isEmpty)
        let pull = RepositoryIndex.Pull(number:6,head:.init(ref:"feat/app-60-cache"),title:"fix OTHER-6",state:"open",merged_at:nil)
        #expect(!pull.matches("APP-6"))
        #expect(!pull.matches(""))
        #expect(pull.matches("APP-60"))
        #expect(pull.matches("OTHER-6"))
    }

    @Test func rejectHostOrPathInjection() {
        for repo in ["../org","org/repo?ref=private","org/repo/other","https://example.com","a/.","sample/mobile\n"] {
            #expect(!AuditScope(repos:[repo]).valid)
        }
        #expect(scope.valid)
        #expect(!AuditScope(prefix:"bad.*").valid)
    }

    @Test func positiveRequiresCurrentCodeAndNoContradiction() {
        let ticket = row
        for sources in [[],[0],[-1],[2],[1,37]] {
            #expect(packet().checked(likely(sources),row:ticket,scope:scope).verdict == .unsure)
        }
        #expect(packet(open:true).checked(likely([1]),row:ticket,scope:scope).verdict == .unsure)
        #expect(packet(gaps:["unavailable"]).checked(likely([1]),row:ticket,scope:scope).verdict == .unsure)
        let result = packet().checked(likely([1,1,0]),row:ticket,scope:scope)
        #expect(result.verdict == .likely)
        #expect(result.links.map(\.label) == ["Code","Merged"])
    }

    @Test func localResultsExpireAndAreBoundToTheTicketAndScope() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:folder) }
        let ticket = row
        var book = AuditBook()
        book.projects[ticket.item.projectGroupKey] = scope
        let result = packet().checked(likely([1]),row:ticket,scope:scope)
        book.findings[ticket.id] = result
        try book.save(folder)
        let file = folder.appendingPathComponent("ticket-reviews.json")
        let attributes = try FileManager.default.attributesOfItem(atPath:file.path)
        #expect(attributes[.posixPermissions] as? Int == 0o600)
        #expect(!String(decoding:try Data(contentsOf:file),as:UTF8.self).contains("trim()"))
        book = try AuditBook.load(folder)
        #expect(book.finding(ticket) == result)
        #expect(book.finding(ticket,now:result.date.addingTimeInterval(7*86400)) == nil)
        var changed = ticket.item
        changed.title = "Also compress thumbnails"
        #expect(book.finding(TicketReview(item:changed,days:8,since:ticket.since,observed:false,openPR:nil,mergedPR:nil)) == nil)
        book.projects[ticket.item.projectGroupKey] = AuditScope()
        #expect(book.finding(ticket) == nil)
    }

    @Test func modelCanOnlySelectKnownFiles() {
        let picks = TicketAudit.Choices(picks:[.init(index:0,files:[1,-1,1,10,0,2,3,4,5,6,7,8])])
        #expect(picks.selection(0,count:3) == [1,0,2])
        #expect(picks.selection(0,count:10).count == 8)
        #expect(picks.selection(1,count:10).isEmpty)
    }

    @Test func sourceFilterAndExcerpt() throws {
        for path in ["docs/private.env","node_modules/file.ts","a/credentials.swift","secret.json","dist/code.js","file.generated.dart","vendor/source.py"] {
            #expect(!RepositoryIndex.File(path:path,sha:"a",type:"blob",size:10).usable)
        }
        let text = String(repeating:"// thumbnails.swift\n",count:30) + "let IMAGE_CACHE_LIMIT = 8\nlet token = \"private\"\n"
        let (line,excerpt) = try #require(TicketAudit.excerpt(text,terms:AuditTerms("Use IMAGE_CACHE_LIMIT for thumbnails")))
        #expect(line == 28)
        #expect(excerpt.contains("IMAGE_CACHE_LIMIT"))
        #expect(!excerpt.contains("private"))
        let prompt = try AuditPacket.prompt([packet()])
        #expect(!prompt.contains("https://github.com"))
        #expect(prompt.contains(#""source":1"#))
    }

    @Test func recentDiscussionIsBoundedAndPrivateFieldsStayOut() throws {
        var context = ReviewContext(detail:"Example")
        context.addComments([
            ["internal":true,"at":"2026-12-25T19:00:00Z","body":"internal note"],
            ["at":"2026-12-24T07:00:00Z","body":"Reported a failure\npassword=example","author":"hidden user"],
            ["at":"2026-12-24T09:00:00Z","body":"Fixed the preview"]
        ],url:"https://linear.app/example")
        let text = try #require(context.evidence.first?.excerpt)
        #expect(text.contains("Reported a failure") && text.contains("Fixed the preview"))
        #expect(!text.contains("internal note") && !text.contains("password") && !text.contains("hidden user"))
        #expect(context.lastComment == Dates.parse("2026-12-24T09:00:00Z"))
        let detail = ReviewContext.clipped("Intro" + String(repeating:"x ",count:3000) + "Final acceptance")
        #expect(detail.hasPrefix("Intro") && detail.hasSuffix("Final acceptance") && detail.count <= 4800)
    }

    @Test func reviewFingerprintIgnoresUnrelatedCommitsButChangesWithEvidence() {
        func digest(tip:String, sha:String, comment:String) -> String {
            let file = RepositoryIndex.File(path:"src/app.swift",sha:sha,type:"blob",size:120)
            let repo = RepositoryIndex(repo:"sample/app",tip:tip,files:[file],pulls:[],incomplete:false)
            var data = packet()
            data.evidence.append(.init(label:"Discussion",excerpt:comment,url:"ticket",code:false,discussion:true))
            return TicketAudit.SearchPlan(packet:data,candidates:[(5,repo,file)],terms:AuditTerms("test")).digest()
        }
        let original = digest(tip:"first",sha:"one",comment:"hi")
        #expect(original == digest(tip:"next",sha:"one",comment:"hi"))
        #expect(original != digest(tip:"first",sha:"two",comment:"hi"))
        #expect(original != digest(tip:"first",sha:"one",comment:"new"))
    }

    @Test func invalidClosureAdviceIsDowngraded() {
        let guess = AuditPacket.Answer.Row(index:0,verdict:.likely,reason:"Finished",sources:[0],action:.close,nextStep:"Close it.")
        let finding = packet(open:true).checked(guess,row:row,scope:scope)
        #expect(finding.action == .check && finding.verdict == .unsure)
        #expect(finding.nextStep?.contains("open PR") == true)
    }

    @Test func recentDiscussionsStayVisibleBelowIdleTickets() {
        let now = Date()
        var data = packet()
        data.lastComment = now
        let older = TicketReview(item:row.item,days:14,since:now.addingTimeInterval(-14*86400),observed:true,openPR:nil,mergedPR:nil)
        var other = row.item
        other.id = "other"
        let idle = TicketReview(item:other,days:9,since:now.addingTimeInterval(-9*86400),observed:true,openPR:nil,mergedPR:nil)
        var book = AuditBook()
        let response = AuditPacket.Answer.Row(index:0,verdict:.unsure,reason:"Awaiting response",sources:[],action:.handoff,nextStep:"Check the delivery.")
        book.findings[older.id] = data.checked(response,row:older,scope:.init())
        #expect(book.prioritise([older,idle],now:now,days:7).map(\.id) == ["other","id"])
    }

    @Test func unchangedReviewSkipsModelAndManualRecheckStillRuns() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:root) }
        let cli = root.appendingPathComponent("codex")
        let script = """
        #!/bin/sh
        cat >/dev/null
        echo '{"reviews":[{"index":0,"verdict":"unsure","reason":"No sample.","action":"Follow up","nextStep":"Check the sample.","sources":[]}]}' > answer.json
        """
        try script.write(to:cli,atomically:true,encoding:.utf8)
        try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:cli.path)
        var book = AuditBook()
        let ticket = row
        let audit = TicketAudit(token:"",cli:cli)
        book.findings = try await audit.review([ticket],book:book,changedOnly:true)
        #expect(book.findings[ticket.id]?.action == .handoff)
        try book.save(root)
        book = try AuditBook.load(root)
        #expect(try await audit.review([ticket],book:book).count == 1)
        try FileManager.default.removeItem(at:cli)
        #expect(try await audit.review([ticket],book:book,changedOnly:true).isEmpty)
    }

    @Test func resultCannotLandOnMovedOrHiddenWork() {
        let original = row
        var book = AuditBook()
        let found = [original.id:packet().checked(likely([1]),row:original,scope:.init())]
        var moved = original.item
        moved.status = "In Review"
        let other = TicketReview(item:moved,days:9,since:original.since,observed:false,openPR:nil,mergedPR:nil)
        #expect(book.accept(found,requested:[original],current:[other],moving:[]).skipped == 1)
        #expect(book.accept(found,requested:[original],current:[],moving:[]).skipped == 1)
        #expect(book.accept(found,requested:[original],current:[original],moving:[original.id]).skipped == 1)
        #expect(book.findings.isEmpty)
        #expect(book.accept(found,requested:[original],current:[original],moving:[]).updated == 1)
        #expect(book.finding(original)?.verdict == .likely)
    }
}
