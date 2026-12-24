import Testing
import Foundation
@testable import RalphCore

@Suite struct SpeakerTests {
    private func word(_ start: Double,_ text: String,end: Double? = nil) -> TranscriptSegment { TranscriptSegment(id:0,start:start,text:text,end:end ?? start + 0.3) }

    @Test func wordsBecomeLinesAtPausesAndFillerIsDropped() {
        let words = [word(0.5,"Can"),word(0.7,"you"),word(0.9,"check?"),word(9.0,"Thanks,"),word(9.4,"[BLANK_AUDIO]"),word(9.6,"great.")]
        let lines = SpeakerTranscript.utterances(words,speaker:SpeakerTranscript.me,shift:2)
        #expect(lines.map(\.text) == ["Can you check?","Thanks, great."])
        #expect(lines.map(\.start) == [2.5,11.0])
        #expect(lines.allSatisfy { $0.speaker == SpeakerTranscript.me })
        #expect(SpeakerTranscript.utterances([word(1,"(music)")],speaker:0).isEmpty)
    }

    /// Whisper can stretch one word's end across a long silence; lines must still interleave.
    @Test func bothSidesInterleaveByTimeEvenWhenAWordEndRunsLong() {
        let me = SpeakerTranscript.utterances([word(0.5,"Can"),word(2.4,"lunch?",end:9.0),word(9.1,"Thanks.")],speaker:SpeakerTranscript.me)
        let them = SpeakerTranscript.utterances([word(4.0,"Yeah,"),word(4.4,"after"),word(4.8,"lunch.")],speaker:SpeakerTranscript.others)
        let text = SpeakerTranscript.text(SpeakerTranscript.merge(me:me,others:them),me:"Alex",others:"Jamie")
        #expect(text == "Alex: Can lunch?\nJamie: Yeah, after lunch.\nAlex: Thanks.")
    }

    @Test func backToBackLinesFromOnePersonJoinIntoOneTurn() {
        let me = [TranscriptSegment(id:0,start:0,text:"First.",end:1,speaker:0),TranscriptSegment(id:1,start:3,text:"Second.",end:4,speaker:0)]
        #expect(SpeakerTranscript.text(SpeakerTranscript.merge(me:me,others:[]),me:"Me",others:"Others") == "Me: First. Second.")
    }

    @Test func theirVoiceLeakingIntoYourMicIsDropped() {
        let them = [TranscriptSegment(id:0,start:10,text:"I will look at it after lunch today",end:13,speaker:1)]
        let me = [TranscriptSegment(id:0,start:10.2,text:"I will look at it after lunch",end:12.8,speaker:0),
                  TranscriptSegment(id:1,start:11,text:"Sounds good",end:11.6,speaker:0)]
        let merged = SpeakerTranscript.merge(me:me,others:them)
        #expect(merged.map(\.text) == ["I will look at it after lunch today","Sounds good"])
        #expect(merged.map(\.id) == [0,1])
    }

    @Test func renamingTouchesOnlyTheOtherSidesLineStarts() {
        let text = "Me: Ask Others: about it\nOthers: Sure.\nOthers: Later."
        #expect(SpeakerTranscript.rename(text,from:"Others",to:"Jamie") == "Me: Ask Others: about it\nJamie: Sure.\nJamie: Later.")
        #expect(SpeakerTranscript.rename(text,from:"Others",to:"") == text)
    }

    @Test func timestampsKeepTheirEndTime() throws {
        let rows = try TranscriptParser.segments(Data(#"{"transcription":[{"offsets":{"from":1500,"to":3000},"text":" Hi"}]}"#.utf8))
        #expect(rows.first?.start == 1.5 && rows.first?.end == 3.0)
    }

    @Test func voiceTracksStayOnThisMacAndExpireWithTheRecording() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Ralph-voices-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let repo = StateRepository(root:root); try repo.prepare()
        for name in ["mix.m4a","me.m4a","them.m4a"] { try Data("a".utf8).write(to:repo.audioURL.appendingPathComponent(name)) }
        var state = AppState(); var meeting = Meeting(title:"Call")
        meeting.audioFile = "mix.m4a"; meeting.voices = VoiceTracks(me:"me.m4a",others:"them.m4a",othersOffset:0.4)
        meeting.transcript = "Me: hi"; meeting.transcriptUpdatedAt = Date().addingTimeInterval(-30*86400)
        state.meetings = [meeting]
        try repo.save(state)
        #expect(try repo.load().meetings[0].voices?.others == "them.m4a")
        // Backups carry the playable mix only.
        let backup = root.appendingPathComponent("backup")
        try repo.export(to:backup,state:state)
        #expect(try StateRepository(root:backup).load().meetings[0].voices == nil)
        // A shared notebook record never names local files.
        #expect(try JSONDecoder().decode(Meeting.self,from:NotebookSync.canonical(meeting)).voices == nil)
        // Expiry removes all three files.
        #expect(try Maintenance.expireAudio(state:&state,repository:repo) == 3)
        #expect(state.meetings[0].voices == nil && state.meetings[0].audioFile == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath:repo.audioURL.path).isEmpty)
    }

    @Test func unsafeVoiceFileNamesAreRejected() throws {
        var state = AppState(); var meeting = Meeting(); meeting.voices = VoiceTracks(me:"../x",others:"y.m4a",othersOffset:0); state.meetings = [meeting]
        #expect(throws:(any Error).self) { try StateRepository.decode(JSONEncoder().encode(state)) }
    }

    @Test func aTakeCanRankALongInProgressList() throws {
        let ids = (1...40).map { "\"ENG-\($0)\"" }.joined(separator:",")
        let json = #"{"version":1,"writtenAt":"2026-11-22T23:00:00+05:00","headline":"Clear the reviews first","reasons":[],"order":["# + ids + #"]}"#
        #expect(try JudgeTake.decode(Data(json.utf8)).order?.count == 40)
    }

    @Test func dictationBecomesOneCleanParagraph() {
        #expect(SpeakerTranscript.plain(" Send the build\n to Jamie tonight. [BLANK_AUDIO]\n") == "Send the build to Jamie tonight.")
        #expect(SpeakerTranscript.plain("[BLANK_AUDIO]\n") == "")
        #expect(SpeakerTranscript.plain("(music)") == "")
    }
}
