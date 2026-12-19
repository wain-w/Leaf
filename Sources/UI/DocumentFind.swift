import SwiftUI
import WebKit

// Let the field editor handle composition before interpreting navigation keys.
struct SearchInput:NSViewRepresentable {
    let placeholder:String
    @Binding var text:String
    let focus:UUID
    let move:(Int)->Void
    let submit:()->Void
    let cancel:()->Void

    final class Handler:NSObject,NSTextFieldDelegate {
        var input:SearchInput
        var focused:UUID?
        init(_ input:SearchInput) {self.input = input}
        func controlTextDidChange(_ obj:Notification) {
            guard let field = obj.object as? NSTextField,(field.currentEditor() as? NSTextView)?.hasMarkedText() != true else {return}
            input.text = field.stringValue
        }
        func control(_ control:NSControl,textView:NSTextView,doCommandBy command:Selector) -> Bool {
            guard !textView.hasMarkedText() else {return false}
            switch command {
            case #selector(NSResponder.moveUp(_:)): input.move(-1)
            case #selector(NSResponder.moveDown(_:)): input.move(1)
            case #selector(NSResponder.insertNewline(_:)): input.submit()
            case #selector(NSResponder.cancelOperation(_:)): input.cancel()
            default: return false
            }
            return true
        }
    }
    func makeCoordinator()->Handler {Handler(self)}
    func makeNSView(context:Context)->NSTextField {
        let field = NSTextField()
        field.placeholderString = placeholder
        field.setAccessibilityLabel(placeholder)
        field.stringValue = text
        field.delegate = context.coordinator
        field.focusRingType = .none
        field.isBezeled = false
        field.drawsBackground = false
        field.usesSingleLineMode = true
        field.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        return field
    }
    func updateNSView(_ view:NSTextField,context:Context) {
        let handler = context.coordinator
        handler.input = self
        if handler.focused != focus {
            handler.focused = focus
            DispatchQueue.main.async {view.selectText(nil)}
        }
    }
}

struct DocumentFind:View {
    @ObservedObject var lib:Library
    let focus:UUID
    @State private var query = ""
    @State private var failed = false
    @State private var searchedWeb:WKWebView?

    static func match(_ query:String,in text:NSString,selection:NSRange,backwards:Bool) -> NSRange? {
        guard !query.isEmpty else {return nil}
        let start = backwards ? 0 : NSMaxRange(selection)
        let end = backwards ? selection.location : text.length
        let options:NSString.CompareOptions = backwards ? [.caseInsensitive,.backwards] : [.caseInsensitive]
        var result = text.range(of:query,options:options,range:NSRange(location:start,length:end-start))
        if result.location == NSNotFound {result = text.range(of:query,options:options)}
        return result.location == NSNotFound ? nil : result
    }
    private func search(_ direction:Int) {
        failed = false
        if let note = lib.current,note.mode != .read,let editor = note.navigation.editor?.view {
            guard !query.isEmpty else {return}
            var range = editor.selectedRange()
            if direction == 0 {range.length = 0}
            guard let hit = Self.match(query,in:editor.string as NSString,selection:range,backwards:direction < 0)
            else {failed = true;return}
            editor.setSelectedRange(hit)
            editor.scrollRangeToVisible(hit)
            editor.showFindIndicator(for:hit)
        } else if let web = lib.browser?.view ?? lib.current?.navigation.preview?.web {
            searchedWeb = web
            let config = WKFindConfiguration()
            config.wraps = true
            config.backwards = direction < 0
            config.caseSensitive = false
            let term = query
            web.find(term,configuration:config) {result in
                if query == term {failed = !term.isEmpty && !result.matchFound}
            }
        }
    }
    private func dismiss() {
        lib.findFocus = nil
        if let editor = lib.current?.navigation.editor?.view {editor.window?.makeFirstResponder(editor)}
    }
    var body:some View {
        HStack(spacing:6) {
            Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
            SearchInput(placeholder:"在当前文档中查找",text:$query,focus:focus,move:search,
                        submit:{search(NSApp.currentEvent?.modifierFlags.contains(.shift) == true ? -1 : 1)},
                        cancel:dismiss)
            if failed {Text("未找到").font(.caption).foregroundStyle(.secondary)}
            Tool(icon:"chevron.up",label:"上一个  ⇧⌘G"){search(-1)}.disabled(query.isEmpty)
            Tool(icon:"chevron.down",label:"下一个  ⌘G"){search(1)}.disabled(query.isEmpty)
            Tool(icon:"xmark",label:"关闭查找  Esc"){dismiss()}
        }.padding(.horizontal,12).frame(height:36)
            .onChange(of:query) {search(0)}
            .onChange(of:lib.findStep) {old,new in search(new > old ? 1 : -1)}
            .onDisappear {searchedWeb?.find("",configuration:WKFindConfiguration()) {_ in}}
    }
}
