import SwiftUI
import AppKit
import RalphCore
import ServiceManagement

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @State private var linearKey = ""
    @State private var githubKey = ""
    @State private var connectionMessage = ""
    @State private var oldPin = PinEntry()
    @State private var newPin = PinEntry()
    /// Which PIN row holds typing: 0 none, 1 current, 2 new. Nothing until a row is clicked.
    @State private var pinRow = 0
    private var hours: [(String,Int)] { (0..<24).map { (String(format:"%02d:00",$0),$0) } }
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:26) {
                VStack(alignment:.leading,spacing:8) {
                    Text("Make this desk yours.").font(Type.pixel(18))
                    Text("Connections, your rhythm, local speech, two Macs, and ChatGPT's view of your queue.").font(Type.body(size:13)).foregroundStyle(Palette.secondary)
                }
                if store.demo { Badge(text:"Demo mode · connections are disabled",color:Palette.ochre) }
                if !connectionMessage.isEmpty { Text(connectionMessage).font(Type.body(size:12,weight:.semibold)).foregroundStyle(Palette.green).textSelection(.enabled) }

                section("Connections",trailing:"CONNECTED SERVICES") {
                    note("Tokens are saved on this Mac in a file only your account can read, never in backups or sync. Only a confirmed Mark Done can change a Linear ticket.")
                    VStack(alignment:.leading,spacing:12) {
                        HStack { Text("Linear").font(Type.body(size:15,weight:.bold)); Spacer(); stamp("Linear") }
                        credentialField("Linear API key",text:$linearKey,account:"linear")
                        HStack(spacing:12) {
                            Button("Create a key in Linear") { NSWorkspace.shared.open(URL(string:"https://linear.app/settings/account/security")!) }.buttonStyle(QuietButton())
                            note("Security & access → Personal API keys → New key. Read access is enough for the queue. To mark tickets Done from Ralph, use a key with write access.")
                        }
                        if let problem = store.errors["Linear"] { Text(problem).font(Type.body(size:12,weight:.semibold)).foregroundStyle(Palette.crust).textSelection(.enabled) }
                    }
                    InkRule()
                    VStack(alignment:.leading,spacing:12) {
                        HStack { Text("GitHub").font(Type.body(size:15,weight:.bold)); Spacer(); stamp("GitHub") }
                        RalphTextField(title:"Username",placeholder:"octocat",text:$store.state.preferences.githubUsername,icon:"person").frame(maxWidth:340)
                        credentialField("GitHub token",text:$githubKey,account:"github")
                        note("Open PRs, review requests and recent merges for stale ticket checks. Private repositories depend on the token's access.")
                    }
                    HStack { Button(store.syncing ? "Refreshing…":"Refresh connected sources") { Task { await store.refreshAll() } }.buttonStyle(PixelButton()).disabled(store.syncing); Spacer(); note("Auto-refresh every \(max(5,store.state.preferences.refreshMinutes)) min while open") }
                }.disabled(store.demo)

                section("Your rhythm",trailing:"NO MODEL REQUIRED") {
                    VStack(alignment:.leading,spacing:6) {
                        FieldLabel(text:"Appearance")
                        ChipBar(selection:$store.state.preferences.appearance,options:[("Follow my shift","Follow shift"),("Day","Day"),("Dusk","Dusk")])
                        note("Follow my shift turns Ralph to dusk from \(String(format:"%02d:00",store.state.preferences.nightStart)) to \(String(format:"%02d:00",store.state.preferences.nightEnd)).")
                    }
                    HStack(alignment:.top,spacing:12) {
                        RalphPicker(title:"Night shift starts",selection:$store.state.preferences.nightStart,options:hours).frame(width:170)
                        RalphPicker(title:"Night shift ends",selection:$store.state.preferences.nightEnd,options:hours).frame(width:170)
                        RalphPicker(title:"Work day starts",selection:$store.state.preferences.workdayStart,options:hours).frame(width:170)
                        RalphPicker(title:"Work day ends",selection:$store.state.preferences.workdayEnd,options:hours).frame(width:170)
                    }
                    note("Linear gets a priority boost during the night shift; local tasks outside it. The work day (14:00 → 08:00 by default) sets when ChatGPT's take expires and when Ralph sleeps.")
                    RalphPicker(title:"Time zone",selection:$store.state.preferences.timeZone,options:Array(Set(["UTC","America/New_York","America/Los_Angeles","Europe/London",TimeZone.current.identifier,store.state.preferences.timeZone])).sorted().map { ($0,$0) }).frame(width:300)
                    RalphPicker(title:"Pins versus deadlines",selection:$store.state.preferences.pinPolicy,options:[("Urgent / overdue first","Urgent first"),("Always my pins first","Pins first")]).frame(width:300)
                    note("Urgent or overdue work can come before your pins; blocked work moves down. Today shows only tickets assigned to you — tickets you created for someone else stay out.")
                    Toggle("Completion sounds",isOn:$store.state.preferences.soundsEnabled).toggleStyle(PixelSwitch())
                    note("A finished focus session or local transcription adds a day to your streak. No levels or XP.")
                }

                section("Project weights",trailing:"URGENCY IS RELATIVE") {
                    note("How much each project matters, 1–10. Weight leads the ranking (one step ≈ one priority level), and urgent or overdue work only jumps the queue in projects weighted \(ProjectWeights.interruptAt) or more. ChatGPT sees those weights when you ask.")
                    LazyVGrid(columns:[GridItem(.flexible(),alignment:.leading),GridItem(.flexible(),alignment:.leading)],alignment:.leading,spacing:12) {
                        ForEach(ProjectWeights.rows(for:store.state.items),id:\.key) { row in
                            RalphStepper(label:row.name,value:Binding(get:{ store.state.preferences.projectWeights[row.key] ?? ProjectWeights.defaults[row.key] ?? store.state.preferences.projectWeights["linear"] ?? 10 },set:{ store.state.preferences.projectWeights[row.key] = $0 }),range:1...10,labelWidth:150)
                        }
                    }
                    Button("Reset to defaults") { store.state.preferences.projectWeights = ProjectWeights.defaults }.buttonStyle(GhostButton()).disabled(store.state.preferences.projectWeights == ProjectWeights.defaults)
                }

                section("Work queue for ChatGPT",trailing:"READ-ONLY SNAPSHOT") {
                    note("Ralph writes now.md and now.json: your ranked, assigned work with reasons, shift and PRs. Transcripts, private notes, descriptions and recordings are never included. ChatGPT can leave a take that shows on Today until \(String(format:"%02d:00",store.state.preferences.workdayEnd)).")
                    Toggle("Write the snapshot for ChatGPT",isOn:$store.state.preferences.agentSnapshot).toggleStyle(PixelSwitch())
                    VStack(alignment:.leading,spacing:6) {
                        FieldLabel(text:"Ask ChatGPT (⌘J, the Today button, the quick bar or the menu bar)")
                        ChipBar(selection:$store.state.preferences.takeSpeed,options:[("Thorough · high effort","Thorough"),("Fast · low effort","Fast")])
                        note("Ask sends your current queue snapshot through Codex using your ChatGPT sign-in on this Mac. Ralph runs it in a temporary, read-only session. Tasks it leaves out keep their local priority order.")
                    }
                    HStack(spacing:10) {
                        Button { store.copy(store.askCodexPrompt,message:"Prompt copied — paste it into Codex") } label: { Label("Copy “ask ChatGPT” prompt",systemImage:"doc.on.doc") }.buttonStyle(PixelButton(color:Palette.plum)).disabled(!store.canAsk)
                        Button("Write now") { store.writeAgentSnapshot(force:true) }.buttonStyle(QuietButton()).disabled(!store.state.preferences.agentSnapshot || store.demo)
                        Button("Show folder") { NSWorkspace.shared.open(store.agentFolder) }.buttonStyle(GhostButton()).disabled(store.demo)
                    }
                    Text(store.agentFolder.path).font(Type.code(10.5)).foregroundStyle(Palette.secondary).textSelection(.enabled)
                    if let written = store.agentWrittenAt { note("Last written \(written.formatted(date:.omitted,time:.shortened)) on \(Store.computerName).") }
                }

                section("Local speech",trailing:"LOADS ONLY WHEN NEEDED") {
                    note("Recordings are transcribed on this Mac with whisper.cpp, in short pieces while you talk, so the transcript is ready a second or two after Stop. Your mic is labelled as you; the meeting audio is the other side.")
                    HStack(alignment:.top,spacing:12) {
                        RalphTextField(title:"Your name in transcripts",placeholder:SpeakerTranscript.defaultMe,text:$store.state.preferences.transcriptName,icon:"person").frame(width:250)
                        VStack(alignment:.leading,spacing:6) {
                            FieldLabel(text:"Meeting notes · start or stop a recording")
                            ChipBar(selection:Binding(get:{ store.state.preferences.meetingShortcut },set:{ store.state.preferences.meetingShortcut = $0; store.syncShortcuts() }),options:GlobalHotkeys.meetingChoices.map { ($0.label,$0.value) })
                        }
                    }
                    VStack(alignment:.leading,spacing:6) {
                        FieldLabel(text:"Quick bar & dictation · tap for the quick bar, hold to talk")
                        ChipBar(selection:Binding(get:{ store.state.preferences.quickBarShortcut },set:{ store.state.preferences.quickBarShortcut = $0; store.syncShortcuts() }),options:GlobalHotkeys.quickBarChoices.map { ($0.label,$0.value) })
                    }
                    Toggle("Hold the shortcut to dictate into any app (replaces Handy)",isOn:$store.state.preferences.holdToDictate).toggleStyle(PixelSwitch())
                    ForEach([GlobalHotkeys.meeting,GlobalHotkeys.quickBar],id:\.self) { id in
                        if let problem = GlobalHotkeys.shared.problems[id] { Text(problem).font(Type.body(size:12,weight:.semibold)).foregroundStyle(Palette.crust) }
                    }
                    note("Dictation listens only while you hold the key, then types the words where your cursor is. The quick bar records a call, starts hands-free dictation, or pastes a prompt. Typing for you needs Accessibility; until then the text is copied. A floating pill shows while recording or listening, and it's hidden from screen shares.")
                    HStack(alignment:.top,spacing:12) {
                        RalphPicker(title:"Capture",selection:$store.state.preferences.captureMode,options:[("Meeting audio + mic","Meeting audio + mic"),("Mic only","Mic only")]).frame(width:250)
                        RalphPicker(title:"Language",selection:$store.state.preferences.transcriptionLanguage,options:[("Auto detect","auto"),("English","en"),("Urdu","ur"),("Hindi","hi")]).frame(width:200)
                    }
                    Toggle("Offer recording when a Meet / Discord window is visible",isOn:$store.state.preferences.offerMeetingRecording).toggleStyle(PixelSwitch())
                    note("A visible window is a hint, not call detection. The offer never starts recording.")
                    pathRow("Whisper executable",path:$store.state.preferences.whisperExecutable)
                    pathRow("Model file",path:$store.state.preferences.whisperModel)
                    HStack { Badge(text:FileManager.default.isExecutableFile(atPath:store.state.preferences.whisperExecutable) ? "Executable found":"Choose executable",color:Palette.slate); Badge(text:FileManager.default.fileExists(atPath:store.state.preferences.whisperModel) ? "Model found":"Choose model",color:Palette.ochre) }
                    note("Audio is compressed AAC. It is cleaned up 7 days after a successful transcription; unfinished recordings are kept. Mixed-language accuracy still needs a real meeting test.")
                }

                section("Your two Macs",trailing:"ICLOUD DRIVE FOLDER") {
                    note("Pick the same synced folder on both Macs. Transcripts, prompts and ChatGPT's snapshot travel through it every minute while Ralph is open. Recordings, credentials, PINs, ticket caches and device settings stay on each Mac — audio is never written there.")
                    let cloud = CloudDrive.syncs(store.state.preferences.sharedDirectory)
                    HStack(spacing:10) {
                        Button { store.useCloudFolder() } label: { Label("Use iCloud Drive/Ralph",systemImage:"icloud") }.buttonStyle(PixelButton()).disabled(store.demo || store.state.preferences.sharedDirectory == CloudDrive.ralphFolder.path)
                        Button("Choose another folder…") { store.chooseFolder(shared:true) }.buttonStyle(QuietButton())
                        Button("Sync now") { store.maintain(force:true) }.buttonStyle(QuietButton()).disabled(store.state.preferences.sharedDirectory.isEmpty)
                        Button("Turn off") { store.state.preferences.sharedDirectory = "" }.buttonStyle(GhostButton(color:Palette.crust)).disabled(store.state.preferences.sharedDirectory.isEmpty)
                    }
                    HStack(spacing:8) {
                        Image(systemName:store.state.preferences.sharedDirectory.isEmpty ? "xmark.circle" : cloud ? "icloud.fill":"folder.fill").foregroundStyle(store.state.preferences.sharedDirectory.isEmpty ? Palette.secondary:Palette.green)
                        Text(store.state.preferences.sharedDirectory.isEmpty ? "Not configured":store.state.preferences.sharedDirectory).font(Type.code(10.5)).foregroundStyle(Palette.secondary).textSelection(.enabled)
                    }
                    if !store.syncMessage.isEmpty { note(store.syncMessage) }
                    note("With Optimize Mac Storage, Ralph asks iCloud to download any evicted sync files before reading them.")
                }

                section("Privacy & launch",trailing:"THIS MAC") {
                    note("The PIN hides Ralph at launch, on sleep and after \(store.state.preferences.lockAfterMinutes) minutes without input. It is a screen lock; it does not encrypt your data.")
                    HStack(alignment:.bottom,spacing:20) {
                        VStack(alignment:.leading,spacing:6) {
                            FieldLabel(text:"Current PIN")
                            PinBoxes(entry:$oldPin,active:pinRowBinding(1),compact:true) { _ in pinRow = 2 }
                        }
                        VStack(alignment:.leading,spacing:6) {
                            FieldLabel(text:"New PIN · 4 digits")
                            PinBoxes(entry:$newPin,active:pinRowBinding(2),compact:true)
                        }
                        Button("Change PIN") { changePin() }.buttonStyle(QuietButton()).disabled(!oldPin.isComplete || !newPin.isComplete)
                    }
                    HStack(spacing:10) {
                        Toggle("Launch at login",isOn:Binding(get:{ store.loginEnabled },set:{ store.setLoginEnabled($0) })).toggleStyle(PixelSwitch())
                        note(store.loginStatus.isEmpty ? (store.loginEnabled ? "Enabled":"Not enabled"):store.loginStatus)
                    }
                }.disabled(store.demo)

                section("Keep a copy",trailing:"SSD FRIENDLY") {
                    note("Backups include notes, prompts, cached work and recordings. Credentials and speech models are excluded. Restore a backup on the MacBook, then reconnect accounts.")
                    HStack(spacing:10) { Button("Choose automatic backup folder…") { store.chooseFolder(shared:false) }.buttonStyle(PixelButton()); Button("Turn off") { store.state.preferences.backupDirectory = "" }.buttonStyle(GhostButton(color:Palette.crust)).disabled(store.state.preferences.backupDirectory.isEmpty) }
                    Text(store.state.preferences.backupDirectory.isEmpty ? "Choose your SSD folder to enable daily backups.":store.state.preferences.backupDirectory).font(Type.code(10.5)).foregroundStyle(Palette.secondary).textSelection(.enabled)
                    Toggle("Include audio in automatic backups",isOn:$store.state.preferences.backupIncludeAudio).toggleStyle(PixelSwitch())
                    if CloudDrive.syncs(store.state.preferences.backupDirectory) { Text("This backup folder syncs to iCloud, so recordings are always left out of it.").font(Type.body(size:11.5,weight:.semibold)).foregroundStyle(Palette.ochre) }
                    RalphStepper(label:"Automatic backups to keep",value:$store.state.preferences.backupKeepCount,range:1...30)
                    note("Automatic backups run daily while Ralph is open and the destination is available. Manual exports include recordings, except into an iCloud-synced folder.")
                    HStack(spacing:10) { Button("Export backup…") { store.exportBackup() }.buttonStyle(PixelButton()); Button("Restore backup…") { store.restoreBackup() }.buttonStyle(QuietButton()); Button("Show data folder") { NSWorkspace.shared.open(store.repository.root) }.buttonStyle(GhostButton()) }
                    HStack(spacing:10) { Button("Import Linear snapshot…") { store.importSnapshot(workspace:.linear) }.buttonStyle(QuietButton(compact:true)) }
                    Text(store.repository.root.path).font(Type.code(10.5)).foregroundStyle(Palette.secondary).textSelection(.enabled)
                    note("Local files rely on your Mac's filesystem protection. Use FileVault and protect exported backups.")
                }
                HStack(spacing:10) { RalphSprite(mood:.happy).frame(width:28,height:28); note("Ralph \(Store.version) · your personal desk · locally signed, not notarized.") }
            }.padding(28).frame(maxWidth:900,alignment:.leading).frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    private func section<Content: View>(_ title: String,trailing: String,@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment:.leading,spacing:16) { SectionHeading(title:title,trailing:trailing); content() }.frame(maxWidth:.infinity,alignment:.leading).sticker(padding:22,shadow:3,line:1.5)
    }
    private func pinRowBinding(_ row: Int) -> Binding<Bool> {
        Binding(get:{ pinRow == row },set:{ focused in if focused { pinRow = row } else if pinRow == row { pinRow = 0 } })
    }
    private func changePin() {
        defer { oldPin.clear(); newPin.clear(); pinRow = 0 }
        do {
            guard try store.pinVault.verify(oldPin.digits) else { connectionMessage = "Current PIN is incorrect"; return }
            try store.pinVault.set(newPin.digits); connectionMessage = "PIN changed on this Mac"
        } catch { connectionMessage = error.localizedDescription }
    }
    private func note(_ text: String) -> some View { Text(text).font(Type.body(size:12)).foregroundStyle(Palette.secondary).lineSpacing(2).fixedSize(horizontal:false,vertical:true) }
    private func perform(_ action: () throws -> Void) {
        do { try action(); connectionMessage = "Connection saved. Refresh to verify it." }
        catch { connectionMessage = error.localizedDescription }
    }
    private func credentialField(_ label: String,text: Binding<String>,account: String) -> some View {
        HStack(alignment:.bottom,spacing:10) {
            RalphTextField(title:label,placeholder:"Paste to replace the saved token",text:text,icon:"key",secure:true)
            Button("Save") { perform { try Credentials.save(text.wrappedValue.trimmingCharacters(in:.whitespacesAndNewlines),account:account); text.wrappedValue = "" } }.buttonStyle(QuietButton()).disabled(text.wrappedValue.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            Button("Disconnect") { perform { try Credentials.remove(account) }; connectionMessage = "Connection removed. Cached data is kept." }.buttonStyle(GhostButton(color:Palette.crust))
        }
    }
    private func pathRow(_ title: String,path: Binding<String>) -> some View {
        HStack(alignment:.bottom,spacing:10) {
            RalphTextField(title:title,placeholder:"/path/to/file",text:path,code:true)
            Button("Choose…") { let panel = NSOpenPanel(); panel.canChooseDirectories = false; if panel.runModal() == .OK, let url = panel.url { path.wrappedValue = url.path } }.buttonStyle(QuietButton())
        }
    }
    private func stamp(_ key: String) -> some View {
        Group { if let stamp = store.state.sync[key] { Text("\(stamp.count) items · \(stamp.date.formatted(date:.abbreviated,time:.shortened))").font(Type.body(size:11)).foregroundStyle(Palette.secondary) } else { Badge(text:"Not synced",color:Palette.ochre) } }
    }
}
