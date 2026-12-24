import Testing
import Foundation
@testable import RalphCore

@Suite struct CodexSkillsTests {
    private var config: URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString) }
    @Test func onlyValidNames() {
        #expect(CodexSkills.name(for:";Why") == "why")
        #expect(CodexSkills.name(for:";under_score") == "under-score")
        #expect(CodexSkills.name(for:";a/b") == nil)
        #expect(CodexSkills.name(for:"") == nil)
        #expect(CodexSkills.name(for:nil) == nil)
    }
    @Test func skillTemplatesHaveNoPlaceholdersOrLegacyTools() throws {
        for card in PromptLibrary.defaults {
            let file = try #require(CodexSkills.render(card))
            #expect(file.text.hasPrefix("---\nname: \(file.name)\ndescription:"))
            #expect(!file.text.contains("{{") && !file.text.contains("AskUserQuestion"))
            #expect(file.text.contains("$" + file.name))
        }
    }
    @Test func syncUpdatesAndRemovesOnlyUnmodifiedSkills() throws {
        let folder = config
        defer { try? FileManager.default.removeItem(at:folder) }
        var cards = PromptLibrary.defaults
        let result = try CodexSkills.sync(prompts:cards,config:folder)
        #expect(result.written == ["ask","catchup","left","meet","safe","why"])
        #expect(try CodexSkills.sync(prompts:cards,config:folder) == CodexSkills.Result())
        let ask = folder.appendingPathComponent("skills/ask/SKILL.md")
        cards[0].body = "Updated"
        #expect(try CodexSkills.sync(prompts:cards,config:folder).written == ["ask"])
        #expect(try String(contentsOf:ask,encoding:.utf8).contains("Updated"))
        try Data("hand edit".utf8).write(to:ask)
        let removed = try CodexSkills.sync(prompts:[],config:folder)
        #expect(removed.removed == ["catchup","left","meet","safe","why"] && removed.skipped == ["ask"])
        #expect(try String(contentsOf:ask,encoding:.utf8) == "hand edit")
    }
    @Test func existingSkillIsNeverAdopted() throws {
        let folder = config
        defer { try? FileManager.default.removeItem(at:folder) }
        let dir = folder.appendingPathComponent("skills/why")
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        let file = dir.appendingPathComponent("SKILL.md")
        try Data("mine".utf8).write(to:file)
        #expect(try CodexSkills.sync(prompts:PromptLibrary.defaults,config:folder).skipped == ["why"])
        try CodexSkills.sync(prompts:[],config:folder)
        #expect(try String(contentsOf:file,encoding:.utf8) == "mine")
    }
}
