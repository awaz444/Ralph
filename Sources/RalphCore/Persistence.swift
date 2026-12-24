import Foundation

public struct StateRepository {
    public let root: URL
    public var stateURL: URL { root.appendingPathComponent("state.json") }
    public var audioURL: URL { root.appendingPathComponent("Recordings", isDirectory: true) }
    public init(root: URL) { self.root = root }
    public static var defaultRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Ralph", isDirectory: true)
    }
    public func prepare() throws {
        try FileManager.default.createDirectory(at: audioURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
    }
    public func load() throws -> AppState {
        guard FileManager.default.fileExists(atPath: stateURL.path) else { return AppState() }
        return try Self.decode(Data(contentsOf: stateURL))
    }
    public static func decode(_ data: Data) throws -> AppState {
        guard var object = try JSONSerialization.jsonObject(with:data) as? [String:Any], let version = object["schemaVersion"] as? Int, (1...2).contains(version) else { throw AppError.message("Unsupported data format. Update the app before opening it.") }
        guard ["items","meetings","prompts","pullRequests"].allSatisfy({ object[$0] is [[String:Any]] }), object["preferences"] is [String:Any], object["overlays"] is [String:Any], object["sync"] is [String:Any] else { throw AppError.message("The saved workspace is incomplete. Your existing data was kept.") }
        let defaults = try JSONSerialization.jsonObject(with:JSONEncoder().encode(AppState())) as! [String:Any]
        var preferences = object["preferences"] as? [String:Any] ?? [:]
        if version == 1 {
            preferences["nightStart"] = 22
        }
        object["schemaVersion"] = 2
        // A library saved before 0.4.6 has had only the original built-ins, so the later ones arrive once.
        if preferences["offeredPrompts"] == nil { preferences["offeredPrompts"] = PromptLibrary.original }
        if preferences["takeSpeed"] == nil { preferences["takeSpeed"] = preferences["claudeTakeSpeed"] }
        if preferences["codexSkills"] == nil { preferences["codexSkills"] = preferences["claudeCommands"] }
        object["preferences"] = (defaults["preferences"] as! [String:Any]).merging(preferences) { _, saved in saved }
        var state = try JSONDecoder().decode(AppState.self, from:JSONSerialization.data(withJSONObject:defaults.merging(object) { _, saved in saved }))
        PromptLibrary.migrate(&state.prompts, offered: &state.preferences.offeredPrompts)
        guard Set(state.items.map(\.id)).count == state.items.count,
              Set(state.meetings.map(\.id)).count == state.meetings.count,
              Set(state.prompts.map(\.id)).count == state.prompts.count else {
            throw AppError.message("The data contains duplicate IDs. Your existing data was kept.")
        }
        guard state.meetings.allSatisfy({ $0.audioFiles.allSatisfy(Self.safeFilename) }),
              (0...23).contains(state.preferences.nightStart), (0...23).contains(state.preferences.nightEnd),
              (0...23).contains(state.preferences.workdayStart), (0...23).contains(state.preferences.workdayEnd),
              ["Follow shift","Day","Dusk"].contains(state.preferences.appearance),
              TimeZone(identifier: state.preferences.timeZone) != nil else {
            throw AppError.message("The backup contains invalid dates, settings, or recording paths.")
        }
        return state
    }
    public static func safeFilename(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\\")
    }
    public func save(_ state: AppState) throws {
        try prepare()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(state)
        _ = try Self.decode(data)
        if FileManager.default.fileExists(atPath: stateURL.path) {
            let old = try Data(contentsOf: stateURL)
            // Never replace a recoverable backup with a corrupt primary file.
            _ = try Self.decode(old)
            try old.write(to: root.appendingPathComponent("state.previous.json"), options: .atomic)
        }
        try data.write(to: stateURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: stateURL.path)
    }
    public func export(to directory: URL, state: AppState) throws {
        // Backups carry the playable recording only. The separate voice tracks are working
        // files; a restored meeting can still be transcribed, just without speaker labels.
        var state = state
        for index in state.meetings.indices { state.meetings[index].voices = nil }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let target = StateRepository(root: directory)
        try target.save(state)
        for file in Set(state.meetings.compactMap(\.audioFile)) {
                let source = audioURL.appendingPathComponent(file)
                guard FileManager.default.fileExists(atPath: source.path) else {
                    throw AppError.message("A recording is missing: \(file). The backup is incomplete.")
                }
                try FileManager.default.copyItem(at: source, to: target.audioURL.appendingPathComponent(file))
        }
    }
}
