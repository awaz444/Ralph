import SwiftUI
import AppKit
import AVFoundation
import RalphCore

@main struct RalphApp: App {
    @StateObject private var store: Store
    @StateObject private var audio: AudioController
    @StateObject private var dictation = Dictation()
    @NSApplicationDelegateAdaptor(RalphDelegate.self) private var delegate
    init() {
        Type.register()
        let demo = CommandLine.arguments.contains("--demo") || CommandLine.arguments.contains("--self-test") || CommandLine.arguments.contains("--render-previews") || CommandLine.arguments.contains("--live-test")
        let root = demo ? FileManager.default.temporaryDirectory.appendingPathComponent("Ralph-Demo") : StateRepository.defaultRoot
        let store = Store(root:root,demo:demo), audio = AudioController(), dictation = Dictation()
        // `--demo --locked` opens a throwaway copy on the lock screen, for checking the PIN boxes.
        if demo && CommandLine.arguments.contains("--locked") { store.locked = true }
        _store = StateObject(wrappedValue:store); _audio = StateObject(wrappedValue:audio); _dictation = StateObject(wrappedValue:dictation)
        dictation.store = store
        NSApplication.shared.setActivationPolicy(.regular)
        // Sync, backups, refresh and ChatGPT's snapshot run from launch, even when macOS restores
        // no window (a login-item launch, or a window closed last time). Both calls are idempotent.
        if !demo { Task { @MainActor in
            store.startClock(); store.startAutoRefresh()
            QuickBar.shared.attach(store:store,audio:audio,dictation:dictation); RecordingPill.shared.attach(audio:audio,store:store,dictation:dictation)
        } }
        if let index = CommandLine.arguments.firstIndex(of:"--render-previews"), CommandLine.arguments.count > index + 1 {
            let directory = CommandLine.arguments[index + 1]
            Task { @MainActor in
                do { try renderPreviews(to:URL(fileURLWithPath:directory)); exit(0) }
                catch { print("Preview error: \(error.localizedDescription)"); exit(1) }
            }
        }
        if let index = CommandLine.arguments.firstIndex(of:"--live-test"), CommandLine.arguments.count > index + 4 {
            let a = CommandLine.arguments
            Task { @MainActor in
                do { try await AudioController.liveSelfTest(me:URL(fileURLWithPath:a[index+1]),others:URL(fileURLWithPath:a[index+2]),whisper:a[index+3],model:a[index+4]); exit(0) }
                catch { print("Live test failed: \(error.localizedDescription)"); exit(1) }
            }
        }
        if let index = CommandLine.arguments.firstIndex(of:"--self-test"), CommandLine.arguments.count > index + 2 {
            let report = URL(fileURLWithPath:CommandLine.arguments[index + 1])
            let fixture = URL(fileURLWithPath:CommandLine.arguments[index + 2])
            Task { @MainActor in
                do { try await selfTest(report:report,fixture:fixture); exit(0) }
                catch { print("Self-test failed: \(error.localizedDescription)"); exit(1) }
            }
        }
    }
    var body: some Scene {
        WindowGroup("Ralph") {
            AppRoot().environmentObject(store).environmentObject(audio)
                .frame(minWidth:960,minHeight:640)
                .onAppear { NSApplication.shared.activate(ignoringOtherApps:true); store.startClock(); store.startAutoRefresh(); delegate.audio = audio; delegate.store = store }
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.willSleepNotification)) { _ in store.lock() }
                .onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)) { _ in store.flush() }
        }.windowStyle(.hiddenTitleBar).defaultSize(width:1320,height:860)
            .commands {
                CommandGroup(replacing:.newItem) {
                    Button("New task") { store.route = .today; store.showingNewTask = true }.keyboardShortcut("t").disabled(store.locked)
                    Button("New meeting") { store.newMeeting() }.keyboardShortcut("n")
                    Button(store.route == .words ? "New word" : "Refresh connections") {
                        if store.route == .words { store.newWord() }
                        else { Task { await store.refreshAll() } }
                    }.keyboardShortcut("r").disabled(store.locked)
                    Button("Ask ChatGPT for a take") { store.askChatGPTForTake() }.keyboardShortcut("j").disabled(!store.canAsk || store.askingChatGPT)
                }
                CommandGroup(after:.saveItem) { Button("Back up local data…") { store.exportBackup() } }
            }
        MenuBarExtra(audio.recording ? "Ralph · Recording":"Ralph",systemImage:audio.recording ? "record.circle":"bird") {
            if audio.recording {
                Text("Recording · \(audio.elapsedLabel)")
                Button("Stop & save recording") { audio.stopRecording(); store.flush() }
                Divider()
            }
            if !store.locked {
                Text("\(store.active.count) open · \(store.shiftLabel)")
                if let item = store.ranked.first(where:{ store.state.overlays[$0.id]?.blocked != true })?.item { Text("Next: \(item.identifier) \(item.title)") }
                if let take = store.visibleTake { Text("\(take.displayAuthor): \(take.headline)") }
            }
            Divider()
            Button("Open Ralph") { NSApplication.shared.activate(ignoringOtherApps:true); NSApplication.shared.windows.first?.makeKeyAndOrderFront(nil) }
            if !audio.recording {
                Button(store.state.preferences.meetingShortcut == "Off" ? "Record a call" : "Record a call · \(store.state.preferences.meetingShortcut)") { QuickBar.shared.toggleMeeting() }
                    .disabled(audio.starting || audio.finalizing)
            }
            Button(store.state.preferences.quickBarShortcut == "Off" ? "Quick bar" : "Quick bar · \(store.state.preferences.quickBarShortcut)") { QuickBar.shared.open() }.disabled(store.demo)
            Button("New meeting") { store.newMeeting(); NSApplication.shared.activate(ignoringOtherApps:true) }
            Button(store.askingChatGPT ? "ChatGPT is thinking…" : "Ask ChatGPT for a take") { store.askChatGPTForTake(announce:true) }.disabled(!store.canAsk || store.askingChatGPT)
            Button("Copy “ask ChatGPT” prompt") { store.copy(store.askCodexPrompt,message:"Prompt copied — paste it into Codex") }.disabled(!store.canAsk)
            Button("Refresh") { Task { await store.refreshAll() } }.disabled(store.locked)
            Button("Lock desk") { store.lock() }
            Divider(); Button("Quit") { store.flush(); NSApplication.shared.terminate(nil) }
        }
    }
}

/// Lock screen or desk, themed by the shift (dusk 22:00–06:00 unless pinned in Settings).
struct AppRoot: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Group { if store.locked { LockView() } else { RootView() } }
            .preferredColorScheme(store.dusk ? .dark:.light).font(Type.body()).tint(Palette.green)
            .environment(\.timeZone,TimeZone(identifier:store.state.preferences.timeZone) ?? .current)
    }
}

@MainActor private func renderPreviews(to directory: URL) throws {
    try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
    let store = Store(root:FileManager.default.temporaryDirectory.appendingPathComponent("Ralph-Preview"),demo:true)
    let audio = AudioController()
    store.take = Demo.take()
    let shots: [(String,Route,Int,Int,String,Bool)] = [
        ("today",.today,1320,860,"Day",false),("today-compact",.today,1040,680,"Day",false),("today-dusk",.today,1320,860,"Dusk",false),
        ("today-board",.today,1320,1500,"Day",false),
        ("meetings",.meetings,1320,860,"Day",false),("meetings-dusk",.meetings,1320,860,"Dusk",false),
        ("prompt-library",.prompts,1320,860,"Day",false),
        ("settings",.settings,1320,860,"Day",false),("settings-full",.settings,1320,3000,"Day",false),("lock-setup",.today,1320,860,"Dusk",true),("lock",.today,1320,860,"Dusk",true)
    ]
    for (name,route,width,height,appearance,locked) in shots {
        store.route = route; store.selectedMeeting = store.state.meetings.first?.id
        store.state.preferences.appearance = appearance; store.locked = locked
        // The setup screen shows while no PIN exists; the lock screen once one does.
        if name == "lock-setup" { try? FileManager.default.removeItem(at:store.pinVault.root.appendingPathComponent("pin-verifier.json")) }
        if name == "lock" { try store.pinVault.set("2468") }
        let view = AppRoot().environmentObject(store).environmentObject(audio).frame(width:CGFloat(width),height:CGFloat(height))
        // AppKit-backed controls and ScrollView cannot be flattened by ImageRenderer.
        // Render a dedicated hosting view; this does not capture the user's desktop.
        let host = NSHostingView(rootView:view)
        host.frame = NSRect(x:0,y:0,width:width,height:height)
        host.appearance = NSAppearance(named:appearance == "Dusk" ? .darkAqua:.aqua)
        let window = NSWindow(contentRect:host.frame,styleMask:[.borderless],backing:.buffered,defer:false)
        window.appearance = host.appearance; window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until:Date().addingTimeInterval(0.15))
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in:host.bounds) else { throw AppError.message("Could not render the \(name) preview.") }
        host.cacheDisplay(in:host.bounds,to:bitmap)
        guard let data = bitmap.representation(using:.png,properties:[:]) else { throw AppError.message("PNG encoding failed.") }
        try data.write(to:directory.appendingPathComponent(name + ".png"))
    }
    for (name,view,size) in OverlayPreviews.views(store:store,audio:audio) {
        store.state.preferences.appearance = "Day"
        let host = NSHostingView(rootView:view.frame(width:size.width,height:size.height).background(Palette.background))
        host.frame = NSRect(origin:.zero,size:size)
        let window = NSWindow(contentRect:host.frame,styleMask:[.borderless],backing:.buffered,defer:false); window.contentView = host
        host.layoutSubtreeIfNeeded(); RunLoop.main.run(until:Date().addingTimeInterval(0.15)); host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in:host.bounds) else { continue }
        host.cacheDisplay(in:host.bounds,to:bitmap)
        try bitmap.representation(using:.png,properties:[:])?.write(to:directory.appendingPathComponent(name + ".png"))
    }
    print("Rendered \(shots.count) SwiftUI views with isolated demo data.")
}

@MainActor private func selfTest(report: URL,fixture: URL) async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("Ralph-selftest-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:root) }
    let store = Store(root:root)
    store.locked = false
    func require(_ condition: Bool,_ message: String) throws { if !condition { throw AppError.message(message) } }
    store.addTask(title:"Self-test task",project:"Test project",priority:2,due:nil)
    let task = store.state.items[0]
    store.overlay(task.id) { $0.pinned = true; $0.note = "Private note" }
    store.search = "Test project"; try require(store.matching(task),"Search did not find the project")
    store.togglePersonal(task.id); try require(store.state.items[0].isClosed,"Task completion failed")
    store.togglePersonal(task.id); try require(!store.state.items[0].isClosed,"Task reopen failed")
    store.focus(task); try require(store.focusID == task.id && store.focusEnds != nil,"Focus did not start"); store.stopFocus()
    store.newMeeting(); let meetingID = store.state.meetings[0].id
    store.state.meetings[0].title = "Synthetic audio test"; store.state.meetings[0].notes = "A note survives restart."
    store.state.prompts[0].body += "\nTest customization."
    store.flush()
    let loaded = try store.repository.load()
    try require(loaded.overlays[task.id]?.note == "Private note","Private note was lost")
    try require(loaded.meetings[0].notes == "A note survives restart.","Meeting notes were lost")
    try require(loaded.prompts[0].body.contains("Test customization"),"Prompt edits were lost")
    let file = "synthetic." + fixture.pathExtension
    try FileManager.default.copyItem(at:fixture,to:store.repository.audioURL.appendingPathComponent(file))
    store.state.meetings[0].audioFile = file
    let mixed = root.appendingPathComponent("mixed.m4a")
    try await AudioMixer.mix(microphone:fixture,system:fixture,offset:0.5,output:mixed)
    let mixDuration = try await AVURLAsset(url:mixed).load(.duration)
    try require(CMTimeGetSeconds(mixDuration) > 1,"Synthetic mixing produced no audio")
    let audio = AudioController()
    await audio.transcribe(meetingID:meetingID,store:store)
    try require(audio.error == nil,audio.error ?? "Audio error")
    try require(store.state.meetings[0].transcript.localizedCaseInsensitiveContains("Friday"),"Transcription did not contain the expected speech")
    try require(store.state.meetings[0].segments?.isEmpty == false,"Timestamped transcript missing")
    store.lock(); store.newMeeting(); try require(store.state.meetings.count == 1,"Locked app created a meeting")
    store.locked = false
    let backup = root.appendingPathComponent("Backup")
    try store.repository.export(to:backup,state:store.state)
    try require(try StateRepository(root:backup).load() == store.state,"Backup did not round-trip")
    try "PASS: personal task create, complete and reopen; project search; pin and private note; focus start/stop; meeting persistence; edited prompt persistence; imported audio conversion and bundled offline transcription through AudioController; backup round-trip including audio; synthetic two-track AAC mixing; transcript timestamps; locked meeting creation blocked.\nNo microphone was recorded and no external writes were performed.\n".write(to:report,atomically:true,encoding:.utf8)
    print("App self-test passed.")
}


struct RootView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var audio: AudioController
    @State private var railHover = false
    @State private var hoverTask: Task<Void,Never>?
    static let fullWidth: CGFloat = 220, railWidth: CGFloat = 72, railBelow: CGFloat = 1180
    /// The sidebar's Ralph row and the page title share one header band, so they sit on the same line.
    static let headerHeight: CGFloat = 64
    var body: some View {
        GeometryReader { geometry in
            let rail = geometry.size.width < Self.railBelow
            let expanded = !rail || railHover
            ZStack(alignment:.topLeading) {
                HStack(spacing:0) {
                    Color.clear.frame(width:rail ? Self.railWidth:Self.fullWidth)
                    main
                }
                ScrollView { sidebar(expanded:expanded).frame(minHeight:geometry.size.height) }
                    .scrollIndicators(.hidden)
                    .frame(width:expanded ? Self.fullWidth:Self.railWidth).frame(maxHeight:.infinity)
                    .background(Palette.sidebar)
                    .overlay(alignment:.trailing) { Rectangle().fill(Palette.ink).frame(width:2) }
                    .background(Rectangle().fill(Palette.ink.opacity(rail && railHover ? 0.9:0)).offset(x:4))
                    .onHover { inside in
                        guard rail else { return }
                        hoverTask?.cancel()
                        hoverTask = Task { @MainActor in
                            try? await Task.sleep(nanoseconds:inside ? 220_000_000:80_000_000)
                            guard !Task.isCancelled else { return }
                            withAnimation(.easeOut(duration:0.14)) { railHover = inside }
                        }
                    }
            }.onChange(of:rail) { _,_ in railHover = false }
        }.background(Palette.background).foregroundStyle(Palette.text)
            .sheet(item:$store.selectedItem) { item in TaskDetail(itemID:item.id).environmentObject(store).preferredColorScheme(store.dusk ? .dark:.light) }
            .sheet(isPresented:$store.showingNewTask) { NewTaskView().environmentObject(store).preferredColorScheme(store.dusk ? .dark:.light) }
            .onChange(of:store.notice) { _, value in if value != nil { Task { try? await Task.sleep(nanoseconds:4_000_000_000); if store.notice == value { store.notice = nil } } } }
    }

    private var main: some View {
        VStack(spacing:0) {
            topbar
            Rectangle().fill(Palette.ink).frame(height:2)
            banners
            if store.route == .today { StaleStrip() }
            Group {
                switch store.route {
                case .today: TodayView()
                case .chat: ChatView(session:store.chat)
                case .stale: TicketReviewView()
                case .meetings: MeetingsView()
                case .prompts: PromptsView()
                case .words:
                    if let word = store.currentWord { WordsView(word:word).id(word.id) }
                    else { Color.clear.onAppear { store.newWord() } }
                case .settings: SettingsView()
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            footer
        }
    }

    @ViewBuilder private var banners: some View {
        if !store.errors.isEmpty {
            Banner(color:Palette.crust,icon:"exclamationmark.triangle.fill") {
                VStack(alignment:.leading,spacing:3) { ForEach(store.errors.keys.sorted(),id:\.self) { key in Text("\(key): \(store.errors[key] ?? "")").font(Type.body(size:11.5)).lineLimit(2) } }
            } actions: { Button("Settings") { store.route = .settings }.buttonStyle(GhostButton(color:Palette.crust)) }
        }
        if audio.recording {
            Banner(color:Palette.record,icon:"record.circle.fill") {
                Text("Recording · \(audio.elapsedLabel)").font(Type.body(size:12.5,weight:.bold,design:.monospaced))
            } actions: { Button("Stop & save") { audio.stopRecording(); store.flush() }.buttonStyle(PixelButton(color:Palette.recordFill,compact:true)) }
        }
        if store.meetingOffer && !audio.recording {
            Banner(color:Palette.slate,icon:"waveform") {
                Text("Meet or Discord is open. Capture this meeting?").font(Type.body(size:12.5,weight:.medium))
            } actions: {
                Button("Open meeting shelf") { store.newMeeting(); store.meetingOffer = false }.buttonStyle(QuietButton(compact:true))
                Button("Dismiss") { store.meetingOffer = false }.buttonStyle(GhostButton(color:Palette.secondary))
            }
        }
    }

    private func sidebar(expanded: Bool) -> some View {
        VStack(alignment:expanded ? .leading:.center,spacing:0) {
            HStack(spacing:10) {
                LiveRalph(mood:store.mood).frame(width:expanded ? 40:38,height:expanded ? 40:38).help(store.mood.accessibility)
                if expanded {
                    HStack(alignment:.firstTextBaseline,spacing:6) {
                        Text("RALPH").font(Type.pixel(13)).tracking(0.5)
                        Text("v\(Store.version)").font(Type.body(size:9.5,weight:.semibold)).foregroundStyle(Palette.secondary)
                    }
                }
            }.frame(height:Self.headerHeight).padding(.bottom,expanded ? 8:18).padding(.horizontal,expanded ? 18:0)
            if expanded {
                HStack(spacing:6) {
                    Image(systemName:store.state.preferences.isNight(at:store.now) ? "moon.stars.fill":"sun.max.fill").font(.system(size:10,weight:.bold))
                    Text(store.shiftLabel.uppercased()).lineLimit(1).minimumScaleFactor(0.8)
                }.font(Type.body(size:9.5,weight:.bold)).tracking(0.6).foregroundStyle(Palette.secondary).padding(.horizontal,20).padding(.bottom,18)
            }
            VStack(spacing:4) {
                ForEach(Route.allCases.filter { $0 != .settings }) { route in navItem(route,expanded:expanded) }
            }.padding(.horizontal,expanded ? 12:10)
            Spacer(minLength:16)
            if expanded {
                VStack(alignment:.leading,spacing:9) {
                    Text("SOURCES").smallLabel()
                    sourceRow("Linear",key:"Linear",color:Palette.slate)
                    sourceRow("GitHub",key:"GitHub",color:Palette.green)
                }.padding(.horizontal,20).padding(.bottom,14)
                Rectangle().fill(Palette.line).frame(height:1).padding(.horizontal,16)
            }
            VStack(spacing:4) {
                footerItem(expanded:expanded,title:"Lock desk",icon:"lock") { store.lock() }
                navItem(.settings,expanded:expanded)
            }.padding(.horizontal,expanded ? 12:10).padding(.vertical,12)
        }
    }
    private func navItem(_ route: Route,expanded: Bool) -> some View {
        let selected = store.route == route
        let icon = route == .today && store.state.preferences.isNight(at:store.now) ? "moon.stars" : route.icon
        return Button { store.route = route; store.search = "" } label: {
            HStack(spacing:11) {
                Image(systemName:icon).font(.system(size:13,weight:.semibold)).frame(width:20)
                    .overlay(alignment:.topTrailing) { if !expanded && route == .today && !store.reviewRequests.isEmpty { Rectangle().fill(Palette.crust).frame(width:6,height:6).offset(x:4,y:-3) } }
                if expanded {
                    Text(route.rawValue).font(Type.body(size:13,weight:selected ? .bold:.medium))
                    Spacer()
                    if route == .stale, case let count = store.staleTickets.count, count > 0 {
                        Text("\(count)").font(Type.code(11,weight:.bold)).foregroundStyle(Palette.crust)
                    }
                    if route == .today { Text("\(store.active.count)").font(Type.body(size:10.5,weight:.bold,design:.monospaced)).foregroundStyle(selected ? Palette.onToast.opacity(0.7):Palette.secondary) }
                }
            }.foregroundStyle(selected ? Palette.onToast:Palette.text.opacity(0.82))
                .padding(.horizontal,expanded ? 12:0).frame(maxWidth:.infinity,alignment:expanded ? .leading:.center).frame(height:38)
                .background(PixelRect(notch:2).fill(selected ? Palette.toast:.clear))
                .overlay(PixelRect(notch:2).strokeBorder(selected ? Palette.ink:.clear,lineWidth:1.5))
                .background(PixelRect(notch:2).fill(selected ? Palette.ink:.clear).offset(x:2,y:2))
                .contentShape(Rectangle())
        }.buttonStyle(NavHover()).help(route.rawValue).accessibilityLabel(route.rawValue)
    }
    private func footerItem(expanded: Bool,title: String,icon: String,action: @escaping () -> Void) -> some View {
        Button(action:action) {
            HStack(spacing:11) { Image(systemName:icon).font(.system(size:12,weight:.semibold)).frame(width:20); if expanded { Text(title).font(Type.body(size:12.5,weight:.medium)); Spacer() } }
                .foregroundStyle(Palette.secondary).padding(.horizontal,expanded ? 12:0).frame(maxWidth:.infinity,alignment:expanded ? .leading:.center).frame(height:34).contentShape(Rectangle())
        }.buttonStyle(NavHover()).help(title)
    }
    private func sourceRow(_ name: String,key: String,color: Color) -> some View {
        HStack(spacing:8) {
            Rectangle().fill(color).frame(width:7,height:7)
            Text(name).font(Type.body(size:11.5,weight:.medium))
            Spacer()
            // A day-old stamp isn't "OK": refreshes run every few minutes, so it means reads have stopped.
            let status = store.errors[key] != nil ? "CHECK" : store.state.sync[key].map { store.now.timeIntervalSince($0.date) > 86_400 ? "OLD":"OK" } ?? "SET UP"
            Text(status).font(Type.body(size:9,weight:.bold)).tracking(0.5).foregroundStyle(status == "CHECK" || status == "OLD" ? Palette.crust:Palette.secondary)
        }.help(store.state.sync[key].map { "\($0.label) · \($0.count) items · \($0.date.formatted(date:.abbreviated,time:.shortened))" } ?? "Not connected yet")
    }
    private var topbar: some View {
        HStack(spacing:14) {
            Text(store.route.rawValue).font(Type.pixel(11))
            if store.route == .words {
                Picker("Word level",selection:Binding(get:{ store.wordDeck.level },set:{ store.newWord(level:$0) })) {
                    ForEach(WordDeck.Level.allCases,id:\.self) { level in Text(level.rawValue).tag(level) }
                }.pickerStyle(.segmented).labelsHidden().frame(width:200).help("Choose the level for new suggestions")
            } else { syncStatus }
            Spacer(minLength:12)
            if let prompt = store.route.searchPrompt { SearchField(text:$store.search,placeholder:prompt).frame(maxWidth:260) }
            if store.route == .words {
                Button { store.newWord() } label: { Label("New word",systemImage:"arrow.clockwise") }
                    .buttonStyle(PixelButton(compact:true)).help("Refresh the suggestion (⌘R)")
            } else {
                Button { Task { await store.refreshAll() } } label: { Label(store.syncing ? "Syncing…":"Refresh",systemImage:"arrow.clockwise") }
                    .buttonStyle(QuietButton(compact:true)).disabled(store.syncing || store.demo).help("Refresh connected sources (⌘R)")
            }
            Text(store.now,format:.dateTime.hour().minute()).font(Type.body(size:12,weight:.bold,design:.monospaced)).foregroundStyle(Palette.secondary)
                .help(store.now.formatted(date:.complete,time:.omitted))
        }.padding(.leading,26).padding(.trailing,22).frame(height:Self.headerHeight)
    }
    @ViewBuilder private var syncStatus: some View {
        if let latest = ["Linear","GitHub"].compactMap({ store.state.sync[$0]?.date }).max() {
            Text(store.demo ? "Demo data" : "Synced \(latest.formatted(date:.omitted,time:.shortened))").font(Type.body(size:11,weight:.medium)).foregroundStyle(Palette.secondary)
        }
    }
    private var footer: some View {
        HStack(spacing:8) {
            Rectangle().fill(store.readOnly ? Palette.crust:Palette.green).frame(width:6,height:6)
            Text(store.notice ?? (store.demo ? "Demo data · isolated from your real workspace" : store.savedAt == nil ? "Local workspace · ready" : "Saved on this Mac")).lineLimit(1)
            Spacer()
            Text("⌘F search   ⌘T task   ⌘N meeting   ⌘R refresh")
        }.font(Type.body(size:10,weight:.semibold)).foregroundStyle(Palette.secondary).padding(.horizontal,26).padding(.vertical,9)
            .background(Palette.sidebar).overlay(alignment:.top) { Rectangle().fill(Palette.line).frame(height:1) }
    }
}

private struct NavHover: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { NavBody(configuration:configuration) }
    struct NavBody: View {
        let configuration: ButtonStyle.Configuration
        @State private var hovering = false
        var body: some View {
            configuration.label.background(PixelRect(notch:2).fill(hovering ? Palette.raised.opacity(0.7):.clear)).opacity(configuration.isPressed ? 0.8:1).onHover { hovering = $0 }
        }
    }
}

/// Full-width notice strip under the top bar.
struct Banner<Content: View,Actions: View>: View {
    var color: Color
    var icon: String
    @ViewBuilder var content: Content
    @ViewBuilder var actions: Actions
    var body: some View {
        HStack(alignment:.center,spacing:12) {
            Image(systemName:icon).font(.system(size:13,weight:.bold)).foregroundStyle(color)
            content.foregroundStyle(Palette.text)
            Spacer(minLength:8)
            actions
        }.padding(.horizontal,24).padding(.vertical,9).background(color.opacity(0.12))
            .overlay(alignment:.bottom) { Rectangle().fill(color.opacity(0.5)).frame(height:1.5) }
    }
}

@MainActor final class RalphDelegate: NSObject, NSApplicationDelegate {
    weak var audio: AudioController?
    weak var store: Store?
    /// The Dock keeps a cached icon for an app replaced at the same path (and ad-hoc builds
    /// replace it every update), so it can go on showing an old one. Setting the bundled icon
    /// here makes the running app's Dock tile always match it.
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let url = Bundle.main.url(forResource:"AppIcon",withExtension:"icns"), let icon = NSImage(contentsOf:url) { NSApp.applicationIconImage = icon }
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let audio, audio.recording || audio.finalizing else { audio?.cancelTranscription(); store?.flush(); return .terminateNow }
        Task { await audio.stopAndWait(); store?.flush(); sender.reply(toApplicationShouldTerminate:true) }
        return .terminateLater
    }
}
