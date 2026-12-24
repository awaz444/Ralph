import SwiftUI
import RalphCore

struct LockView: View {
    @EnvironmentObject var store: Store
    @State private var entry = PinEntry()
    /// While setting a first PIN: the four digits typed the first time, waiting for the repeat.
    @State private var firstPin: String?
    @State private var error = ""
    var body: some View {
        VStack(spacing:22) {
            LiveRalph(mood:error.isEmpty ? .asleep:.alert).frame(width:150,height:150)
            VStack(spacing:16) {
                Text(title).font(Type.pixel(16))
                Text(subtitle).font(Type.body(size:13)).foregroundStyle(Palette.secondary)
                PinBoxes(entry:$entry,active:.constant(true),onComplete:submit).padding(.top,4)
                Text(error.isEmpty ? " ":error).font(Type.body(size:12,weight:.semibold)).foregroundStyle(Palette.crust)
            }.padding(.horizontal,40).padding(.top,28).padding(.bottom,18).sticker(Palette.panel,padding:0,shadow:5)
            Text("A privacy lock for the app. Files and backups aren't encrypted by this PIN.").font(Type.body(size:11)).foregroundStyle(Palette.secondary)
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(Palette.background).foregroundStyle(Palette.text)
    }
    private var title: String {
        if store.pinVault.configured { return "The desk is asleep." }
        return firstPin == nil ? "Give your desk a PIN." : "Type it again."
    }
    private var subtitle: String {
        if store.pinVault.configured { return "Type your PIN to wake it. Work and transcripts stay out of view." }
        return firstPin == nil ? "Pick 4 digits. You'll type them to wake Ralph." : "The same 4 digits, once more."
    }
    private func submit(_ pin: String) {
        entry.clear()
        do {
            if store.pinVault.configured {
                if try store.pinVault.verify(pin) { error = ""; store.locked = false } else { error = "Incorrect PIN." }
            } else if let first = firstPin {
                firstPin = nil
                guard first == pin else { error = "Those didn't match. Pick 4 digits again."; return }
                try store.pinVault.set(pin); error = ""; store.locked = false
            } else { firstPin = pin; error = "" }
        } catch { self.error = error.localizedDescription }
    }
}
