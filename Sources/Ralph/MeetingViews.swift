import SwiftUI
import AppKit
import AVFoundation
import RalphCore

struct MeetingsView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var audio: AudioController
    @FocusState private var transcriptFocused: Bool
    @FocusState private var titleFocused: Bool
    @State private var timestamps = false
    @State private var player: AVAudioPlayer?
    var meetings: [Meeting] { store.state.meetings.filter { store.search.isEmpty || "\($0.title) \($0.transcript)".localizedCaseInsensitiveContains(store.search) }.sorted { $0.date > $1.date } }
    var body: some View {
        HStack(spacing:0) {
            VStack(alignment:.leading,spacing:14) {
                HStack {
                    VStack(alignment:.leading,spacing:4) { Text("Meeting shelf").font(Type.pixel(12)); Text("Record. Transcribe. Copy.").font(Type.body(size:11.5)).foregroundStyle(Palette.secondary) }
                    Spacer()
                    Button { store.newMeeting() } label: { Image(systemName:"plus") }.buttonStyle(QuietButton(compact:true)).help("New meeting (⌘N)")
                }
                ScrollView {
                    VStack(spacing:10) {
                        ForEach(meetings) { meeting in ShelfCard(meeting:meeting,selected:store.selectedMeeting == meeting.id) { store.selectedMeeting = meeting.id; player?.stop() } }
                    }.padding(.trailing,6).padding(.bottom,6)
                }
                HStack(spacing:6) { Image(systemName:store.sharedURL == nil ? "internaldrive":"icloud"); Text(store.sharedURL == nil ? "Saved on this Mac" : "Text syncs · audio stays here") }.smallLabel()
            }.padding(20).frame(width:256).background(Palette.sidebar.opacity(0.5))
            Rectangle().fill(Palette.ink).frame(width:2)
            if let id = store.selectedMeeting, let meeting = store.state.meetings.first(where:{$0.id == id}) {
                editor(meeting).padding(.horizontal,26).padding(.vertical,22)
            } else {
                VStack(spacing:14) {
                    EmptyState(icon:"waveform",title:"Keep the whole conversation.",detail:"Record a Meet or Discord call, import audio, or paste a transcript.",mood:.letter)
                    Button("New meeting") { store.newMeeting() }.buttonStyle(PixelButton())
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }.onAppear { if store.selectedMeeting == nil { store.selectedMeeting = meetings.first?.id } }.onDisappear { player?.stop() }
    }
    private func binding(_ id: String,_ key: WritableKeyPath<Meeting,String>) -> Binding<String> {
        Binding(get:{store.state.meetings.first(where:{$0.id == id})?[keyPath:key] ?? ""},set:{value in
            if let index = store.state.meetings.firstIndex(where:{$0.id == id}) { store.state.meetings[index][keyPath:key] = value; store.state.meetings[index].updatedAt = Date() }
        })
    }
    private func editor(_ meeting: Meeting) -> some View {
        VStack(alignment:.leading,spacing:14) {
            TextField("",text:binding(meeting.id,\.title),prompt:Text("Meeting title").foregroundColor(Palette.secondary.opacity(0.7)))
                .textFieldStyle(.plain).font(Type.body(size:26,weight:.bold)).focused($titleFocused).focusEffectDisabled()
                .padding(.bottom,4).overlay(alignment:.bottom) { Rectangle().fill(titleFocused ? Palette.focus:Palette.line).frame(height:titleFocused ? 2:1) }
            HStack(spacing:10) {
                RalphPicker(selection:Binding(get:{meeting.workspace},set:{value in if let index = store.state.meetings.firstIndex(where:{$0.id == meeting.id}) { store.state.meetings[index].workspace = value; store.state.meetings[index].updatedAt = Date() } }),
                             options:Workspace.allCases.map { ($0.displayName,$0) },compact:true).frame(width:150)
                Text(meeting.date,format:.dateTime.month(.abbreviated).day().hour().minute()).font(Type.body(size:12)).foregroundStyle(Palette.secondary)
                Spacer()
            }
            HStack(spacing:10) {
                if audio.recording { Button { audio.stopRecording() } label: { Label("Stop & transcribe",systemImage:"stop.fill") }.buttonStyle(PixelButton(color:Palette.recordFill)) }
                else {
                    Button { Task { await audio.startRecording(meetingID:meeting.id,store:store) } } label: { Label(store.state.preferences.captureMode == "Mic only" ? "Record mic":"Record meeting",systemImage:"mic.fill") }
                        .buttonStyle(PixelButton(color:Palette.recordFill)).disabled(audio.starting || audio.finalizing || meeting.audioFile != nil)
                }
                Button("Import audio") { audio.importAudio(meetingID:meeting.id,store:store) }.buttonStyle(QuietButton()).disabled(audio.recording || audio.finalizing || meeting.audioFile != nil)
                if meeting.audioFile != nil && !audio.recording {
                    Button { play(meeting,at:0) } label: { Label("Play",systemImage:"play.fill") }.buttonStyle(QuietButton()).disabled(audio.finalizing)
                    if audio.transcribingMeetingID == meeting.id { Button("Cancel") { audio.cancelTranscription() }.buttonStyle(QuietButton()) }
                    else { Button("Transcribe") { Task { await audio.transcribe(meetingID:meeting.id,store:store) } }.buttonStyle(QuietButton()).disabled(audio.finalizing) }
                }
                if player?.isPlaying == true { Button("Stop playback") { player?.stop(); player = nil }.buttonStyle(GhostButton()) }
                Spacer(minLength:0)
            }
            Text(audio.finalizing ? "Saving the recording…" : audio.transcribingMeetingID == meeting.id ? "Finishing the transcript…" : store.state.preferences.captureMode == "Mic only" ? "Microphone only. Choose Meeting audio + mic in Settings to label the other side." : "Your mic is you; Meet, Discord and other Mac audio is the other side. It's transcribed while you talk, so it's ready right after Stop.\(store.state.preferences.meetingShortcut == "Off" ? "" : " \(store.state.preferences.meetingShortcut) starts or stops from any app.")")
                .font(Type.body(size:11.5)).foregroundStyle(audio.transcribing || audio.finalizing ? Palette.ochre:Palette.secondary).fixedSize(horizontal:false,vertical:true)
            if let error = audio.error { Text(error).font(Type.body(size:11.5,weight:.semibold)).foregroundStyle(Palette.record).textSelection(.enabled).fixedSize(horizontal:false,vertical:true) }
            if meeting.voices != nil || meeting.segments?.contains(where:{ $0.speaker != nil }) == true {
                OtherSpeakerField(meeting:meeting).id(meeting.id)
            }
            HStack(spacing:10) {
                FieldLabel(text:"Transcript")
                Spacer()
                if meeting.segments?.isEmpty == false { Toggle("Timestamps",isOn:$timestamps).toggleStyle(PixelCheckbox()) }
                Button("Paste") { if let text = NSPasteboard.general.string(forType:.string) { binding(meeting.id,\.transcript).wrappedValue += (meeting.transcript.isEmpty ? "":"\n\n") + text } }.buttonStyle(QuietButton(compact:true))
            }
            if audio.recording && audio.recordingMeetingID == meeting.id {
                ScrollViewReader { scroller in
                    ScrollView {
                        VStack(alignment:.leading,spacing:10) {
                            HStack(spacing:8) { Circle().fill(Palette.record).frame(width:8,height:8); Text("LIVE · each side is transcribed as you talk").smallLabel(Palette.record) }
                            Text(audio.liveText.isEmpty ? "The first lines appear about 20 seconds in." : audio.liveText).font(Type.body(size:14)).lineSpacing(5)
                                .foregroundStyle(audio.liveText.isEmpty ? Palette.secondary : Palette.text).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                            Color.clear.frame(height:1).id("end")
                        }.padding(16)
                    }.onChange(of:audio.liveText) { _,_ in scroller.scrollTo("end",anchor:.bottom) }
                }.frame(maxHeight:.infinity).sticker(Palette.field,padding:0,shadow:0,line:1.5,outline:Palette.fieldLine)
            } else if timestamps, let segments = meeting.segments {
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:12) {
                        ForEach(segments) { segment in
                            HStack(alignment:.top,spacing:12) {
                                Button(String(format:"%02d:%02d",Int(segment.start)/60,Int(segment.start)%60)) { play(meeting,at:segment.start) }.buttonStyle(.plain).font(Type.code(11,weight:.semibold)).foregroundStyle(Palette.slate).disabled(meeting.audioFile == nil)
                                if let speaker = segment.speaker {
                                    Text(speaker == SpeakerTranscript.me ? store.myTranscriptName : (meeting.otherSpeaker ?? SpeakerTranscript.defaultOthers))
                                        .font(Type.body(size:12,weight:.bold)).foregroundStyle(speaker == SpeakerTranscript.me ? Palette.green : Palette.plum).frame(width:80,alignment:.leading).lineLimit(1)
                                }
                                Text(segment.text).font(Type.body(size:14)).lineSpacing(4).textSelection(.enabled); Spacer()
                            }
                        }
                    }.padding(16)
                }.frame(maxHeight:.infinity).sticker(Palette.field,padding:0,shadow:0,line:1.5,outline:Palette.fieldLine)
            } else {
                RalphEditor(text:binding(meeting.id,\.transcript),placeholder:"Record, import audio, paste, or hold the quick-bar shortcut to dictate. Everything here is editable.",size:14,minHeight:220,lineSpacing:6,focus:$transcriptFocused).frame(maxHeight:.infinity)
            }
            HStack(spacing:10) {
                Text("\(meeting.transcript.split(whereSeparator: { $0.isWhitespace }).count) WORDS").smallLabel()
                Text("English / Urdu / Hindi: check names and code-switching. Audio is removed 7 days after transcription; text is kept.").font(Type.body(size:11)).foregroundStyle(Palette.secondary).lineLimit(2)
                Spacer()
                Button("Export text") { export(meeting) }.buttonStyle(QuietButton())
                Button { store.copy(meeting.transcript,message:"Whole transcript copied — ready for ChatGPT") } label: { Label("Copy transcript",systemImage:"doc.on.doc") }.buttonStyle(PixelButton()).disabled(meeting.transcript.isEmpty)
            }
        }
    }
    private func play(_ meeting: Meeting,at seconds: Double) {
        guard let file = meeting.audioFile else { return }
        do { player?.stop(); player = try AVAudioPlayer(contentsOf:store.repository.audioURL.appendingPathComponent(file)); player?.currentTime = seconds; player?.play() }
        catch { audio.error = error.localizedDescription }
    }
    private func export(_ meeting: Meeting) {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "Meeting-\(Dates.dayString(meeting.date)).txt"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try "\(meeting.title)\n\(meeting.date.formatted())\n\n\(meeting.transcript)".write(to:url,atomically:true,encoding:.utf8); store.notice = "Transcript exported" }
        catch { store.errors["Export"] = error.localizedDescription }
    }
}

private struct ShelfCard: View {
    var meeting: Meeting; var selected: Bool; var action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action:action) {
            VStack(alignment:.leading,spacing:7) {
                Text(meeting.title.isEmpty ? "Untitled meeting":meeting.title).font(Type.body(size:13,weight:.bold)).lineLimit(2).multilineTextAlignment(.leading)
                HStack(spacing:6) {
                    Text(meeting.date,format:.dateTime.month(.abbreviated).day())
                    if meeting.audioFile != nil { Image(systemName:"waveform") }
                    if !meeting.transcript.isEmpty { Image(systemName:"text.alignleft") }
                    Spacer()
                    Text(meeting.workspace.displayName).font(Type.body(size:10,weight:.bold))
                }.font(Type.body(size:10.5)).opacity(0.75)
            }.foregroundStyle(selected ? Palette.onToast:Palette.text).frame(maxWidth:.infinity,alignment:.leading)
                .sticker(selected ? Palette.toast : hovering ? Palette.raised:Palette.panel,padding:13,shadow:selected ? 3:2,line:1.5)
        }.buttonStyle(.plain).onHover { hovering = $0 }
    }
}

/// Names the other side. Their lines in the transcript are relabelled as you type.
private struct OtherSpeakerField: View {
    @EnvironmentObject var store: Store
    var meeting: Meeting
    @State private var draft = ""
    var body: some View {
        HStack(alignment:.bottom,spacing:12) {
            RalphTextField(title:"Who's on the other side?",placeholder:SpeakerTranscript.defaultOthers,text:$draft,icon:"person.2").frame(width:260)
            Text("\(store.myTranscriptName) is you (your mic). On a group call everyone else shares this name. Your own name is set in Settings → Local speech.")
                .font(Type.body(size:11)).foregroundStyle(Palette.secondary).fixedSize(horizontal:false,vertical:true).padding(.bottom,4)
        }
        .onAppear { draft = meeting.otherSpeaker ?? "" }
        .onChange(of:draft) { _,value in store.renameOtherSpeaker(meeting.id,to:value) }
    }
}
