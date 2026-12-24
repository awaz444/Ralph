import AppKit
import ApplicationServices
import RalphCore

/// Watches typing in other apps for prompt shortcuts and swaps a finished shortcut for its prompt.
/// It only listens: keys reach the app you're typing in as usual. A match is erased with
/// backspaces and the prompt is pasted, then your clipboard is put back.
/// Password fields turn on macOS secure input, which hides their keys from Ralph entirely.
@MainActor final class TypedShortcuts: ObservableObject {
    enum Status: Equatable { case off, needsAccess, ready }
    @Published private(set) var status = Status.off
    @Published private(set) var lastExpanded: String?
    /// The newest meeting transcript, for prompts that say {{transcript}}.
    var latestTranscript: @MainActor () -> String? = { nil }
    private var enabled = false
    private var cards: [String:PromptCard] = [:]
    private var matcher = ShortcutMatcher()
    /// Watches key presses and clicks in other apps through a pass-through tap. AppKit's global
    /// monitors did this before, but they stop Ralph's own windows receiving key presses (the
    /// PIN boxes took no typing) and removing them doesn't undo it.
    private lazy var keyTap = KeyTap { [weak self] event in
        nonisolated(unsafe) let event = event
        DispatchQueue.main.async { MainActor.assumeIsolated { self?.tapped(event) } }
    }
    private var activation: NSObjectProtocol?
    private var accessTimer: Timer?
    private var busy = false
    /// Marks the keys Ralph posts, so the watcher doesn't read its own backspaces.
    private static let marker: Int64 = 0x52414C50 // "RALP"

    func configure(enabled: Bool, prompts: [PromptCard]) {
        cards = PromptShortcuts.active(prompts)
        matcher.triggers = Set(cards.keys)
        guard enabled != self.enabled else { return }
        self.enabled = enabled
        refresh()
    }

    /// Shows the macOS Accessibility prompt (macOS shows it once per build); the watcher starts
    /// as soon as access is granted.
    func requestAccess() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        refresh()
    }
    func openAccessibilitySettings() {
        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    private func refresh() {
        guard enabled else { stop(); status = .off; return }
        guard AXIsProcessTrusted() else {
            stop(); status = .needsAccess
            // macOS doesn't announce the grant, so look again every couple of seconds.
            if accessTimer == nil {
                accessTimer = Timer.scheduledTimer(withTimeInterval:2,repeats:true) { [weak self] _ in
                    Task { @MainActor in guard let self, AXIsProcessTrusted() else { return }; self.refresh() }
                }
            }
            return
        }
        accessTimer?.invalidate(); accessTimer = nil
        if !keyTap.running { start() }
        status = keyTap.running ? .ready : .needsAccess
    }

    private func start() {
        guard keyTap.start(), activation == nil else { return }
        activation = NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didActivateApplicationNotification,object:nil,queue:.main) { [weak self] _ in
            MainActor.assumeIsolated { self?.matcher.reset() }
        }
    }
    private func stop() {
        keyTap.stop()
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
        activation = nil; matcher.reset()
        if !enabled { accessTimer?.invalidate(); accessTimer = nil }
    }

    /// Key presses and clicks from the tap. Ralph's own windows get their keys directly, so
    /// anything typed while one of them has focus is skipped.
    private func tapped(_ event: CGEvent) {
        guard enabled, NSApp?.keyWindow == nil else { return }
        if event.type == .keyDown { if let key = NSEvent(cgEvent:event) { handle(key) } } else { matcher.reset() }
    }

    private func handle(_ event: NSEvent) {
        guard !busy, event.cgEvent?.getIntegerValueField(.eventSourceUserData) != Self.marker else { return }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) || flags.contains(.control) { matcher.reset(); return }
        switch Int(event.keyCode) {
        case 51: if flags.contains(.option) { matcher.reset() } else { matcher.backspace() }; return // delete
        case 36, 76, 48, 53, 117, 115, 119, 116, 121, 123, 124, 125, 126: matcher.reset(); return // return, tab, esc, arrows, paging
        default: break
        }
        guard let characters = event.characters, !characters.isEmpty else { return }
        // Function keys and control characters move or edit text in ways Ralph can't follow.
        guard characters.unicodeScalars.allSatisfy({ $0.value >= 0x20 && !(0xF700...0xF8FF).contains($0.value) }) else { matcher.reset(); return }
        guard let trigger = matcher.type(characters), let card = cards[trigger] else { return }
        expand(PromptShortcuts.expansion(card.composedBody,transcript:latestTranscript()),erasing:trigger.count,title:card.title)
    }

    /// Pastes text into whatever app is in front (used by the quick bar).
    func paste(_ text: String,title: String) { guard !busy else { return }; expand(text,erasing:0,title:title,delay:120) }

    private func expand(_ text: String,erasing count: Int,title: String,delay: Int = 40) {
        busy = true
        let pasteboard = NSPasteboard.general
        let saved = Self.snapshot(pasteboard)
        pasteboard.clearContents()
        pasteboard.setString(text,forType:.string)
        // Clipboard managers skip transient items, so the prompt doesn't fill their history.
        pasteboard.setData(Data(),forType:NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        pasteboard.setData(Data(),forType:NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType"))
        let ours = pasteboard.changeCount
        Task { @MainActor in
            try? await Task.sleep(for:.milliseconds(delay)) // let the last key (or the closing quick bar) settle first
            for _ in 0..<count { Self.post(key:51); try? await Task.sleep(for:.milliseconds(6)) }
            try? await Task.sleep(for:.milliseconds(30))
            Self.post(key:9,command:true) // ⌘V
            // Give the app time to read the clipboard before your own copy goes back.
            try? await Task.sleep(for:.milliseconds(900))
            if pasteboard.changeCount == ours { Self.restore(saved,to:pasteboard) }
            matcher.reset(); busy = false; lastExpanded = title
        }
    }

    private static func post(key: CGKeyCode,command: Bool = false) {
        let source = CGEventSource(stateID:.combinedSessionState)
        for down in [true,false] {
            guard let event = CGEvent(keyboardEventSource:source,virtualKey:key,keyDown:down) else { continue }
            // Set the flags outright so a still-held Shift or Option doesn't change the key.
            event.flags = command ? CGEventFlags(rawValue:CGEventFlags.maskCommand.rawValue | 0x08) : []
            event.setIntegerValueField(.eventSourceUserData,value:marker)
            event.post(tap:.cgSessionEventTap)
        }
    }
    private static func snapshot(_ pasteboard: NSPasteboard) -> [[NSPasteboard.PasteboardType:Data]] {
        (pasteboard.pasteboardItems ?? []).map { item in
            var values: [NSPasteboard.PasteboardType:Data] = [:]
            for type in item.types { if let data = item.data(forType:type) { values[type] = data } }
            return values
        }
    }
    private static func restore(_ saved: [[NSPasteboard.PasteboardType:Data]],to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        guard !saved.isEmpty else { return }
        pasteboard.writeObjects(saved.map { values in
            let item = NSPasteboardItem(); for (type,data) in values { item.setData(data,forType:type) }; return item
        })
    }
}
