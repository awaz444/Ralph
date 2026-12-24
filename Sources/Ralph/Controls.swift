import SwiftUI
import AppKit

/// One look for every input: solid ink outline, generous height, and an unmistakable
/// focus state (green outline plus a hard green shadow; toast at dusk). No system focus ring.
struct FieldChrome: ViewModifier {
    var focused: Bool
    var hovering = false
    var height: CGFloat? = 36
    var padding: CGFloat = 12
    func body(content: Content) -> some View {
        content.padding(.horizontal,padding).frame(height:height).frame(minHeight:height == nil ? 36:nil)
            .background(PixelRect(notch:2).fill(Palette.field))
            .overlay(PixelRect(notch:2).strokeBorder(focused ? Palette.focus : Palette.fieldLine.opacity(hovering ? 1:0.8),lineWidth:focused ? 2:1.5))
            .background(PixelRect(notch:2).fill(focused ? Palette.focus.opacity(0.35):.clear).offset(x:3,y:3))
            .animation(.easeOut(duration:0.1),value:focused)
    }
}
extension View {
    func fieldChrome(focused: Bool,hovering: Bool = false,height: CGFloat? = 36,padding: CGFloat = 12) -> some View {
        modifier(FieldChrome(focused:focused,hovering:hovering,height:height,padding:padding))
    }
}

/// Label that sits above a field. Labels stay visible while typing, unlike placeholders.
struct FieldLabel: View {
    var text: String
    var body: some View { Text(text).font(Type.body(size:11.5,weight:.semibold)).foregroundStyle(Palette.secondary) }
}

struct RalphTextField: View {
    var title: String? = nil
    var placeholder: String
    @Binding var text: String
    var icon: String? = nil
    var code = false
    var secure = false
    var clearable = false
    var autofocus = false
    var onSubmit: () -> Void = {}
    @FocusState private var focused: Bool
    @State private var hovering = false
    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            if let title { FieldLabel(text:title) }
            HStack(spacing:8) {
                if let icon { Image(systemName:icon).font(.system(size:12,weight:.semibold)).foregroundStyle(focused ? Palette.focus:Palette.secondary) }
                Group {
                    if secure { SecureField("",text:$text,prompt:prompt) } else { TextField("",text:$text,prompt:prompt) }
                }.textFieldStyle(.plain).font(code ? Type.code(12.5):Type.body(size:13)).foregroundStyle(Palette.text)
                    .focused($focused).focusEffectDisabled().onSubmit(onSubmit)
                if clearable && !text.isEmpty {
                    Button { text = "" } label: { Image(systemName:"xmark").font(.system(size:10,weight:.bold)) }.buttonStyle(.plain).foregroundStyle(Palette.secondary).help("Clear")
                }
            }.fieldChrome(focused:focused,hovering:hovering).contentShape(Rectangle()).onTapGesture { focused = true }.onHover { hovering = $0 }
        }.onAppear { if autofocus { DispatchQueue.main.async { focused = true } } }
    }
    private var prompt: Text { Text(placeholder).foregroundColor(Palette.secondary.opacity(0.8)) }
}

/// Multi-line editor with the same chrome, a real placeholder and a visible focus state.
struct RalphEditor: View {
    @Binding var text: String
    var placeholder: String
    var size: CGFloat = 13
    var code = false
    var minHeight: CGFloat = 96
    var lineSpacing: CGFloat = 4
    var focus: FocusState<Bool>.Binding? = nil
    @FocusState private var ownFocus: Bool
    private var isFocused: Bool { focus?.wrappedValue ?? ownFocus }
    var body: some View {
        ZStack(alignment:.topLeading) {
            TextEditor(text:$text).font(code ? Type.code(size):Type.body(size:size)).lineSpacing(lineSpacing).foregroundStyle(Palette.text)
                .scrollContentBackground(.hidden).focused(focus ?? $ownFocus).focusEffectDisabled()
                .padding(.horizontal,7).padding(.vertical,10)
            if text.isEmpty {
                Text(placeholder).font(Type.body(size:size)).foregroundStyle(Palette.secondary.opacity(0.8)).padding(.horizontal,12).padding(.vertical,10).allowsHitTesting(false)
            }
        }.frame(minHeight:minHeight).fieldChrome(focused:isFocused,height:nil,padding:0)
    }
}

/// Pops a native menu (keyboard friendly, fast) from a fully custom trigger.
@MainActor enum MenuPopup {
    final class Target: NSObject {
        var actions: [() -> Void] = []
        @objc func fire(_ sender: NSMenuItem) { if actions.indices.contains(sender.tag) { actions[sender.tag]() } }
    }
    private static var retained: Target?
    static func show(_ entries: [(title: String,checked: Bool,action: () -> Void)]) {
        let menu = NSMenu(), target = Target()
        target.actions = entries.map(\.action); retained = target
        menu.font = NSFont(name:"PlusJakartaSans-Medium",size:13) ?? .menuFont(ofSize:13)
        for (index,entry) in entries.enumerated() {
            let item = NSMenuItem(title:entry.title,action:#selector(Target.fire(_:)),keyEquivalent:"")
            item.target = target; item.tag = index; item.state = entry.checked ? .on:.off; menu.addItem(item)
        }
        let selected = menu.items.first { $0.state == .on }
        if let event = NSApp.currentEvent, [.leftMouseDown,.leftMouseUp].contains(event.type), let view = event.window?.contentView {
            menu.popUp(positioning:selected,at:view.convert(event.locationInWindow,from:nil),in:view)
        } else { menu.popUp(positioning:selected,at:NSEvent.mouseLocation,in:nil) }
    }
}

/// Dropdown that looks like a field, not a system pop-up button.
struct RalphPicker<Value: Hashable>: View {
    var title: String? = nil
    var label: String? = nil
    @Binding var selection: Value
    var options: [(String,Value)]
    var compact = false
    @State private var hovering = false
    var current: String { options.first { $0.1 == selection }?.0 ?? "Choose…" }
    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            if let title { FieldLabel(text:title) }
            Button {
                let binding = $selection
                MenuPopup.show(options.map { option in (title:option.0,checked:option.1 == selection,action:{ binding.wrappedValue = option.1 }) })
            } label: {
                HStack(spacing:8) {
                    if let label { Text(label).foregroundStyle(Palette.secondary) }
                    Text(current).foregroundStyle(Palette.text).lineLimit(1)
                    Spacer(minLength:6)
                    PixelChevron().frame(width:9,height:5)
                }.font(Type.body(size:compact ? 12:12.5,weight:.medium))
                    .fieldChrome(focused:false,hovering:hovering,height:compact ? 30:36,padding:compact ? 10:12).contentShape(Rectangle())
            }.buttonStyle(.plain).onHover { hovering = $0 }.accessibilityLabel("\(title ?? label ?? "Choice"): \(current)")
        }
    }
}

/// Menu of actions behind a field-styled or quiet trigger (e.g. "Use a task").
struct ActionMenuButton: View {
    var title: String
    var icon: String? = nil
    var entries: () -> [(String,() -> Void)]
    @State private var hovering = false
    var body: some View {
        Button { MenuPopup.show(entries().map { (title:$0.0,checked:false,action:$0.1) }) } label: {
            HStack(spacing:7) { if let icon { Image(systemName:icon) }; Text(title); PixelChevron().frame(width:9,height:5) }
                .font(Type.body(size:12,weight:.semibold)).foregroundStyle(Palette.text).fieldChrome(focused:false,hovering:hovering,height:30,padding:10)
        }.buttonStyle(.plain).onHover { hovering = $0 }
    }
}

struct PixelChevron: View {
    var color = Palette.text
    var body: some View {
        Canvas { context, size in
            let rows = ["10001","01010","00100"], unit = min(size.width/5,size.height/3)
            for (y,row) in rows.enumerated() { for (x,value) in row.enumerated() where value == "1" {
                context.fill(Path(CGRect(x:CGFloat(x)*unit,y:CGFloat(y)*unit,width:unit,height:unit)),with:.color(color),style:FillStyle(antialiased:false))
            } }
        }.accessibilityHidden(true)
    }
}

/// Visible one-click choices. Selected chip is a toast sticker.
struct ChipBar<Value: Hashable>: View {
    @Binding var selection: Value
    var options: [(String,Value)]
    var counts: [Value:Int] = [:]
    var body: some View {
        HStack(spacing:6) {
            ForEach(options.indices,id:\.self) { index in
                let option = options[index]
                Chip(title:option.0,selected:option.1 == selection,count:counts[option.1]) { selection = option.1 }
            }
        }
    }
}
struct Chip: View {
    var title: String
    var selected: Bool
    var count: Int? = nil
    var action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action:action) {
            HStack(spacing:6) {
                Text(title)
                if let count { Text("\(count)").font(Type.body(size:10.5,weight:.bold,design:.monospaced)).foregroundStyle(selected ? Palette.onToast.opacity(0.7):Palette.secondary) }
            }.font(Type.body(size:12,weight:selected ? .bold:.medium)).foregroundStyle(selected ? Palette.onToast:Palette.text)
                .padding(.horizontal,11).frame(height:30)
                .background(PixelRect(notch:2).fill(selected ? Palette.toast : hovering ? Palette.raised : Palette.field.opacity(0.6)))
                .overlay(PixelRect(notch:2).strokeBorder(selected ? Palette.ink : Palette.fieldLine.opacity(0.45),lineWidth:1.5))
                .background(PixelRect(notch:2).fill(selected ? Palette.ink:.clear).offset(x:2,y:2))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovering = $0 }.accessibilityAddTraits(selected ? .isSelected:[])
    }
}

/// Pixel switch: square knob in an outlined track.
struct PixelSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing:10) {
                configuration.label.font(Type.body(size:12.5)).foregroundStyle(Palette.text).multilineTextAlignment(.leading)
                ZStack(alignment:configuration.isOn ? .trailing:.leading) {
                    PixelRect(notch:2).fill(configuration.isOn ? Palette.greenFill:Palette.field).frame(width:36,height:20)
                        .overlay(PixelRect(notch:2).strokeBorder(Palette.fieldLine,lineWidth:1.5))
                    Rectangle().fill(configuration.isOn ? Color.white:Palette.fieldLine).frame(width:10,height:10).padding(.horizontal,5)
                }.animation(.easeOut(duration:0.12),value:configuration.isOn)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityValue(configuration.isOn ? "On":"Off")
    }
}
/// Pixel checkbox for inline options.
struct PixelCheckbox: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing:8) {
                ZStack {
                    PixelRect(notch:1.5).fill(configuration.isOn ? Palette.greenFill:Palette.field).frame(width:17,height:17)
                        .overlay(PixelRect(notch:1.5).strokeBorder(Palette.fieldLine,lineWidth:1.5))
                    if configuration.isOn { Image(systemName:"checkmark").font(.system(size:9,weight:.black)).foregroundStyle(.white) }
                }
                configuration.label.font(Type.body(size:12.5)).foregroundStyle(Palette.text)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityValue(configuration.isOn ? "Checked":"Unchecked")
    }
}

struct RalphStepper: View {
    var label: String
    @Binding var value: Int
    var range: ClosedRange<Int>
    var labelWidth: CGFloat? = nil
    var body: some View {
        HStack(spacing:10) {
            Text(label).font(Type.body(size:12.5)).foregroundStyle(Palette.text).frame(width:labelWidth,alignment:.leading)
            Button { value = max(range.lowerBound,value-1) } label: { Image(systemName:"minus").frame(width:14) }.buttonStyle(QuietButton(compact:true)).disabled(value <= range.lowerBound)
            Text("\(value)").font(Type.body(size:13,weight:.bold,design:.monospaced)).frame(minWidth:24)
            Button { value = min(range.upperBound,value+1) } label: { Image(systemName:"plus").frame(width:14) }.buttonStyle(QuietButton(compact:true)).disabled(value >= range.upperBound)
        }
    }
}

/// Global search with ⌘F.
struct SearchField: View {
    @Binding var text: String
    var placeholder = "Search this page"
    @FocusState private var focused: Bool
    @State private var hovering = false
    var body: some View {
        HStack(spacing:8) {
            Image(systemName:"magnifyingglass").font(.system(size:12,weight:.semibold)).foregroundStyle(focused ? Palette.focus:Palette.secondary)
            TextField("",text:$text,prompt:Text(placeholder).foregroundColor(Palette.secondary.opacity(0.8))).textFieldStyle(.plain).font(Type.body(size:12.5))
                .focused($focused).focusEffectDisabled().onExitCommand { text = ""; focused = false }
            if text.isEmpty { Text("⌘F").font(Type.body(size:10,weight:.bold)).foregroundStyle(Palette.secondary.opacity(0.8)) }
            else { Button { text = "" } label: { Image(systemName:"xmark").font(.system(size:10,weight:.bold)) }.buttonStyle(.plain).foregroundStyle(Palette.secondary).help("Clear search") }
        }.fieldChrome(focused:focused,hovering:hovering,height:34).contentShape(Rectangle()).onTapGesture { focused = true }.onHover { hovering = $0 }
            .background { Button("") { focused = true }.keyboardShortcut("f").opacity(0).frame(width:0,height:0).accessibilityHidden(true) }
    }
}
