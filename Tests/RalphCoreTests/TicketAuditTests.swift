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
}
