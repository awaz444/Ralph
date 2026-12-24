import Foundation
import CryptoKit

/// Optional shared-folder transport. Only transcripts and prompt text cross Macs.
/// Version vectors distinguish sequential changes from edits made while offline.
public enum NotebookSync {
    struct Record: Codable, Equatable {
        var kind: String
        var id: String
        var version: [String:Int]
        var payload: Data?
        var deletedHash: String? = nil
        var key: String { kind + ":" + id }
    }
    struct Envelope: Codable {
        var schemaVersion = 1
        var device: String
        var records: [String:Record]
    }
    public struct Result { public var imported: Int; public var conflicts: Int }
    static func encoder() -> JSONEncoder { let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]; return encoder }
    static func hash(_ value: Data?) -> String { SHA256.hash(data:value ?? Data()).map { String(format:"%02x",$0) }.joined() }
    static func dominates(_ a: [String:Int],_ b: [String:Int]) -> Bool { b.allSatisfy { a[$0.key,default:0] >= $0.value } }
    static func joined(_ a: [String:Int],_ b: [String:Int]) -> [String:Int] { a.merging(b) { max($0,$1) } }
    static func canonical(_ meeting: Meeting) throws -> Data {
        var copy = meeting
        copy.audioFile = nil; copy.audioRecordedAt = nil; copy.voices = nil
        return try encoder().encode(copy)
    }
    public static func sync(state: inout AppState,sharedRoot: URL,localRoot: URL) throws -> Result {
        let fm = FileManager.default, device = state.preferences.deviceID
        guard UUID(uuidString:device) != nil, fm.fileExists(atPath:sharedRoot.path) else { throw AppError.message("The shared folder is unavailable. Local changes are saved and will sync when it returns.") }
        let folder = sharedRoot.appendingPathComponent("Notebook")
        // A Mac still on an older build may write under the old subfolder name; fold it in each pass.
        try FolderMigration.merge(FolderMigration.legacyNotebook(in:sharedRoot),into:folder)
        try fm.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let ledgerURL = localRoot.appendingPathComponent("notebook-sync.json")
        var ledger: Envelope
        if fm.fileExists(atPath:ledgerURL.path) { ledger = try JSONDecoder().decode(Envelope.self,from:Data(contentsOf:ledgerURL)) }
        else { ledger = Envelope(device:device,records:[:]) }
        guard ledger.schemaVersion == 1, ledger.device == device else { throw AppError.message("This sync journal belongs to another device. Disable folder sync and reconnect it on this Mac.") }
        var current: [String:Record] = [:]
        for meeting in state.meetings { let record = Record(kind:"meeting",id:meeting.id,version:[:],payload:try canonical(meeting)); current[record.key] = record }
        for prompt in state.prompts { let record = Record(kind:"prompt",id:prompt.id,version:[:],payload:try encoder().encode(prompt)); current[record.key] = record }
        // Capture local edits and deletions before considering another Mac's records.
        for key in Set(current.keys).union(ledger.records.keys) {
            var record = current[key] ?? ledger.records[key]!
            record.version = ledger.records[key]?.version ?? [:]
            if current[key] == nil { if let previous = record.payload { record.deletedHash = hash(previous) }; record.payload = nil }
            if ledger.records[key] == nil || record.payload != ledger.records[key]?.payload { record.version[device,default:0] += 1 }
            ledger.records[key] = record
        }
        var imported = 0, conflicts = 0
        CloudDrive.requestDownloads(in:folder)
        let urls = try fm.contentsOfDirectory(at:folder,includingPropertiesForKeys:[.isSymbolicLinkKey,.fileSizeKey]).filter { $0.pathExtension == "json" && UUID(uuidString:$0.deletingPathExtension().lastPathComponent) != nil && $0.deletingPathExtension().lastPathComponent != device }
        guard urls.count <= 20 else { throw AppError.message("Too many device files in the shared folder.") }
        for url in urls.sorted(by:{$0.lastPathComponent < $1.lastPathComponent}) {
            let values = try url.resourceValues(forKeys:[.isSymbolicLinkKey,.fileSizeKey])
            guard values.isSymbolicLink != true, (values.fileSize ?? 0) <= 20*1024*1024 else { throw AppError.message("Invalid shared notebook file.") }
            let envelope = try JSONDecoder().decode(Envelope.self,from:Data(contentsOf:url))
            guard envelope.schemaVersion == 1, UUID(uuidString:envelope.device) != nil, envelope.records.count < 20_000 else { throw AppError.message("Unsupported shared notebook version.") }
            for key in envelope.records.keys.sorted() {
                let remote = envelope.records[key]!
                guard remote.key == key, ["meeting","prompt"].contains(remote.kind), remote.version.count <= 20, remote.version.allSatisfy({ UUID(uuidString:$0.key) != nil && $0.value >= 0 && $0.value < Int.max-1 }) else { throw AppError.message("Invalid shared notebook record.") }
                try validate(remote)
                guard var local = ledger.records[key] else { ledger.records[key] = remote; imported += 1; continue }
                if local.payload == remote.payload { local.version = joined(local.version,remote.version); ledger.records[key] = local; continue }
                if dominates(local.version,remote.version) { continue }
                if dominates(remote.version,local.version) { ledger.records[key] = remote; imported += 1; continue }
                // Concurrent edits: deterministic winner plus a named copy of the other text.
                // An edit wins over a concurrent deletion; no text is discarded.
                let winner: Record, loser: Record
                if local.payload == nil { if local.deletedHash == hash(remote.payload) { winner = local; loser = remote } else { winner = remote; loser = local } }
                else if remote.payload == nil { if remote.deletedHash == hash(local.payload) { winner = remote; loser = local } else { winner = local; loser = remote } }
                else if hash(local.payload) < hash(remote.payload) { winner = local; loser = remote }
                else { winner = remote; loser = local }
                var merged = winner; merged.version = joined(local.version,remote.version); ledger.records[key] = merged
                if winner.payload != nil, let payload = loser.payload {
                    let conflictID = loser.id + "-conflict-" + String(hash(payload).prefix(12))
                    var conflict = Record(kind:loser.kind,id:conflictID,version:merged.version,payload:payload)
                    if loser.kind == "meeting" { var value = try JSONDecoder().decode(Meeting.self,from:payload); value.id = conflictID; value.title += " — conflicting edit"; conflict.payload = try canonical(value) }
                    else { var value = try JSONDecoder().decode(PromptCard.self,from:payload); value.id = conflictID; value.title += " — conflicting edit"; conflict.payload = try encoder().encode(value) }
                    if ledger.records[conflict.key] == nil { ledger.records[conflict.key] = conflict; conflicts += 1 }
                }
            }
        }
        var mergedState = state
        for record in ledger.records.values {
            if record.kind == "meeting" {
                let original = mergedState.meetings.first { $0.id == record.id }
                mergedState.meetings.removeAll { $0.id == record.id }
                if let payload = record.payload {
                    var meeting = try JSONDecoder().decode(Meeting.self,from:payload)
                    meeting.audioFile = original?.audioFile; meeting.audioRecordedAt = original?.audioRecordedAt; meeting.voices = original?.voices
                    mergedState.meetings.append(meeting)
                }
            } else {
                let index = mergedState.prompts.firstIndex { $0.id == record.id }
                if let payload = record.payload { let prompt = try JSONDecoder().decode(PromptCard.self,from:payload); if let index { mergedState.prompts[index] = prompt } else { mergedState.prompts.append(prompt) } }
                else { mergedState.prompts.removeAll { $0.id == record.id } }
            }
        }
        // A Mac on an older build may still share a retired built-in; it stays cleared here, and the
        // next pass records the deletion so the other Mac clears it too.
        PromptLibrary.dropRetired(&mergedState.prompts)
        // A Mac still on an older Ralph may sync back an old built-in body.
        PromptLibrary.refreshUnedited(&mergedState.prompts)
        _ = try StateRepository.decode(encoder().encode(mergedState))
        // Persist merged text before the journal, so a crash cannot acknowledge an unseen edit.
        state = mergedState
        try StateRepository(root:localRoot).save(mergedState)
        let encoded = try encoder().encode(ledger)
        try encoded.write(to:ledgerURL,options:.atomic)
        try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:ledgerURL.path)
        try encoded.write(to:folder.appendingPathComponent(device + ".json"),options:.atomic)
        return Result(imported:imported,conflicts:conflicts)
    }
    static func validate(_ record: Record) throws {
        guard let payload = record.payload else { return }
        if record.kind == "meeting" {
            let meeting = try JSONDecoder().decode(Meeting.self,from:payload)
            guard meeting.id == record.id, meeting.audioFile == nil, meeting.voices == nil else { throw AppError.message("Shared meeting contains unexpected audio paths.") }
        } else { guard try JSONDecoder().decode(PromptCard.self,from:payload).id == record.id else { throw AppError.message("Invalid shared prompt identity.") } }
    }
}
