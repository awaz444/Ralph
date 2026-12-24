import Testing
import Foundation
@testable import RalphCore

@Suite struct PromptLibraryTests {
    /// A library exactly as 0.4.7 saved it: the four built-ins with their shortcuts, all offered.
    private func library047(askBody: String = PromptLibrary.askFirst047) -> AppState {
        var state = AppState()
        state.prompts = [
            PromptCard(id:"small-task",title:"Small task",subtitle:"",body:"Small task. Do it end to end",shortcut:";small"),
            PromptCard(id:"big-task",title:"Big task",subtitle:"",body:"Big task. Own it",shortcut:";big"),
            PromptCard(id:"ui-ux",title:"UI / UX",subtitle:"",body:"UI / UX work.",shortcut:";ui"),
            PromptCard(id:"ask-first",title:"Ask me first",subtitle:"First principles and questions before code",symbol:"questionmark.bubble",body:askBody,shortcut:";ask")
        ]
        state.preferences.offeredPrompts = PromptLibrary.original + ["explain-feynman","blindspots","needs-me","pr-deep-dive","explain-plain","small-task","big-task","ui-ux","ask-first"]
        return state
    }

    @Test func a047LibraryBecomesTheSixAndAnUntouchedAskIsRefreshed() throws {
        let loaded = try StateRepository.decode(JSONEncoder().encode(library047()))
        #expect(loaded.prompts.map(\.id) == ["ask-first","why","safe","catchup","left","meet"])
        let ask = try #require(loaded.prompts.first { $0.id == "ask-first" })
        #expect(ask.body == PromptLibrary.defaults[0].body)
        #expect(ask.aim == PromptLibrary.defaults[0].aim)
        #expect(ask.shortcut == ";ask")
        #expect(ask.aimHigh == true)
        #expect(loaded.prompts.allSatisfy { $0.aimHigh == true })
    }

    @Test func anEditedAskIsKeptWordForWord() throws {
        let mine = PromptLibrary.askFirst047 + "\n\nAlways answer in Urdu."
        let loaded = try StateRepository.decode(JSONEncoder().encode(library047(askBody:mine)))
        #expect(loaded.prompts.first { $0.id == "ask-first" }?.body == mine)
    }

    @Test func aimHighFillsItsPlaceOrDisappears() {
        var card = PromptCard(title:"T",subtitle:"",body:"Do it:\n\n{{context}}\n\n{{aim}}\n\n1. Step.",aim:"Aim high.")
        #expect(card.composedBody == "Do it:\n\n{{context}}\n\n1. Step.")
        card.aimHigh = true
        #expect(card.composedBody == "Do it:\n\n{{context}}\n\nAim high.\n\n1. Step.")
        card.aim = "   "
        #expect(card.composedBody == "Do it:\n\n{{context}}\n\n1. Step.")
        // A prompt of your own without {{aim}} gets the paragraph first.
        let own = PromptCard(title:"Mine",subtitle:"",body:"Review this.",aim:"Be bold.",aimHigh:true)
        #expect(own.composedBody == "Be bold.\n\nReview this.")
    }

    @Test func theMeetingPromptCarriesTheTranscriptOrAsksForIt() throws {
        let meet = try #require(PromptLibrary.defaults.first { $0.id == "meet" })
        let filled = PromptShortcuts.expansion(meet.composedBody,transcript:"Alex: ship it Friday.")
        #expect(filled.contains("Transcript:\nAlex: ship it Friday."))
        #expect(!filled.contains("{{"))
        let empty = PromptShortcuts.expansion(meet.composedBody,transcript:nil)
        #expect(empty.contains(PromptCard.transcriptPlaceholder))
        #expect(meet.rendered(context:"",transcript:"").contains(PromptCard.transcriptPlaceholder))
    }

    @Test func noBuiltInLeaksATokenOrMissesAnAimOrHint() {
        for card in PromptLibrary.defaults {
            for aimOn in [false,true] {
                var card = card; card.aimHigh = aimOn
                let text = PromptShortcuts.expansion(card.composedBody,transcript:"T")
                #expect(!text.contains("{{"),"\(card.id) leaks a token")
                #expect(!text.contains("\n\n\n"),"\(card.id) has a gap")
            }
            #expect(card.aim?.isEmpty == false)
            #expect(PromptLibrary.hints[card.id] != nil)
            #expect(card.body.split(separator:" ").count < 260,"\(card.id) is too long")
        }
    }
}
