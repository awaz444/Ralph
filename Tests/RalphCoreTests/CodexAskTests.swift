import Testing
import Foundation
@testable import RalphCore

@Suite struct CodexAskTests {
    @Test func structuredAnswerBecomesATakeRalphCanRead() throws {
        let output = #"{"headline":"Take #546 first.","pick":"linear:APP-2","reasons":["High and in progress"],"order":["linear:APP-2","linear:ENG-1"]}"#
        let now = Date(timeIntervalSince1970: 1_795_000_000)
        let take = try CodexAsk.take(from: Data(output.utf8), now: now)
        #expect(take.headline == "Take #546 first." && take.pick == "linear:APP-2" && take.order == ["linear:APP-2","linear:ENG-1"] && take.author == "ChatGPT")
        let reread = try JudgeTake.decode(CodexAsk.encode(take))
        #expect(reread == take)
        let old = JudgeTake(writtenAt:now,headline:"Older take",author:"Claude")
        #expect(try JudgeTake.decode(CodexAsk.encode(old)).displayAuthor == "Claude")
    }

    @Test func limitsAreKept() throws {
        let output = try JSONSerialization.data(withJSONObject: ["headline":String(repeating:"a",count:300), "pick":"", "reasons":Array(repeating:"r",count:12), "order":(1...80).map { "id\($0)" }])
        let take = try CodexAsk.take(from:output)
        #expect(take.headline.count == 240 && take.pick == nil && take.reasons.count == 8 && take.order?.count == 60)
        _ = try JudgeTake.decode(CodexAsk.encode(take))
    }

    @Test func errorsAndEmptyAnswersAreRejected() {
        for output in ["", "{}", #"{"headline":"x"}"#, #"{"headline":"  ","pick":"","reasons":[],"order":[]}"#] {
            #expect(throws:(any Error).self) { try CodexAsk.take(from:Data(output.utf8)) }
        }
    }

    private func sample() -> AgentSnapshot {
        var state = AppState()
        state.items = [WorkItem(id:"test:1",title:"Fix broken demo",status:"Doing",statusType:"started",priority:2,detail:"PRIVATE")]
        state.items[0].assigneeNames = ["PRIVATE"]
        return AgentSnapshot.build(state:state,device:"PRIVATE",appVersion:"test",problems:["GitHub":"PRIVATE"])
    }

    @Test func promptCarriesRulesAndOnlyTheWorkSnapshot() throws {
        let prompt = try CodexAsk.prompt(snapshot:sample())
        #expect(prompt.contains("Urgency is relative to the project") && prompt.contains("test:1") && prompt.contains("started"))
        #expect(!prompt.contains("PRIVATE"))
        let args = CodexAsk.arguments(fast:true)
        for flag in ["--ephemeral","--ignore-user-config","read-only","--output-schema","--output-last-message","low","--no-read-memories"] {
            #expect(args.contains(flag))
        }
        #expect(CodexAsk.arguments(fast:false).contains("high"))
    }

    @Test func preferencesMigrateWithoutResettingDisabledSync() throws {
        var object = try #require(JSONSerialization.jsonObject(with:JSONEncoder().encode(AppState())) as? [String:Any])
        object["preferences"] = ["claudeCommands":false,"claudeTakeSpeed":"Fast","agentSnapshot":false] as [String:Any]
        let state = try StateRepository.decode(JSONSerialization.data(withJSONObject:object))
        #expect(!state.preferences.codexSkills && state.preferences.takeSpeed == "Fast" && !state.preferences.agentSnapshot)
    }

    @Test func runnerUsesOnlyFinalOutputAndHonorsExitCode() async throws {
        let cli = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:cli) }
        for code in [0,1] {
            let script = """
            #!/bin/sh
            test -f schema.json && grep -q test:1 || exit 2
            echo 'unstructured logs'
            echo '{"headline":"Works","reasons":[],"pick":"test:1","order":["test:1"]}' > answer.json
            exit \(code)
            """
            try Data(script.utf8).write(to:cli)
            try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:cli.path)
            do {
                let take = try await CodexAsk.ask(snapshot:sample(),fast:true,cli:cli)
                #expect(code == 0 && take.pick == "test:1")
            } catch { #expect(code == 1) }
        }
    }

    @Test(.enabled(if:ProcessInfo.processInfo.environment["RALPH_TEST_CODEX"] == "1"))
    func liveSyntheticQueue() async throws {
        let cli = try #require(CodexAsk.findCLI())
        for fast in [true,false] {
            let take = try await CodexAsk.ask(snapshot:sample(),fast:fast,cli:cli)
            #expect(take.pick == "test:1" && take.order == ["test:1"])
            #expect(try JudgeTake.decode(CodexAsk.encode(take)).author == "ChatGPT")
        }
    }
}
