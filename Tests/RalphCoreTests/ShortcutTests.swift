import Testing
import Foundation
@testable import RalphCore

@Suite struct ShortcutTests {
    @Test func finishedShortcutFiresOnceAndClearsTheBuffer() {
        var matcher = ShortcutMatcher(triggers:[";quick",";ui"])
        #expect(";quic".map { matcher.type(String($0)) }.allSatisfy { $0 == nil })
        #expect(matcher.type("k") == ";quick")
        #expect(matcher.typed.isEmpty)
        #expect(matcher.type("k") == nil)
    }

    @Test func shortcutAfterALetterIsLeftAlone() {
        var matcher = ShortcutMatcher(triggers:[";ui"])
        #expect(matcher.type("let x;ui") == nil)
        matcher.reset()
        #expect(matcher.type("see ;ui") == ";ui")
        #expect(matcher.type("(;ui") == ";ui")
    }

    @Test func backspaceAndResetFollowTheText() {
        var matcher = ShortcutMatcher(triggers:[";ui"])
        _ = matcher.type(";ux"); matcher.backspace()
        #expect(matcher.type("i") == ";ui")
        _ = matcher.type(";u"); matcher.reset()
        // After a click the earlier ";u" is gone, so "i" alone does nothing.
        #expect(matcher.type("i") == nil)
    }

    @Test func longestShortcutWinsAndTheBufferStaysSmall() {
        var matcher = ShortcutMatcher(triggers:[";ui",";;ui"])
        #expect(matcher.type(";;ui") == ";;ui")
        _ = matcher.type(String(repeating:"a",count:500))
        #expect(matcher.typed.count <= 64)
    }

    @Test func contextAtTheEndIsDroppedSoYouTypeItNext() {
        let text = PromptShortcuts.expansion("Interview me.\n\n{{context}}\n")
        #expect(text == "Interview me.\n\n")
    }

    @Test func contextInTheMiddlePointsToAContextLineAtTheEnd() {
        let text = PromptShortcuts.expansion("Do this task:\n\n{{context}}\n\n1. Inspect.\n2. Review {{context}} again.")
        #expect(text == "Do this task:\n\n(see Context at the end)\n\n1. Inspect.\n2. Review (see Context at the end) again.\n\nContext:\n")
        #expect(PromptShortcuts.expansion("No placeholder here.") == "No placeholder here.\n\n")
    }

    @Test func badShortcutsAreExplained() {
        let prompts = PromptLibrary.defaults
        #expect(PromptShortcuts.problem("",id:"x",in:prompts) == nil)
        #expect(PromptShortcuts.problem(";go fast",id:"x",in:prompts) != nil)
        #expect(PromptShortcuts.problem("quick",id:"x",in:prompts) != nil)
        #expect(PromptShortcuts.problem(";",id:"x",in:prompts) != nil)
        #expect(PromptShortcuts.problem(";why",id:"x",in:prompts)?.contains("Why did this happen?") == true)
        #expect(PromptShortcuts.problem(";whyy",id:"x",in:prompts) != nil)
        #expect(PromptShortcuts.problem(";wh",id:"x",in:prompts) != nil)
        #expect(PromptShortcuts.problem(";why",id:"why",in:prompts) == nil)
        #expect(PromptShortcuts.problem(";standup",id:"x",in:prompts) == nil)
    }

    @Test func builtInsShipWithWorkingShortcuts() {
        let active = PromptShortcuts.active(PromptLibrary.defaults)
        #expect(active.count == PromptLibrary.defaults.count)
        #expect(active[";why"]?.id == "why")
        #expect(active.keys.sorted() == [";ask",";catchup",";left",";meet",";safe",";why"])
        for card in PromptLibrary.defaults { #expect(PromptShortcuts.problem(card.shortcut ?? "",id:card.id,in:PromptLibrary.defaults) == nil) }
    }

    @Test func promptsSavedBeforeShortcutsGetTheirDefaultsButClearedOnesStayCleared() throws {
        var state = AppState()
        state.prompts.append(PromptCard(id:"mine",title:"Mine",subtitle:"",body:"Hi"))
        var object = try JSONSerialization.jsonObject(with:JSONEncoder().encode(state)) as! [String:Any]
        object["prompts"] = (object["prompts"] as! [[String:Any]]).map { row in
            var row = row
            if row["id"] as? String == "safe" { row["shortcut"] = "" } else { row.removeValue(forKey:"shortcut") }
            return row
        }
        let loaded = try StateRepository.decode(JSONSerialization.data(withJSONObject:object))
        #expect(loaded.prompts.first { $0.id == "why" }?.shortcut == ";why")
        #expect(loaded.prompts.first { $0.id == "safe" }?.shortcut == "")
        #expect(loaded.prompts.first { $0.id == "mine" }?.shortcut == nil)
        #expect(!loaded.preferences.typedShortcuts)
    }

    @Test func olderLibrariesAreClearedToTheSixPromptsAndKeepTheirOwnCards() throws {
        // A library holding every retired built-in plus one card of the user's own.
        var state = AppState()
        state.prompts = PromptLibrary.retired.map { PromptCard(id:$0,title:$0,subtitle:"",body:"Old") } + [PromptCard(id:"mine",title:"Mine",subtitle:"",body:"Hi")]
        state.preferences.offeredPrompts = PromptLibrary.retired
        var loaded = try StateRepository.decode(JSONEncoder().encode(state))
        #expect(loaded.prompts.map(\.id) == ["mine"] + PromptLibrary.defaults.map(\.id))
        #expect(loaded.prompts.first { $0.id == "ask-first" }?.shortcut == ";ask")
        // A library from before 0.4.6 (no offeredPrompts) ends up the same.
        var object = try JSONSerialization.jsonObject(with:JSONEncoder().encode(state)) as! [String:Any]
        var preferences = object["preferences"] as! [String:Any]; preferences.removeValue(forKey:"offeredPrompts"); object["preferences"] = preferences
        #expect(try StateRepository.decode(JSONSerialization.data(withJSONObject:object)).prompts.map(\.id) == loaded.prompts.map(\.id))
        // Deleting a built-in keeps it deleted.
        loaded.prompts.removeAll { $0.id == "why" }
        let again = try StateRepository.decode(JSONEncoder().encode(loaded))
        #expect(!again.prompts.contains { $0.id == "why" })
        // A brand-new library has exactly the six.
        #expect(try StateRepository.decode(JSONEncoder().encode(AppState())).prompts.map(\.id) == ["ask-first","why","safe","catchup","left","meet"])
    }
}
