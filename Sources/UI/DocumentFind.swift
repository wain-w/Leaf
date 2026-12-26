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

private struct ReaderMessage:View {
    @ObservedObject var state:ReaderState
    var body:some View {Text(state.message).font(.caption).foregroundStyle(.secondary)}
}

struct DocumentFind:View {
    @ObservedObject var lib:Library
    let focus:UUID
    @State private var query = ""
    @State private var replacement = ""
    @State private var replaced = 0
    @State private var replacing:Task<Void,Never>?
    @State private var interrupted = false
    @State private var failed = false
    @State private var searchedReader:ReaderState?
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
    @MainActor static func replace(_ query:String,with replacement:String,in note:Note,all:Bool) async -> Int? {
        guard !query.isEmpty, note.canEdit, note.mode != .read,
              let handler = note.navigation.editor,handler.initialized,let editor = handler.view,
              editor.isEditable,!editor.hasMarkedText(),editor.selectedRanges.count == 1 else {return 0}
        let version = note.revision
        let source = note.text
        let count:Int, target:NSRange, value:String
        if all {
            guard let result = try? await readInBackground({
                let updated = NSMutableString(string:source)
                let length = updated.length
                let hits = updated.replaceOccurrences(of:query,with:replacement,options:.caseInsensitive,
                                                      range:NSRange(location:0,length:length))
                return (hits,length,updated as String)
            }) else {return nil}
            count = result.0
            target = NSRange(location:0,length:result.1)
            value = result.2
            guard count > 0 else {return 0}
        } else {
            let text = source as NSString
            let selected = editor.sourceSelection
            if text.range(of:query,options:.caseInsensitive,range:selected) == selected {target = selected}
            else if let next = match(query,in:text,selection:selected,backwards:false) {target = next}
            else {return 0}
            count = 1
            value = replacement
        }
        guard !Task.isCancelled,note.revision == version,note.canEdit,note.mode != .read,
              note.navigation.editor === handler,handler.initialized,editor.isEditable,
              !editor.hasMarkedText(),editor.selectedRanges.count == 1,
              note.library == nil || note.library?.current === note else {return nil}
        editor.window?.makeFirstResponder(editor)
        editor.breakUndoCoalescing()
        editor.insertText(value,replacementRange:editor.displayRange(target))
        editor.breakUndoCoalescing()
        return count
    }
    private func replace(all:Bool) {
        guard let note = lib.current,!query.isEmpty,replacing == nil else {return}
        let version = note.revision
        let term = query, value = replacement
        if all {
            guard ask("全部替换「\(note.name)」中的匹配项？","不区分大小写。替换后可按 ⌘Z 撤销，自动保存设置仍然生效。",["取消","全部替换"]) == 1,
                  lib.current === note else {return}
        }
        interrupted = false
        failed = false
        replaced = 0
        replacing = Task { @MainActor in
            defer {replacing = nil}
            guard note.revision == version,lib.current === note,
                  let count = await Self.replace(term,with:value,in:note,all:all) else {
                interrupted = !Task.isCancelled
                return
            }
            if !all && count > 0 {search(1)}
            failed = count == 0
            replaced = count
        }
    }
    private func search(_ direction:Int) {
        interrupted = false
        replaced = 0
        failed = false
        if let note = lib.current,note.mode != .read,let editor = note.navigation.editor?.view {
            guard !query.isEmpty else {return}
            var range = editor.sourceSelection
            if direction == 0 {range.length = 0}
            guard let source = Self.match(query,in:note.text as NSString,selection:range,backwards:direction < 0)
            else {failed = true;return}
            let hit = editor.displayRange(source)
            editor.setSelectedRange(hit)
            editor.scrollRangeToVisible(hit)
            editor.showFindIndicator(for:hit)
        } else if let note = lib.current, note.kind == .pdf || note.paged || (note.kind.table && note.navigation.preview?.web == nil) {
            searchedReader = note.reader
            note.reader.find(query,direction)
        } else if let web = lib.browser?.view ?? lib.current?.navigation.preview?.web {
            searchedWeb = web
            let config = WKFindConfiguration()
            config.wraps = true
            config.backwards = direction < 0
            config.caseSensitive = false
            let term = query
            func find() {
                guard query == term else {return}
                web.find(term,configuration:config) {result in
                    if query == term {failed = !term.isEmpty && !result.matchFound}
                }
            }
            if !term.isEmpty,lib.current?.url.pathExtension.lowercased() == "json" {
                web.evaluateJavaScript("document.querySelectorAll('.source details:not([open])').forEach(d=>d.open=true)",in:nil,in:.defaultClient) {_ in find()}
            } else {find()}
        }
    }
    private func dismiss() {
        lib.findFocus = nil
        if let editor = lib.current?.navigation.editor?.view {editor.window?.makeFirstResponder(editor)}
    }
    private var canReplace:Bool {lib.current?.canEdit == true && lib.current?.mode != .read}
    private var findRow:some View {
        HStack(spacing:6) {
            if canReplace {
                Tool(icon:lib.showReplace ? "chevron.down":"chevron.right",label:"查找和替换  ⌥⌘F"){lib.showReplace.toggle()}
            }
            Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
            SearchInput(placeholder:"在当前文档中查找",text:$query,focus:focus,move:search,
                        submit:{search(NSApp.currentEvent?.modifierFlags.contains(.shift) == true ? -1 : 1)},
                        cancel:dismiss)
            if let searchedReader {ReaderMessage(state:searchedReader)}
            if failed {Text("未找到").font(.caption).foregroundStyle(.secondary)}
            if interrupted {Text("文档已变化，请重试").font(.caption).foregroundStyle(.secondary)}
            if replacing != nil {Text("正在替换…").font(.caption).foregroundStyle(.secondary)}
            if replaced > 0 {Text("已替换 \(replaced) 处").font(.caption).foregroundStyle(.secondary)}
            Tool(icon:"chevron.up",label:"上一个  ⇧⌘G"){search(-1)}.disabled(query.isEmpty)
            Tool(icon:"chevron.down",label:"下一个  ⌘G"){search(1)}.disabled(query.isEmpty)
            Tool(icon:"xmark",label:"关闭查找  Esc"){dismiss()}
        }.padding(.horizontal,12).frame(height:36)
    }
    var body:some View {
        VStack(spacing:0) {
            findRow
            if canReplace && lib.showReplace {
                HStack(spacing:8) {
                    Image(systemName:"arrow.turn.down.right").foregroundStyle(.secondary)
                    TextField("替换为（留空则删除）",text:$replacement).textFieldStyle(.plain)
                        .onSubmit {replace(all:false)}.onExitCommand(perform:dismiss)
                    Button("替换"){replace(all:false)}.disabled(query.isEmpty)
                    Button("全部替换…"){replace(all:true)}.disabled(query.isEmpty)
                }.padding(.horizontal,12).frame(height:36).disabled(replacing != nil)
            }
        }
            .onChange(of:query) {replacing?.cancel();search(0)}
            .onChange(of:lib.findStep) {old,new in search(new > old ? 1 : -1)}
            .onDisappear {replacing?.cancel();searchedReader?.find("",0);searchedWeb?.find("",configuration:WKFindConfiguration()) {_ in}}
    }
}
