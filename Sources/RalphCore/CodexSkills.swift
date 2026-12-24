import Foundation
import CryptoKit

/// Mirror the shortcut library as explicitly invoked skills. No transcript is exported.
public enum CodexSkills {
    public struct Result: Equatable {
        public var written: [String] = []
        public var removed: [String] = []
        public var skipped: [String] = []
    }

    static func name(for shortcut: String?) -> String? {
        guard let shortcut else { return nil }
        let name = String(shortcut.drop { !$0.isLetter && !$0.isNumber }).lowercased().replacingOccurrences(of:"_",with:"-")
        guard !name.isEmpty, name.count <= 40, !name.hasSuffix("-"), !name.contains("--"),
              name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return nil }
        return name
    }

    static func render(_ card: PromptCard) -> (name:String,text:String)? {
        guard let name = name(for:card.shortcut) else { return nil }
        let title = card.subtitle.isEmpty ? card.title : card.subtitle
        let description = "Ralph • " + String(title.prefix(500))
        guard let data = try? JSONEncoder().encode(description) else { return nil }
        let quoted = String(decoding:data,as:UTF8.self)
        let hint = PromptLibrary.hints[card.id] ?? "<task or context>"
        let body = card.composedBody
            .replacingOccurrences(of:PromptCard.transcriptToken,with:"Use the transcript supplied with this request.")
            .replacingOccurrences(of:"{{context}}",with:"")
            .replacingOccurrences(of:"\n{3,}",with:"\n\n",options:.regularExpression)
        return (name,"""
        ---
        name: \(name)
        description: \(quoted)
        ---
        Use the input provided with $\(name) \(hint).

        \(body.trimmingCharacters(in:.whitespacesAndNewlines))

        """)
    }

    private static let policy = Data("policy:\n  allow_implicit_invocation: false\n".utf8)
    private static func digest(_ data: Data) -> String { Data(SHA256.hash(data:data)).base64EncodedString() }

    @discardableResult
    public static func sync(prompts: [PromptCard], config: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")) throws -> Result {
        let fm = FileManager.default
        let root = config.appendingPathComponent("skills")
        let manifest = config.appendingPathComponent(".ralph-skills.json")
        var managed = (try? JSONDecoder().decode([String:String].self,from:Data(contentsOf:manifest))) ?? [:]
        var wanted = [String:Data]()
        for card in prompts {
            if let file = render(card), wanted[file.name] == nil { wanted[file.name] = Data(file.text.utf8) }
        }
        var result = Result()
        if !wanted.isEmpty { try fm.createDirectory(at:root,withIntermediateDirectories:true) }
        for key in Set(managed.keys).union(wanted.keys).sorted() {
            guard name(for:key) == key else { continue }
            let dir = root.appendingPathComponent(key), skill = dir.appendingPathComponent("SKILL.md")
            let agents = dir.appendingPathComponent("agents"), settings = agents.appendingPathComponent("openai.yaml")
            if fm.fileExists(atPath:dir.path) {
                // A changed file or extra content makes this the user's skill. Leave the whole folder alone.
                guard (try? fm.contentsOfDirectory(atPath:dir.path).sorted()) == ["SKILL.md","agents"],
                      (try? fm.contentsOfDirectory(atPath:agents.path)) == ["openai.yaml"],
                      [dir,agents,skill,settings].allSatisfy({ (try? $0.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink) == false }),
                      let existing = try? Data(contentsOf:skill), managed[key] == digest(existing),
                      (try? Data(contentsOf:settings)) == policy else { result.skipped.append(key); continue }
                if wanted[key] == existing { continue }
                if wanted[key] == nil {
                    try fm.removeItem(at:skill)
                    try fm.removeItem(at:settings)
                    try fm.removeItem(at:agents)
                    try fm.removeItem(at:dir)
                    result.removed.append(key)
                }
            } else if wanted[key] != nil {
                try fm.createDirectory(at:dir,withIntermediateDirectories:false)
                try fm.createDirectory(at:agents,withIntermediateDirectories:false)
                try policy.write(to:settings,options:.atomic)
            }
            if let data = wanted[key] {
                try data.write(to:skill,options:.atomic)
                managed[key] = digest(data)
                result.written.append(key)
            } else { managed[key] = nil }
            if managed.isEmpty { try? fm.removeItem(at:manifest) }
            else { try JSONEncoder().encode(managed).write(to:manifest,options:.atomic) }
        }
        return result
    }
}
