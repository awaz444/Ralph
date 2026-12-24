import SwiftUI
import RalphCore

struct WordsView: View {
    @EnvironmentObject private var store: Store
    let word: ConversationWord
    @State private var selected: ConversationWord?
    @State private var practice: ConversationWord?
    @State private var reviewing = false
    @State private var hint = false
    @State private var revealed = false
    @State private var library = false
    @State private var savedOnly = false

    private var shown: ConversationWord { selected ?? word }
    private var due: [ConversationWord] { store.wordDeck.due(at:store.now) }

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:20) {
                if let issue = store.wordIssue {
                    Text(issue).foregroundStyle(Palette.record)
                }
                if let practice {
                    exercise(practice)
                } else {
                    toolbar
                    entry(shown)
                    HStack(alignment:.top,spacing:18) {
                        examples(shown)
                        speaking(shown)
                    }.fixedSize(horizontal:false,vertical:true)
                }
            }
            .font(Type.body(size:15))
            .frame(maxWidth:970,alignment:.leading)
            .padding(26).frame(maxWidth:.infinity)
        }
    }

    private var toolbar: some View {
        HStack(spacing:14) {
            if selected != nil {
                Button("← Back to suggestion") { selected = nil }.buttonStyle(GhostButton())
            } else {
                Text("IN CONVERSATION").smallLabel(Palette.green)
            }
            Spacer()
            if let first = due.first {
                Button("Review \(due.count) due") { start(first,queue:true) }
                    .buttonStyle(PixelButton(compact:true))
            }
            Button { library.toggle() } label: { Label("Saved & recent",systemImage:"books.vertical") }
                .buttonStyle(QuietButton(compact:true))
                .popover(isPresented:$library) { book }
        }
    }

    private var book: some View {
        let entries = store.wordDeck.history.compactMap { WordDeck.index[$0] }
            .filter { !savedOnly || store.wordDeck.saved.contains($0.id) }
        return VStack(spacing:12) {
            Picker("Your words",selection:$savedOnly) {
                Text("Recent").tag(false)
                Text("Saved (\(store.wordDeck.saved.count))").tag(true)
            }.labelsHidden().pickerStyle(.segmented)
            if entries.isEmpty {
                Text("Save a word to practise it tomorrow.").padding()
            } else {
                ScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(entries) { item in
                            Button {
                                selected = item == word ? nil : item
                                library = false
                            } label: {
                                HStack {
                                    Text(item.word).font(Type.body(size:15,weight:.semibold))
                                    Spacer()
                                    if due.contains(item) { Badge(text:"Due",color:Palette.crust) }
                                    if store.wordDeck.saved.contains(item.id) { Image(systemName:"bookmark.fill").foregroundStyle(Palette.green) }
                                }.padding(.vertical,9).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            InkRule()
                        }
                    }.padding(.horizontal,4)
                }.frame(maxHeight:310)
            }
        }.padding(16).frame(width:310).background(Palette.panel)
    }

    private func entry(_ item:ConversationWord) -> some View {
        let saved = store.wordDeck.saved.contains(item.id)
        return HStack(alignment:.top,spacing:18) {
            RalphSprite(mood:.letter).frame(width:72,height:72).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:9) {
                Text(item.word).font(Type.body(size:42,weight:.heavy)).foregroundStyle(Palette.green)
                HStack(spacing:12) {
                    Badge(text:item.part,color:Palette.plum)
                    Text(item.sound).font(Type.code(14,weight:.semibold))
                    Text("Stress the capitals").font(Type.body(size:12)).foregroundStyle(Palette.secondary)
                }
                Text(item.meaning).font(Type.body(size:18,weight:.medium)).fixedSize(horizontal:false,vertical:true)
            }.frame(maxWidth:.infinity,alignment:.leading)
            VStack(alignment:.trailing,spacing:12) {
                Button {
                    store.wordDeck.toggleSaved(item)
                    store.saveWords()
                } label: {
                    Label(saved ? "Saved" : "Save word",systemImage:saved ? "bookmark.fill" : "bookmark")
                }.buttonStyle(QuietButton(compact:true))
                .help(saved ? "Remove from saved words and stop reviews" : "Save and review tomorrow")
                if let next = store.wordDeck.reviews[item.id]?.due {
                    Text(next <= store.now ? "Review due" : "Review \(next.formatted(.relative(presentation:.named)))")
                        .font(Type.body(size:12)).foregroundStyle(Palette.secondary)
                }
            }.padding(.top,6)
        }.panel()
    }

    private func examples(_ item:ConversationWord) -> some View {
        VStack(alignment:.leading,spacing:14) {
            Text("COMMON PHRASE").smallLabel(Palette.green)
            Text(item.phrase).font(Type.body(size:21,weight:.bold))
            InkRule()
            highlighted(item.first,item)
            highlighted(item.second,item)
        }.lineSpacing(3).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).panel()
    }

    private func speaking(_ item:ConversationWord) -> some View {
        VStack(alignment:.leading,spacing:12) {
            Text("REMEMBER IT").smallLabel(Palette.ochre)
            Text(item.tip)
            InkRule()
            Text("SAY IT OUT LOUD").smallLabel(Palette.green)
            Text(item.question).font(Type.body(size:16,weight:.semibold))
            Text("Answer using “\(item.word)”.").foregroundStyle(Palette.secondary)
            Button("Try from memory") { start(item,queue:false) }.buttonStyle(PixelButton()).padding(.top,4)
        }.lineSpacing(2).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).panel(Palette.raised)
    }

    private func highlighted(_ sentence:String,_ item:ConversationWord) -> Text {
        guard let match = sentence.range(of:item.word,options:.caseInsensitive) else { return Text(sentence) }
        return Text(String(sentence[..<match.lowerBound])) +
            Text(String(sentence[match])).bold().foregroundColor(Palette.green) +
            Text(String(sentence[match.upperBound...]))
    }

    private func start(_ item:ConversationWord,queue:Bool) {
        reviewing = queue
        revealed = false
        hint = false
        practice = item
    }

    private func rate(_ item:ConversationWord,recalled:Bool) {
        store.wordDeck.rate(item,recalled:recalled)
        store.saveWords()
        if reviewing, let next = due.first(where:{ $0 != item }) {
            start(next,queue:true)
        } else {
            selected = item == word ? nil : item
            practice = nil
        }
    }

    private func exercise(_ item:ConversationWord) -> some View {
        let lines = (revealed ? item.answer : item.dialogue).components(separatedBy:" — ")
        return VStack(alignment:.leading,spacing:22) {
            HStack {
                Text(reviewing ? "REVIEW · \(due.count) DUE" : "FROM MEMORY").smallLabel(Palette.green)
                Spacer()
                Button("Back to word") { practice = nil }.buttonStyle(GhostButton())
            }
            Text("Finish the reply out loud.").font(Type.body(size:26,weight:.bold))
            HStack(spacing:12) {
                RalphSprite(mood:revealed ? .happy : .letter).frame(width:52,height:52).accessibilityHidden(true)
                Text(lines.first ?? "").sticker(Palette.raised,padding:14,shadow:2,line:1.5)
            }
            HStack {
                Spacer()
                highlighted(lines.last ?? item.dialogue,item).sticker(Palette.panel,padding:14,shadow:2,line:1.5)
            }
            InkRule()
            if revealed {
                Text(item.meaning).font(Type.body(size:18,weight:.semibold))
                Text("Both choices save this word for review.").foregroundStyle(Palette.secondary)
                HStack(spacing:16) {
                    Button("Again in 10 min") { rate(item,recalled:false) }.buttonStyle(QuietButton())
                    Button("Got it") { rate(item,recalled:true) }.buttonStyle(PixelButton())
                }
            } else {
                HStack(spacing:16) {
                    Button("Show answer") { revealed = true }.buttonStyle(PixelButton())
                    if hint {
                        Text("\(item.word.prefix(1).uppercased())…  ·  \(item.meaning)").foregroundStyle(Palette.secondary)
                    } else {
                        Button("Give me a hint") { hint = true }.buttonStyle(GhostButton())
                    }
                }
            }
        }.font(Type.body(size:18)).frame(maxWidth:680,alignment:.leading).frame(maxWidth:.infinity)
    }
}
