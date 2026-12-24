import SwiftUI
import AppKit
import Carbon.HIToolbox
import RalphCore

/// Four boxes for a PIN, like one-time-code screens. An invisible AppKit view underneath takes
/// focus and keys itself, so typing never depends on a SwiftUI text field getting focus.
/// `active` says whether the row should hold keyboard focus; clicking the row sets it.
struct PinBoxes: View {
    @Binding var entry: PinEntry
    @Binding var active: Bool
    var compact = false
    var onComplete: (String) -> Void = { _ in }
    @State private var hovering = false
    @State private var focusRequest = 0
    var body: some View {
        HStack(spacing:compact ? 8:12) {
            ForEach(0..<PinEntry.length,id:\.self) { index in
                let next = active && !entry.isComplete && index == entry.digits.count
                ZStack {
                    if index < entry.digits.count { Circle().fill(Palette.text).frame(width:compact ? 9:12,height:compact ? 9:12) }
                }
                .frame(width:compact ? 34:52)
                .fieldChrome(focused:next,hovering:hovering,height:compact ? 38:60,padding:0)
            }
        }
        .background(PinKeyCatcher(entry:$entry,active:$active,focusRequest:focusRequest,onComplete:onComplete))
        .contentShape(Rectangle())
        .onTapGesture { active = true; focusRequest += 1 }
        .onHover { hovering = $0 }
        .accessibilityElement()
        .accessibilityLabel("PIN")
        .accessibilityValue("\(entry.digits.count) of \(PinEntry.length) digits")
        .accessibilityAddTraits(.isButton)
    }
}

private struct PinKeyCatcher: NSViewRepresentable {
    @Binding var entry: PinEntry
    @Binding var active: Bool
    var focusRequest: Int
    var onComplete: (String) -> Void
    func makeNSView(context: Context) -> PinKeyView { let view = PinKeyView(); view.catcher = self; return view }
    func updateNSView(_ view: PinKeyView,context: Context) {
        view.catcher = self
        view.wantsFocus = active
        view.claimFocus()
    }
}

/// Takes keys for `PinBoxes`. Secure input is on only while this view is first responder of
/// the key window, so other apps can't read the digits and nothing is left on after it goes.
final class PinKeyView: NSView {
    fileprivate var catcher: PinKeyCatcher?
    var wantsFocus = false
    private var secureInput = false
    private var observers: [NSObjectProtocol] = []

    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { true }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow:newWindow)
        observers.forEach(NotificationCenter.default.removeObserver); observers = []
        if newWindow == nil { setSecureInput(false) }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName:NSWindow.didBecomeKeyNotification,object:window,queue:.main) { [weak self] _ in
            MainActor.assumeIsolated { self?.claimFocus(); self?.updateSecureInput() }
        })
        observers.append(center.addObserver(forName:NSWindow.didResignKeyNotification,object:window,queue:.main) { [weak self] _ in
            MainActor.assumeIsolated { self?.setSecureInput(false) }
        })
        claimFocus()
    }
    deinit { if secureInput { DisableSecureEventInput() } }

    /// Becomes first responder once the current SwiftUI update is over, if this row wants focus.
    func claimFocus() {
        guard wantsFocus else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.wantsFocus, let window = self.window, window.firstResponder !== self else { return }
            window.makeFirstResponder(self)
        }
    }
    override func becomeFirstResponder() -> Bool {
        updateSecureInput(firstResponder:true)
        if catcher?.active == false { catcher?.active = true }
        return true
    }
    override func resignFirstResponder() -> Bool {
        setSecureInput(false)
        if catcher?.active == true { catcher?.active = false }
        return true
    }
    private func updateSecureInput(firstResponder: Bool? = nil) {
        let focused = firstResponder ?? (window?.firstResponder === self)
        setSecureInput(focused && window?.isKeyWindow == true)
    }
    private func setSecureInput(_ on: Bool) {
        guard on != secureInput else { return }
        secureInput = on
        if on { EnableSecureEventInput() } else { DisableSecureEventInput() }
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags.isDisjoint(with:[.command,.control,.option]) else { super.keyDown(with:event); return }
        switch Int(event.keyCode) {
        case kVK_Delete, kVK_ForwardDelete: catcher?.entry.backspace()
        case kVK_Escape: catcher?.entry.clear()
        case kVK_Return, kVK_ANSI_KeypadEnter, kVK_Tab: super.keyDown(with:event)
        default: type(event.characters ?? "")
        }
    }
    @objc func paste(_ sender: Any?) { type(NSPasteboard.general.string(forType:.string) ?? "") }

    private func type(_ text: String) {
        guard let catcher, !catcher.entry.isComplete else { return }
        var entry = catcher.entry
        entry.type(text)
        guard entry != catcher.entry else { return }
        catcher.entry = entry
        if entry.isComplete {
            let digits = entry.digits, done = catcher.onComplete
            // A beat so the fourth dot shows before the boxes clear or the lock lifts.
            DispatchQueue.main.asyncAfter(deadline:.now() + 0.12) { done(digits) }
        }
    }
}
