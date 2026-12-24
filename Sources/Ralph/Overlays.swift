import SwiftUI
import AppKit
import Carbon.HIToolbox
import Combine
import RalphCore

// MARK: Global shortcuts

/// System-wide shortcuts through the Carbon hot-key API, which needs no Accessibility access
/// and reports both press and release (so a key can be held to talk).
@MainActor final class GlobalHotkeys {
    static let shared = GlobalHotkeys()
    static let quickBar: UInt32 = 1, meeting: UInt32 = 2
    /// ⌥Space: tap for the quick bar, hold to dictate.
    static let quickBarChoices: [(label: String, value: String)] = [("⌥ Space","⌥Space"),("⌃⌥ Space","⌃⌥Space"),("⌥⌘ Space","⌥⌘Space"),("Off","Off")]
    /// Meeting notes: start or stop a recording in one press. Three modifiers, so other apps
    /// almost never use them.
    static let meetingChoices: [(label: String, value: String)] = [("⌃⌥⌘ M","⌃⌥⌘M"),("⌃⌥⌘ R","⌃⌥⌘R"),("Off","Off")]
    private static let combos: [String:(key: Int, modifiers: Int)] = [
        "⌥Space": (kVK_Space, optionKey), "⌃⌥Space": (kVK_Space, controlKey | optionKey), "⌥⌘Space": (kVK_Space, optionKey | cmdKey),
        "⌃⌥⌘M": (kVK_ANSI_M, controlKey | optionKey | cmdKey), "⌃⌥⌘R": (kVK_ANSI_R, controlKey | optionKey | cmdKey)
    ]
    struct Action { var press: () -> Void; var release: () -> Void = {} }
    private var actions: [UInt32:Action] = [:]
    private var current: [UInt32:String] = [:]
    private var references: [UInt32:EventHotKeyRef] = [:]
    private(set) var problems: [UInt32:String] = [:]
    private var handler: EventHandlerRef?

    func bind(_ id: UInt32,_ action: Action) { actions[id] = action }
    func set(_ id: UInt32,to choice: String) {
        guard current[id] != choice else { return }
        current[id] = choice; problems[id] = nil
        if let reference = references.removeValue(forKey:id) { UnregisterEventHotKey(reference) }
        guard let combo = Self.combos[choice] else { return }
        installHandler()
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(combo.key),UInt32(combo.modifiers),EventHotKeyID(signature:0x524C5048,id:id),GetApplicationEventTarget(),0,&reference)
        if status == noErr, let reference { references[id] = reference }
        else { problems[id] = "macOS wouldn't give Ralph \(choice); another app probably uses it. Pick another one." }
    }
    fileprivate func fire(_ id: UInt32,pressed: Bool) {
        guard let action = actions[id] else { return }
        pressed ? action.press() : action.release()
    }
    private func installHandler() {
        guard handler == nil else { return }
        var kinds = [EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetApplicationEventTarget(),{ _,event,_ in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),nil,MemoryLayout<EventHotKeyID>.size,nil,&key)
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed), id = key.id
            DispatchQueue.main.async { MainActor.assumeIsolated { GlobalHotkeys.shared.fire(id,pressed:pressed) } }
            return noErr
        },2,&kinds,nil,&handler)
    }
}

// MARK: Recording pill

/// A small pill that floats above every app and full-screen window while Ralph records, then
/// shows the transcription finishing. It's hidden from screen sharing.
@MainActor final class RecordingPill: ObservableObject {
    enum Phase: Equatable { case hidden, recording, finishing, ready(String), failed, listening(Bool), writing, message(String) }
    static let shared = RecordingPill()
    @Published private(set) var phase = Phase.hidden
    init(phase: Phase = .hidden,audio: AudioController? = nil) { self.phase = phase; self.audio = audio }
    private var panel: NSPanel?
    private var watchers = Set<AnyCancellable>()
    private var hideTask: Task<Void,Never>?
    private weak var store: Store?
    private(set) weak var audio: AudioController?

    private(set) weak var dictation: Dictation?
    func attach(audio: AudioController,store: Store,dictation: Dictation) {
        self.audio = audio; self.store = store; self.dictation = dictation
        audio.objectWillChange.sink { [weak self] _ in DispatchQueue.main.async { self?.update() } }.store(in:&watchers)
        dictation.objectWillChange.sink { [weak self] _ in DispatchQueue.main.async { self?.update() } }.store(in:&watchers)
    }
    /// A short note in the pill (dictation results and problems).
    func flash(_ text: String) {
        hideTask?.cancel(); phase = .message(text); show()
        hideTask = Task { try? await Task.sleep(for:.seconds(4)); guard !Task.isCancelled else { return }; phase = .hidden; panel?.orderOut(nil); update() }
    }
    private func update() {
        guard let audio else { return }
        let next: Phase
        if case .listening(let handsFree) = dictation?.state { next = .listening(handsFree) }
        else if dictation?.state == .writing { next = .writing }
        else if case .message = phase { return } // a note stays for its few seconds
        else if audio.recording { next = .recording }
        else if audio.finalizing || audio.transcribing { next = .finishing }
        else if phase == .recording || phase == .finishing { next = audio.error == nil ? .ready(audio.finished ?? "") : .failed }
        else if phase == .writing || phase == .listening(true) || phase == .listening(false) { next = .hidden }
        else { return }
        guard next != phase else { return }
        phase = next
        hideTask?.cancel()
        switch phase {
        case .hidden: panel?.orderOut(nil)
        case .ready, .failed:
            show()
            hideTask = Task { try? await Task.sleep(for:.seconds(phase == .failed ? 8 : 5)); guard !Task.isCancelled else { return }; phase = .hidden; panel?.orderOut(nil) }
        default: show()
        }
    }
    func openMeeting() {
        guard let store else { return }
        if case .ready(let id) = phase, !id.isEmpty { store.selectedMeeting = id }
        store.route = .meetings
        NSApplication.shared.activate(ignoringOtherApps:true); NSApplication.shared.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
        phase = .hidden; panel?.orderOut(nil)
    }
    private func show() {
        if panel == nil {
            let panel = NSPanel(contentRect:NSRect(x:0,y:0,width:340,height:44),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            panel.isFloatingPanel = true; panel.level = .statusBar; panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary,.ignoresCycle]
            panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
            panel.isMovableByWindowBackground = true
            panel.sharingType = .none // never shows up in a screen share
            panel.contentView = NSHostingView(rootView:PillView(pill:self))
            self.panel = panel
            if let screen = NSScreen.main {
                let frame = screen.visibleFrame
                panel.setFrameOrigin(NSPoint(x:frame.midX - 170,y:frame.maxY - 56))
            }
        }
        panel?.appearance = NSAppearance(named:store?.dusk == true ? .darkAqua : .aqua)
        panel?.orderFrontRegardless()
    }
}

private struct PillView: View {
    @ObservedObject var pill: RecordingPill
    @State private var pulse = false
    var body: some View {
        HStack(spacing:10) {
            switch pill.phase {
            case .recording:
                Circle().fill(Palette.record).frame(width:10,height:10).opacity(pulse ? 0.35 : 1)
                    .animation(.easeInOut(duration:0.9).repeatForever(autoreverses:true),value:pulse).onAppear { pulse = true }
                Text("REC").font(Type.body(size:11,weight:.heavy)).tracking(0.8).foregroundStyle(Palette.record)
                if let audio = pill.audio { Elapsed(audio:audio) }
                Spacer(minLength:4)
                Button { pill.audio?.stopRecording() } label: { Label("Stop",systemImage:"stop.fill").font(Type.body(size:11.5,weight:.bold)) }
                    .buttonStyle(PixelButton(color:Palette.recordFill,textColor:.white)).help("Stop and transcribe")
            case .finishing:
                ProgressView().controlSize(.small)
                Text("Finishing transcript…").font(Type.body(size:12.5,weight:.semibold)).foregroundStyle(Palette.text)
                Spacer(minLength:0)
            case .ready:
                Image(systemName:"checkmark.circle.fill").foregroundStyle(Palette.green)
                Text("Transcript ready").font(Type.body(size:12.5,weight:.semibold)).foregroundStyle(Palette.text)
                Spacer(minLength:4)
                Button("Open") { pill.openMeeting() }.buttonStyle(QuietButton(compact:true))
            case .failed:
                Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(Palette.crust)
                Text("Recording kept · check Ralph").font(Type.body(size:12.5,weight:.semibold)).foregroundStyle(Palette.text)
                Spacer(minLength:4)
                Button("Open") { pill.openMeeting() }.buttonStyle(QuietButton(compact:true))
            case .listening(let handsFree):
                Image(systemName:"mic.fill").foregroundStyle(Palette.green).opacity(pulse ? 0.45 : 1)
                    .animation(.easeInOut(duration:0.7).repeatForever(autoreverses:true),value:pulse).onAppear { pulse = true }
                Text(handsFree ? "Listening · tap the shortcut to finish" : "Listening · let go to type it").font(Type.body(size:12.5,weight:.semibold)).foregroundStyle(Palette.text).lineLimit(1)
                Spacer(minLength:4)
                if handsFree { Button("Done") { pill.dictation?.finish() }.buttonStyle(QuietButton(compact:true)) }
            case .writing:
                ProgressView().controlSize(.small)
                Text("Typing it out…").font(Type.body(size:12.5,weight:.semibold)).foregroundStyle(Palette.text)
                Spacer(minLength:0)
            case .message(let text):
                Image(systemName:"info.circle.fill").foregroundStyle(Palette.ochre)
                Text(text).font(Type.body(size:11.5,weight:.semibold)).foregroundStyle(Palette.text).lineLimit(2).fixedSize(horizontal:false,vertical:true)
                Spacer(minLength:0)
            case .hidden: EmptyView()
            }
        }.padding(.leading,14).padding(.trailing,6).frame(width:336,height:40)
            .background(Capsule().fill(Palette.panel)).overlay(Capsule().strokeBorder(Palette.ink,lineWidth:2))
            .padding(2)
    }
}
/// Only the timer re-renders every second, not the whole pill.
private struct Elapsed: View {
    @ObservedObject var audio: AudioController
    var body: some View { Text(audio.elapsedLabel).font(Type.code(13,weight:.semibold)).foregroundStyle(Palette.text).monospacedDigit() }
}

// MARK: Quick bar

/// ⌥Space from any app: Enter starts (or stops) a recording, or type to find a prompt and
/// Enter pastes it where you were typing. The app you were in stays in front.
@MainActor final class QuickBar: ObservableObject {
    enum Row: Identifiable, Equatable {
        case record, stop, dictate, askChatGPT, prompt(PromptCard)
        var id: String { switch self { case .record: return "record"; case .stop: return "stop"; case .dictate: return "dictate"; case .askChatGPT: return "ask-chatgpt"; case .prompt(let card): return card.id } }
    }
    static let shared = QuickBar()
    @Published var query = "" { didSet { selection = 0 } }
    @Published var selection = 0
    private(set) weak var store: Store?
    private(set) weak var audio: AudioController?
    private var panel: QuickBarPanel?

    func attach(store: Store,audio: AudioController,dictation: Dictation) {
        self.store = store; self.audio = audio; self.dictation = dictation
        // Tap: the quick bar. Hold: dictate, like Handy's push-to-talk.
        GlobalHotkeys.shared.bind(GlobalHotkeys.quickBar,.init(press:{ dictation.keyDown(hold:store.state.preferences.holdToDictate) { [weak self] in self?.toggle() } },
                                                              release:{ dictation.keyUp() }))
        GlobalHotkeys.shared.bind(GlobalHotkeys.meeting,.init(press:{ [weak self] in self?.toggleMeeting() }))
    }
    private(set) weak var dictation: Dictation?
    /// The meeting-notes key: one press starts a new recording, the next stops it.
    func toggleMeeting() {
        guard let store, let audio, !store.demo else { return }
        if audio.recording { audio.stopRecording(); return }
        guard !audio.starting, !audio.finalizing else { NSSound.beep(); return }
        startRecording()
    }
    private func startRecording() {
        guard let store, let audio else { return }
        let id = store.newRecordingMeeting()
        Task { @MainActor in
            await audio.startRecording(meetingID:id,store:store,allowWhileLocked:true)
            if !audio.recording {
                // Usually a missing permission; show where it went wrong.
                store.selectedMeeting = id; store.route = .meetings
                NSApplication.shared.activate(ignoringOtherApps:true)
            }
        }
    }
    fileprivate func setPreview(store: Store,audio: AudioController) { self.store = store; self.audio = audio }
    var rows: [Row] {
        guard let store else { return [] }
        let text = query.trimmingCharacters(in:.whitespaces)
        let recording = audio?.recording == true
        var rows: [Row] = []
        if text.isEmpty || (recording ? "stop recording" : "start record call meeting notes").localizedCaseInsensitiveContains(text) { rows.append(recording ? .stop : .record) }
        if text.isEmpty || "dictate dictation voice type speak".localizedCaseInsensitiveContains(text) { rows.append(.dictate) }
        if store.canAsk, !store.askingChatGPT, text.isEmpty || "ask chatgpt codex take next judge what now".localizedCaseInsensitiveContains(text) { rows.append(.askChatGPT) }
        rows += store.state.prompts.filter { card in
            text.isEmpty || "\(card.title) \(card.subtitle) \(card.shortcut ?? "")".localizedCaseInsensitiveContains(text)
        }.map(Row.prompt)
        return rows
    }
    var canPaste: Bool { AXIsProcessTrusted() }

    func toggle() { if panel?.isVisible == true { close() } else { open() } }
    func open() {
        guard let store, !store.demo else { return }
        query = ""; selection = 0
        if panel == nil {
            let panel = QuickBarPanel(contentRect:NSRect(x:0,y:0,width:560,height:420),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            panel.isFloatingPanel = true; panel.level = .floating; panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.transient,.ignoresCycle]
            panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
            panel.onResign = { [weak self] in self?.close() }
            panel.contentView = NSHostingView(rootView:QuickBarView(bar:self).environmentObject(store))
            self.panel = panel
        }
        guard let panel else { return }
        panel.appearance = NSAppearance(named:store.dusk ? .darkAqua : .aqua)
        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x:frame.midX - 280,y:frame.minY + frame.height * 0.62 - 210))
        }
        panel.makeKeyAndOrderFront(nil)
    }
    func close() { panel?.orderOut(nil) }
    func move(_ step: Int) { let count = rows.count; guard count > 0 else { return }; selection = (selection + step + count) % count }
    func choose(_ index: Int? = nil) {
        let rows = rows
        guard let store, let audio, rows.indices.contains(index ?? selection) else { return }
        let row = rows[index ?? selection]
        close()
        switch row {
        case .stop: audio.stopRecording()
        case .record: startRecording()
        case .dictate: dictation?.startHandsFree()
        case .askChatGPT: store.askChatGPTForTake(announce:true); if store.askingChatGPT { RecordingPill.shared.flash("Asking ChatGPT… the take lands on Today") }
        case .prompt(let card):
            let text = PromptShortcuts.expansion(card.composedBody,transcript:store.latestTranscript)
            if canPaste { store.shortcuts.paste(text,title:card.title) }
            else {
                // Without Accessibility, Ralph can't press ⌘V for you; say so instead of a silent copy.
                store.copy(text,message:"Prompt copied"); NSSound(named:"Pop")?.play()
                RecordingPill.shared.flash("Copied. Press ⌘V. Turn Ralph on in Accessibility to paste on click.")
                if !askedForAccess { askedForAccess = true; store.shortcuts.requestAccess() }
            }
        }
    }
    private var askedForAccess = false
    func openAccessibility() { close(); store?.shortcuts.openAccessibilitySettings() }
}

final class QuickBarPanel: NSPanel {
    var onResign: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func resignKey() { super.resignKey(); onResign?() }
    override func cancelOperation(_ sender: Any?) { onResign?() }
}

private struct QuickBarView: View {
    @ObservedObject var bar: QuickBar
    @EnvironmentObject var store: Store
    var body: some View {
        let rows = bar.rows
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:10) {
                Image(systemName:"magnifyingglass").foregroundStyle(Palette.secondary)
                QuickBarField(text:$bar.query,onMove:bar.move,onSubmit:{ bar.choose() },onCancel:bar.close)
            }.padding(.horizontal,16).frame(height:50)
            Rectangle().fill(Palette.ink).frame(height:2)
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(spacing:4) {
                        ForEach(Array(rows.enumerated()),id:\.element.id) { index,row in
                            QuickBarRow(row:row,selected:index == bar.selection).id(row.id)
                                .onTapGesture { bar.choose(index) }
                        }
                        if rows.isEmpty { Text("No prompt matches “\(bar.query)”.").font(Type.body(size:12.5)).foregroundStyle(Palette.secondary).padding(20) }
                    }.padding(8)
                }.onChange(of:bar.selection) { _,value in if rows.indices.contains(value) { scroller.scrollTo(rows[value].id) } }
            }.frame(maxHeight:320)
            Rectangle().fill(Palette.line).frame(height:1.5)
            HStack(spacing:14) {
                hint("↩","choose"); hint("↑↓","move"); hint("esc","close")
                Spacer()
                if bar.canPaste { Text("Prompts paste where you were typing").font(Type.body(size:10.5)).foregroundStyle(Palette.secondary) }
                else {
                    Button { bar.openAccessibility() } label: { Text("Only copies now · Turn on Accessibility to paste").font(Type.body(size:10.5,weight:.semibold)) }
                        .buttonStyle(.plain).foregroundStyle(Palette.record).help("Opens System Settings → Privacy & Security → Accessibility")
                }
            }.padding(.horizontal,14).frame(height:30)
        }.frame(width:552).background(PixelRect(notch:4).fill(Palette.panel))
            .overlay(PixelRect(notch:4).strokeBorder(Palette.ink,lineWidth:2))
            .background(PixelRect(notch:4).fill(Palette.ink).offset(x:4,y:4))
            .padding(4).frame(width:560,height:420,alignment:.top)
    }
    private func hint(_ key: String,_ label: String) -> some View {
        HStack(spacing:4) { Text(key).font(Type.code(10,weight:.bold)); Text(label).font(Type.body(size:10.5)) }.foregroundStyle(Palette.secondary)
    }
}

private struct QuickBarRow: View {
    var row: QuickBar.Row; var selected: Bool
    var body: some View {
        HStack(spacing:12) {
            icon.frame(width:24)
            VStack(alignment:.leading,spacing:2) {
                Text(title).font(Type.body(size:13.5,weight:.bold)).lineLimit(1)
                Text(subtitle).font(Type.body(size:11.5)).opacity(0.75).lineLimit(1)
            }
            Spacer(minLength:8)
            if case .prompt(let card) = row, let shortcut = card.shortcut, !shortcut.isEmpty { Text(shortcut).font(Type.code(11,weight:.semibold)).opacity(0.8) }
        }.foregroundStyle(selected ? Palette.onToast : Palette.text).padding(.horizontal,12).padding(.vertical,8)
            .background(PixelRect(notch:2).fill(selected ? Palette.toast : Color.clear))
            .overlay(PixelRect(notch:2).strokeBorder(selected ? Palette.ink : Color.clear,lineWidth:1.5))
            .contentShape(Rectangle())
    }
    @ViewBuilder private var icon: some View {
        switch row {
        case .record: Image(systemName:"record.circle").foregroundStyle(Palette.record).font(.system(size:16,weight:.semibold))
        case .stop: Image(systemName:"stop.circle.fill").foregroundStyle(Palette.record).font(.system(size:16,weight:.semibold))
        case .dictate: Image(systemName:"mic.fill").foregroundStyle(selected ? Palette.onToast : Palette.green).font(.system(size:15,weight:.semibold))
        case .askChatGPT: Image(systemName:"sparkles").foregroundStyle(selected ? Palette.onToast : Palette.plum).font(.system(size:15,weight:.semibold))
        case .prompt(let card): Image(systemName:card.symbol).foregroundStyle(selected ? Palette.onToast : Palette.ochre).font(.system(size:14,weight:.semibold))
        }
    }
    private var title: String {
        switch row { case .record: return "Record a call"; case .stop: return "Stop recording"; case .dictate: return "Dictate hands-free"; case .askChatGPT: return "Ask ChatGPT what's next"; case .prompt(let card): return card.title }
    }
    private var subtitle: String {
        switch row {
        case .record: return "Your mic and the meeting audio, each line labelled by who spoke"
        case .stop: return "The transcript is ready a moment later"
        case .dictate: return "Talk, then tap the shortcut again to type it here. Or just hold the shortcut while you talk"
        case .askChatGPT: return "A fresh take on Today: what to pick up next and the order of everything in progress"
        case .prompt(let card): return card.subtitle
        }
    }
}

/// Search field that hands ↑ ↓ ↩ and esc to the quick bar.
private struct QuickBarField: NSViewRepresentable {
    @Binding var text: String
    var onMove: (Int) -> Void; var onSubmit: () -> Void; var onCancel: () -> Void
    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false; field.drawsBackground = false; field.focusRingType = .none
        field.font = NSFont(name:"PlusJakartaSans-Medium",size:17) ?? .systemFont(ofSize:17)
        field.placeholderString = "Record a call, or find a prompt…"
        field.delegate = context.coordinator
        DispatchQueue.main.async { field.window?.makeFirstResponder(field) }
        return field
    }
    func updateNSView(_ field: NSTextField,context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
        if field.window?.firstResponder !== field.currentEditor() { DispatchQueue.main.async { field.window?.makeFirstResponder(field) } }
    }
    func makeCoordinator() -> Coordinator { Coordinator(parent:self) }
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: QuickBarField
        init(parent: QuickBarField) { self.parent = parent }
        func controlTextDidChange(_ notification: Notification) { if let field = notification.object as? NSTextField { parent.text = field.stringValue } }
        func control(_ control: NSControl,textView: NSTextView,doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.moveUp(_:)): parent.onMove(-1); return true
            case #selector(NSResponder.moveDown(_:)): parent.onMove(1); return true
            case #selector(NSResponder.insertNewline(_:)): parent.onSubmit(); return true
            case #selector(NSResponder.cancelOperation(_:)): parent.onCancel(); return true
            default: return false
            }
        }
    }
}

/// Off-screen renders of the pill and the quick bar for --render-previews.
@MainActor enum OverlayPreviews {
    static func views(store: Store,audio: AudioController) -> [(String,AnyView,CGSize)] {
        let bar = QuickBar(); bar.attachForPreview(store:store,audio:audio)
        return [("pill-recording",AnyView(PillView(pill:RecordingPill(phase:.recording,audio:audio)).padding(10)),CGSize(width:360,height:64)),
                ("pill-ready",AnyView(PillView(pill:RecordingPill(phase:.ready("x"),audio:audio)).padding(10)),CGSize(width:360,height:64)),
                ("pill-dictating",AnyView(PillView(pill:RecordingPill(phase:.listening(false),audio:audio)).padding(10)),CGSize(width:360,height:64)),
                ("quick-bar",AnyView(QuickBarView(bar:bar).environmentObject(store)),CGSize(width:560,height:420))]
    }
}
extension QuickBar {
    func attachForPreview(store: Store,audio: AudioController) { setPreview(store:store,audio:audio) }
}
