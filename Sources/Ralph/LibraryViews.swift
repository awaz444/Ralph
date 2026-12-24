import SwiftUI
import RalphCore

struct PromptsView: View {
    @EnvironmentObject var store: Store
    @State private var selected: String? = "ask-first"
    @State private var context = ""
    @State private var editing = false
    @State private var confirmDelete = false
    var cards: [PromptCard] { store.state.prompts.filter { store.search.isEmpty || "\($0.title) \($0.subtitle) \($0.body) \($0.shortcut ?? "")".localizedCaseInsensitiveContains(store.search) } }
    var card: PromptCard? { store.state.prompts.first { $0.id == selected } }
    var body: some View {
        HStack(alignment:.top,spacing:26) {
            VStack(alignment:.leading,spacing:14) {
                Text("Prompt loadout.").font(Type.pixel(15))
                Text("Your ways of working with ChatGPT or Codex. One copy, or one typed shortcut, away.").font(Type.body(size:12)).foregroundStyle(Palette.secondary).lineSpacing(3)
                ShortcutStatusCard(shortcuts:store.shortcuts)
                ScrollView {
                    VStack(spacing:12) {
                        ForEach(cards) { card in PromptListCard(card:card,selected:selected == card.id) { selected = card.id; editing = false } }
                    }.padding(.trailing,6).padding(.bottom,6)
                }
                Button { let card = PromptCard(title:"New prompt",subtitle:"Your own workflow",body:"{{context}}\n\n"); store.state.prompts.append(card); selected = card.id; editing = true } label: { Label("New prompt",systemImage:"plus") }.buttonStyle(QuietButton())
            }.frame(width:290)
            if let card {
                VStack(alignment:.leading,spacing:16) {
                    HStack(spacing:10) {
                        ToastTag(text:editing ? "EDITING":"PROMPT")
                        if !editing, let shortcut = card.shortcut, !shortcut.isEmpty { ShortcutChip(text:shortcut) }
                        Spacer()
                        if !editing, card.aim?.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty == false {
                            Toggle("Aim high",isOn:aimHigh(card.id)).toggleStyle(PixelSwitch()).fixedSize()
                                .help("Adds this prompt's aim-high paragraph: \(card.aim ?? "")")
                        }
                        Button(editing ? "Done":"Edit") { editing.toggle() }.buttonStyle(QuietButton(compact:true)).keyboardShortcut("e",modifiers:.command).help("Edit or finish editing (⌘E)")
                        Button { confirmDelete = true } label: { Image(systemName:"trash") }.buttonStyle(GhostButton(color:Palette.crust)).help("Delete prompt")
                    }
                    if editing {
                        RalphTextField(title:"Title",placeholder:"Prompt name",text:field(card.id,\.title))
                        RalphTextField(title:"Short description",placeholder:"When to use it",text:field(card.id,\.subtitle))
                        VStack(alignment:.leading,spacing:6) {
                            RalphTextField(title:"Typed shortcut · type it in any app to paste this prompt",placeholder:";why",text:shortcutField(card.id),code:true).frame(maxWidth:340)
                            if let problem = PromptShortcuts.problem(card.shortcut ?? "",id:card.id,in:store.state.prompts) {
                                Text(problem).font(Type.body(size:11.5,weight:.semibold)).foregroundStyle(Palette.crust)
                            } else {
                                Text("Leave it empty for no shortcut. Whatever you type after it becomes {{context}}.").font(Type.body(size:11.5)).foregroundStyle(Palette.secondary)
                            }
                        }
                        VStack(alignment:.leading,spacing:6) {
                            FieldLabel(text:"Prompt · {{context}} is your task, {{transcript}} the latest meeting, {{aim}} the aim-high paragraph")
                            RalphEditor(text:field(card.id,\.body),placeholder:"Write the instruction…",size:12.5,code:true,minHeight:240)
                        }
                        VStack(alignment:.leading,spacing:6) {
                            FieldLabel(text:"Aim high · added where the prompt says {{aim}} (or first) when Aim high is on")
                            RalphEditor(text:aimText(card.id),placeholder:"Aim high: assume this can be 10x better…",size:12.5,minHeight:60).frame(height:72)
                        }
                    } else {
                        Text(card.title).font(Type.body(size:26,weight:.bold))
                        ScrollView { Text(card.rendered(context:context,transcript:store.latestTranscript)).font(Type.body(size:13)).lineSpacing(5).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(18) }
                            .frame(maxHeight:.infinity).sticker(Palette.panel,padding:0,shadow:3,line:1.5)
                        HStack {
                            FieldLabel(text:"Task, ticket or context")
                            Spacer()
                            ActionMenuButton(title:"Use a task",icon:"checklist") {
                                store.ranked.prefix(30).map { rank in
                                    (String("\(rank.item.identifier)  \(rank.item.title)".prefix(80)),{ context = "Task: \(rank.item.title)\nProject: \(rank.item.project)\nTicket: \(rank.item.url ?? rank.item.identifier)\n\(rank.item.detail)" })
                                }
                            }
                        }
                        RalphEditor(text:$context,placeholder:"Paste a ticket link, a repo path, or a transcript. It replaces {{context}} above.",size:12.5,minHeight:96).frame(height:110)
                        HStack {
                            Text(card.shortcut.flatMap { $0.isEmpty ? nil : "Or type \($0) in ChatGPT, Codex or any text field. Neither runs anything." } ?? "Copying never runs anything. Paste it into the agent you want.").font(Type.body(size:11)).foregroundStyle(Palette.secondary)
                            Spacer()
                            Button { store.copy(card.rendered(context:context,transcript:store.latestTranscript),message:"Prompt copied — ready for ChatGPT or Codex") } label: { Label("Copy prompt",systemImage:"doc.on.doc") }
                                .buttonStyle(PixelButton(color:Palette.toast,textColor:Palette.onToast)).keyboardShortcut(.return,modifiers:.command)
                        }
                    }
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            } else { EmptyState(icon:"terminal",title:"Build your prompt collection",detail:"Add a prompt, paste your instructions, and reuse it whenever you need.",mood:.letter) }
        }.padding(28)
            .alert("Delete this prompt?",isPresented:$confirmDelete) { Button("Cancel",role:.cancel) {}; Button("Delete",role:.destructive) { store.state.prompts.removeAll { $0.id == selected }; selected = store.state.prompts.first?.id } } message: { Text("Export a backup in Settings if you want to keep a copy first.") }
    }
    private func aimHigh(_ id: String) -> Binding<Bool> {
        Binding(get:{store.state.prompts.first { $0.id == id }?.aimHigh == true},set:{value in if let index = store.state.prompts.firstIndex(where:{$0.id == id}) { store.state.prompts[index].aimHigh = value }})
    }
    private func aimText(_ id: String) -> Binding<String> {
        Binding(get:{store.state.prompts.first { $0.id == id }?.aim ?? ""},set:{value in if let index = store.state.prompts.firstIndex(where:{$0.id == id}) { store.state.prompts[index].aim = value }})
    }
    private func shortcutField(_ id: String) -> Binding<String> {
        Binding(get:{store.state.prompts.first { $0.id == id }?.shortcut ?? ""},set:{value in if let index = store.state.prompts.firstIndex(where:{$0.id == id}) { store.state.prompts[index].shortcut = value }})
    }
    private func field(_ id: String,_ key: WritableKeyPath<PromptCard,String>) -> Binding<String> {
        Binding(get:{store.state.prompts.first { $0.id == id }?[keyPath:key] ?? ""},set:{value in if let index = store.state.prompts.firstIndex(where:{$0.id == id}) { store.state.prompts[index][keyPath:key] = value }})
    }
}

private struct PromptListCard: View {
    var card: PromptCard; var selected: Bool; var action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action:action) {
            HStack(alignment:.top,spacing:12) {
                Image(systemName:card.symbol).font(.system(size:14,weight:.semibold)).foregroundStyle(selected ? Palette.onToast:Palette.ochre).frame(width:22)
                VStack(alignment:.leading,spacing:5) {
                    Text(card.title).font(Type.body(size:14,weight:.bold))
                    Text(card.subtitle).font(Type.body(size:11.5)).opacity(0.75).multilineTextAlignment(.leading)
                }.foregroundStyle(selected ? Palette.onToast:Palette.text)
                Spacer(minLength:0)
                if let shortcut = card.shortcut, !shortcut.isEmpty {
                    Text(shortcut).font(Type.code(10.5,weight:.semibold)).foregroundStyle(selected ? Palette.onToast:Palette.secondary).lineLimit(1)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
                .sticker(selected ? Palette.toast : hovering ? Palette.raised:Palette.panel,padding:15,shadow:selected ? 3:2,line:1.5)
        }.buttonStyle(.plain).onHover { hovering = $0 }
    }
}

/// The shortcut itself, in code type, so it reads as something to type.
private struct ShortcutChip: View {
    var text: String
    var body: some View {
        Text("TYPE  \(text)").font(Type.code(10.5,weight:.bold)).foregroundStyle(Palette.text).lineLimit(1).padding(.horizontal,8).padding(.vertical,4)
            .background(PixelRect(notch:1.5).fill(Palette.raised)).overlay(PixelRect(notch:1.5).strokeBorder(Palette.ink,lineWidth:1.5))
            .help("Type this in any app and Ralph swaps it for the prompt")
    }
}

/// Turns typed shortcuts on and walks through the one macOS permission they need.
private struct ShortcutStatusCard: View {
    @EnvironmentObject var store: Store
    @ObservedObject var shortcuts: TypedShortcuts
    var body: some View {
        VStack(alignment:.leading,spacing:8) {
            Toggle("Typed shortcuts",isOn:Binding(get:{ store.state.preferences.typedShortcuts },set:{ on in
                store.state.preferences.typedShortcuts = on
                if on { shortcuts.requestAccess() }
            })).toggleStyle(PixelSwitch()).disabled(store.demo)
            switch shortcuts.status {
            case .off:
                line("Type a prompt's shortcut, like ;ask, in any app and Ralph swaps it for the whole prompt.")
            case .needsAccess:
                Text("Needs Accessibility access").font(Type.body(size:11.5,weight:.bold)).foregroundStyle(Palette.crust)
                line("System Settings → Privacy & Security → Accessibility → turn on Ralph. After a Ralph update, turn it off and on again there.")
                Button("Open Accessibility settings") { shortcuts.openAccessibilitySettings() }.buttonStyle(QuietButton(compact:true))
            case .ready:
                Text(shortcuts.lastExpanded.map { "On · last used: \($0)" } ?? "On · watching for shortcuts").font(Type.body(size:11.5,weight:.bold)).foregroundStyle(Palette.green)
                line("Ralph keeps only the last few keys in memory. Password fields are hidden from it by macOS.")
            }
            Divider().padding(.vertical,2)
            Toggle("Codex skills",isOn:Binding(get:{ store.state.preferences.codexSkills },set:{ store.state.preferences.codexSkills = $0 }))
                .toggleStyle(PixelSwitch()).disabled(store.demo)
            if let problem = store.commandProblem {
                Text(problem).font(Type.body(size:11,weight:.semibold)).foregroundStyle(Palette.crust).fixedSize(horizontal:false,vertical:true)
            } else {
                line(store.state.preferences.codexSkills ? "Use $ask, $why and the other shortcuts in Codex. Ralph updates them when you edit a prompt." : "Off. Only skills Ralph created and you left unchanged are removed.")
            }
        }.frame(maxWidth:.infinity,alignment:.leading).sticker(Palette.panel,padding:12,shadow:2,line:1.5)
    }
    private func line(_ text: String) -> some View {
        Text(text).font(Type.body(size:11)).foregroundStyle(Palette.secondary).lineSpacing(2).fixedSize(horizontal:false,vertical:true)
    }
}
