import Foundation
import Testing
@testable import RalphCore

@Suite struct WordDeckTests {
    @Test func everyEntrySupportsSpeakingAndRecall() {
        #expect(WordDeck.basic.count >= 80)
        let all = WordDeck.basic + WordDeck.advanced
        #expect(Set(all.map(\.id)).count == all.count)
        for item in all {
            #expect([item.word,item.part,item.tip,item.meaning,item.question].allSatisfy { !$0.isEmpty })
            #expect(item.sound.contains { $0.isUppercase })
            for example in [item.first,item.second,item.phrase,item.answer] {
                #expect(example.localizedCaseInsensitiveContains(item.word))
            }
            #expect(item.first != item.second)
            let lines = item.dialogue.components(separatedBy:" — ")
            #expect(lines.count == 2)
            #expect(lines.last?.components(separatedBy:"___").count == 2)
            #expect(!item.dialogue.localizedCaseInsensitiveContains(item.word),"\(item.word)")
        }
    }

    @Test func retiredDeckKeepsReviewsAndOldAdvancedBecomesBasic() throws {
        for level in ["Advanced","Everyday"] {
            let old = #"{"preferredLevel":"\#(level)","advancedRemaining":["indisposed","gaunt","convenient"],"history":["tentative"],"saved":["tentative"],"reviews":{"tentative":{"due":0,"step":2}},"remaining":["convenient"]}"#
            var deck = try JSONDecoder().decode(WordDeck.self,from:Data(old.utf8))
            #expect(deck.level == .basic)
            #expect(deck.draw().id == "gaunt")
            #expect(deck.history == ["gaunt","tentative"])
            #expect(deck.due(at:Date()).map(\.id) == ["tentative"])
            #expect(deck.reviews["tentative"]?.step == 2)
            #expect(deck.draw(level:.advanced).id == "equivocate")
            deck = try JSONDecoder().decode(WordDeck.self,from:JSONEncoder().encode(deck))
            #expect(deck.level == .advanced)
            #expect(deck.draw(level:.basic).id == "indisposed")
        }
        let first = #"{"history":[],"saved":[],"reviews":{},"remaining":["convenient"]}"#
        var deck = try JSONDecoder().decode(WordDeck.self,from:Data(first.utf8))
        #expect(deck.draw().id == "gaunt")
    }

    @Test func independentQueuesSurviveSwitchesAndRelaunch() throws {
        let basic = Set(WordDeck.basic.map(\.id)), advanced = Set(WordDeck.advanced.map(\.id))
        #expect(basic.isSuperset(of:["gaunt","emaciated","indisposed"]))
        #expect(advanced.count == 80 && basic.count == 80)
        #expect(basic.isDisjoint(with:advanced))
        #expect(basic.union(advanced).isDisjoint(with:["tentative","convenient","handy"]))
        var deck = WordDeck()
        for _ in 0..<80 {
            #expect(basic.contains(deck.draw(level:.basic).id))
            #expect(advanced.contains(deck.draw(level:.advanced).id))
            deck = try JSONDecoder().decode(WordDeck.self,from:JSONEncoder().encode(deck))
        }
        #expect(Set(deck.history) == basic.union(advanced))
    }

    @Test func shuffleSurvivesRelaunch() throws {
        var deck = WordDeck()
        var drawn = Set<String>()
        for i in WordDeck.basic.indices {
            if i == 10 { deck = try JSONDecoder().decode(WordDeck.self,from:JSONEncoder().encode(deck)) }
            let id = deck.draw().id
            #expect(!drawn.contains(id))
            drawn.insert(id)
            #expect(deck.history.first == id)
        }
        let last = deck.history.first
        #expect(deck.draw().id != last)
        #expect(deck.history.count == WordDeck.basic.count)
    }

    @Test func reviewsAdvanceWhenDueAndStopWhenRemoved() throws {
        var deck = WordDeck()
        let item = deck.draw()
        let now = Date(timeIntervalSince1970:1_700_000_000)
        var calendar = Calendar(identifier:.gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT:0)!
        deck.toggleSaved(item,now:now,calendar:calendar)
        deck.rate(item,recalled:true,now:now,calendar:calendar)
        #expect(deck.due(at:now.addingTimeInterval(86399)).isEmpty)
        var date = now
        for days in [1,3,7,14,30,30] {
            date.addTimeInterval(TimeInterval(days * 86400))
            #expect(deck.reviews[item.id]?.due == date)
            #expect(deck.due(at:date) == [item])
            deck.rate(item,recalled:true,now:date,calendar:calendar)
        }
        deck.rate(item,recalled:false,now:date)
        #expect(deck.due(at:date.addingTimeInterval(599)).isEmpty)
        #expect(deck.due(at:date.addingTimeInterval(600)) == [item])
        deck.toggleSaved(item)
        #expect(deck.saved.isEmpty && deck.reviews.isEmpty)
    }

    @Test func openingAndSavingWordsPreservesExistingProfile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let repo = StateRepository(root:root)
        try repo.prepare()
        try repo.save(AppState())
        let credentials = root.appendingPathComponent("credentials.json")
        try CredentialFile(url:credentials).save("fixture-token",account:"example")
        try PinVault(root:root).set("3864")
        let files = [credentials,repo.stateURL,root.appendingPathComponent("pin-verifier.json")]
        let original = try files.map { try Data(contentsOf:$0) }
        _ = try StateRepository(root:root).load()
        var deck = try WordDeck.load(from:root)
        let item = deck.draw()
        deck.rate(item,recalled:true)
        try deck.save(to:root)
        let restored = try WordDeck.load(from:root)
        #expect(deck == restored)
        let after = try files.map { try Data(contentsOf:$0) }
        #expect(original == after)
        #expect(CredentialFile(url:credentials).read("example") == "fixture-token")
        #expect(try PinVault(root:root).verify("3864"))
    }
}
