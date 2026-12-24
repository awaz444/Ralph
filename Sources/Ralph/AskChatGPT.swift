import Foundation
import RalphCore

extension Store {
    func askChatGPTForTake(announce: Bool = false) {
        guard canAsk, !askingChatGPT else { return }
        guard let cli = CodexAsk.findCLI() else {
            askProblem = "Install the ChatGPT app or Codex CLI and sign in with ChatGPT."
            if announce && !locked { RecordingPill.shared.flash("Codex is missing. See Today.") }
            return
        }
        guard let snapshot = writeAgentSnapshot(force:true) else {
            askProblem = "Ralph couldn't write the current work snapshot."
            return
        }
        askingChatGPT = true; askProblem = nil
        let fast = state.preferences.takeSpeed == "Fast", target = agentFolder.appendingPathComponent("take.json")
        Task { @MainActor in
            defer { askingChatGPT = false }
            do {
                let take = try await CodexAsk.ask(snapshot:snapshot,fast:fast,cli:cli)
                guard state.preferences.agentSnapshot, target == agentFolder.appendingPathComponent("take.json") else { return }
                try FileManager.default.createDirectory(at:target.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
                try CodexAsk.encode(take).write(to:target,options:.atomic)
                try? FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:target.path)
                loadTake()
                notice = "ChatGPT's take is in"
                if announce && !locked { RecordingPill.shared.flash("ChatGPT: " + take.headline) }
            } catch {
                askProblem = error.localizedDescription
                if announce && !locked { RecordingPill.shared.flash("ChatGPT's take failed. See Today.") }
            }
        }
    }
}
