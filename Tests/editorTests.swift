import SwiftUI
import WebKit

func editorTests(_ root:URL) throws {
    try tabUndoTests(root)
    try longHTMLTests(root)
    try formatTests(root)
    let file = root.appendingPathComponent("长文.md")
    let text = "# 读书 🌿\n\n**粗体** + *斜体*，~~已完成~~ [Leaf](./test.md) \u{60}swift\u{60}\n\n- [x] 任务\n\n" +
    (1...20).map { n in
        "## 第 \(n) 节\n\n" + String(repeating:"这是一段用于滚动的中文。👩‍💻\n\n",count:4) + "\u{60}\u{60}\u{60}sh\n# 假标题\n\u{60}\u{60}\u{60}\n\n| A | B |\n|---|---|\n|1|2|\n\n"
    }.joined()
    try Data(text.utf8).write(to:file)
    let lib = Library()
    lib.open(root)
    lib.open(file)
    let n = lib.current!
    let next = Library()
    next.restoreFolder()
    precondition(next.roots == lib.roots && next.current?.text == text)
    precondition(n.index.headings.count == 21)
    let extra = DocumentIndex("One\n===\n\n# Same\n\n# Same\n\n~~~\n### Bad\n~~~\n",.md)
    precondition(extra.headings.map(\.line) == [0,3,5])
    let html = DocumentIndex("<h1>主文档</h1>\n<!-- <h3>忽略</h3> -->\n<script>'<h2>ignore</h2>'</script>\n<h2><b>章节</b></h2>",.html)
    precondition(html.headings.map(\.title) == ["主文档","章节"])
    n.mode = .edit
    lib.outline = true
    let window = NSWindow(contentRect:NSRect(x:20,y:20,width:1160,height:750),styleMask:[.titled,.resizable],backing:.buffered,defer:false)
    let host = NSHostingView(rootView:Workspace(lib:lib))
    window.contentView = host
    window.setContentSize(NSSize(width:1160,height:750))
    window.orderBack(nil)
    defer { window.orderOut(nil) }
    waitFor("即时编辑器") { n.navigation.editor?.view != nil }
    spin()
    let editor = n.navigation.editor!.view!
    let storage = editor.textStorage!
    precondition(LeafTheme.system.palette(.light) == .green && LeafTheme.system.palette(.dark) == .ink)
    let initialSelection = editor.selectedRange()
    for theme in [LeafTheme.paper,.blue,.ink,.green] {
        lib.theme = theme
        let palette = theme.palette(.light)
        waitFor("即时编辑配色 " + theme.name) {
            editor.backgroundColor == palette.color(palette.background) &&
            (storage.attribute(.foregroundColor,at:2,effectiveRange:nil) as? NSColor) == palette.color(palette.title)
        }
        precondition(n.navigation.editor?.view === editor && n.text == text && !n.dirty && initialSelection == editor.selectedRange())
        precondition(Library().theme == theme)
    }
    lib.theme = .system
    print("PASS  Instant editor themes & preference")
    let pos = (text as NSString).range(of:"粗体").location
    func size(_ i:Int)->Double {(storage.attribute(.font,at:i,effectiveRange:nil) as! NSFont).pointSize}
    print("style #,bold marker,bold",size(0),size(pos-2),size(pos))
    precondition(size(0)>20 && size(pos-2)<1)
    editor.setSelectedRange(NSRange(location:pos,length:0))
    spin()
    print("reveal",size(0),size(pos-2))
    precondition(size(0)<1 && size(pos-2)>10)
    precondition(storage.string == text)
    editor.insertText("输入🍃",replacementRange:editor.selectedRange())
    spin()
    precondition(n.text.contains("输入🍃粗体"))
    try n.write()
    precondition(tryString() == n.text)
    func tryString()->String {try! String(contentsOf:file,encoding:.utf8)}
    print("inline saved",n.text.count)
    let prior = n.text
    let cursor = editor.selectedRange()
    editor.setMarkedText("pinyin",selectedRange:NSRange(location:6,length:0),replacementRange:cursor)
    spin(0.08)
    precondition(editor.hasMarkedText())
    editor.insertText("拼音",replacementRange:NSRange(location:NSNotFound,length:0))
    spin()
    print("IME",n.text.contains("输入🍃拼音粗体"),!n.text.contains("pinyin"))
    precondition(n.text.contains("输入🍃拼音粗体") && !n.text.contains("pinyin"))
    let styleStart = Date()
    let long = String(repeating:prior,count:12)
    let temp = root.appendingPathComponent("压力测试.md")
    try Data(long.utf8).write(to:temp)
    let sample = try Note(temp)
    let textView = NSTextView()
    textView.string = long
    let formatter = Writing()
    textView.textStorage?.delegate = formatter
    formatter.apply(to:textView,note:sample,zoom:1)
    print("Large doc",sample.index.starts.count,"lines",Date().timeIntervalSince(styleStart))
    let typingStart = Date()
    for _ in 0..<5 {
        let prev = sample.index
        sample.text += "中"
        textView.textStorage!.mutableString.append("中")
        formatter.changed(prev,sample.index,storage:textView.textStorage)
        formatter.apply(to:textView,note:sample,zoom:1)
    }
    print("avg reindex and style",Date().timeIntervalSince(typingStart)/5)
    n.mode = .split
    let web = try requireWeb(n)
    func coordinate(_ expression:String) -> Double {
        evaluate(web,expression) as! Double
    }
    let handler = n.navigation.editor!
    precondition(coordinate("document.querySelectorAll('h2').length") == 20)
    precondition(coordinate("document.querySelectorAll('[data-pos]').length") > 0)
    n.navigation.jump(n.index.headings[9])
    waitFor("大纲跳转") { abs(coordinate("document.querySelectorAll('h2')[8].getBoundingClientRect().top")-20)<3 }
    let target = n.index.headings[14]
    handler.view!.enclosingScrollView!.contentView.scroll(to:NSPoint(x:0,y:handler.y(target.line)-20))
    waitFor("源码滚动到预览") {abs(coordinate("document.querySelectorAll('h2')[13].getBoundingClientRect().top")-20)<3}
    _ = coordinate("window.scrollTo(0,window.scrollY+document.querySelectorAll('h2')[4].getBoundingClientRect().top-20);1")
    let expected = handler.y(n.index.headings[5].line)-20
    waitFor("预览滚动到源码") {abs(handler.view!.visibleRect.minY - expected)<3}
    lib.sync = false
    spin()
    _ = coordinate("window.scrollTo(0,0);1")
    spin()
    precondition(abs(handler.view!.visibleRect.minY - expected)<3)
}

private func tabUndoTests(_ root:URL) throws {
    let a = root.appendingPathComponent("undo-a.md"), b = root.appendingPathComponent("undo-b.txt")
    let original = "hello 🍃 hello"
    for file in [a,b] {try Data(original.utf8).write(to:file)}
    let lib = Library()
    lib.open(a)
    let first = lib.current!
    first.mode = .source
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1050,height:620),styleMask:[.titled],backing:.buffered,defer:false)
    window.contentView = NSHostingView(rootView:Workspace(lib:lib))
    window.orderBack(nil)
    defer {window.orderOut(nil);lib.refresh.select(nil)}
    waitFor("编辑器 A"){first.navigation.editor?.initialized == true}
    lib.autoSaveSeconds = 0.12
    precondition(runAsync({await DocumentFind.replace("hello",with:"bye",in:first,all:true)}) == 2)
    waitFor("替换自动保存"){first.autoSaved}
    lib.open(b)
    let second = lib.current!
    second.mode = .edit
    waitFor("编辑器 B"){second.navigation.editor?.initialized == true}
    let editor = second.navigation.editor!.view!
    precondition(editor.undoManager !== first.history && editor.undoManager?.canUndo == false)
    editor.insertText("B",replacementRange:NSRange(location:0,length:0))
    spin()
    lib.activity.trim(lib,keep:1)
    lib.open(a)
    waitFor("切回 A"){first.navigation.editor?.initialized == true}
    first.navigation.editor!.view!.undoManager?.undo()
    waitFor("撤销后写回原文"){first.text == original && !first.dirty && (try? Data(contentsOf:a)) == Data(original.utf8)}
    precondition(second.text == "B"+original)
    lib.open(b)
    waitFor("切回 B"){second.navigation.editor?.initialized == true}
    second.navigation.editor!.view!.undoManager?.undo()
    spin()
    precondition(second.text == original)
    lib.open(a)
    waitFor("重做 A"){first.navigation.editor?.initialized == true}
    first.navigation.editor!.view!.undoManager?.redo()
    spin()
    precondition(first.text == "bye 🍃 bye" && second.text == original)
    let stale = runAsync {
        Task { @MainActor in first.navigation.editor!.view!.insertText("!",replacementRange:NSRange(location:0,length:0)) }
        return await DocumentFind.replace("bye",with:"C",in:first,all:true)
    }
    precondition(stale == nil && first.text == "!bye 🍃 bye")
    waitFor("保存后再切换"){!first.dirty}
    let switched = runAsync {
        Task { @MainActor in lib.open(b) }
        return await DocumentFind.replace("bye",with:"C",in:first,all:true)
    }
    precondition(switched == nil && first.text == "!bye 🍃 bye" && second.text == original)
    waitFor("回收前保留撤销"){first.detachedEditor != nil}
    lib.activity.trim(lib,keep:1,underPressure:true)
    precondition(!first.loaded && first.detachedEditor == nil && !first.history.canUndo)
    lib.open(a)
    waitFor("内存回收后重新打开"){first.navigation.editor?.initialized == true}
    precondition(first.text == "!bye 🍃 bye" && !first.dirty)
    print("PASS  Isolated undo and redo across tabs and autosave, stale replacement rejected")
}

private func formatTests(_ root:URL) throws {
    let file = root.appendingPathComponent("格式.md")
    let original = "标题🍃\n甲\n乙\n\n正文\n"
    try Note.encode(original,bom:true,crlf:true).write(to:file)
    let lib = Library()
    lib.open(file)
    let note = lib.current!
    note.mode = .edit
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:800,height:480),styleMask:[.titled],backing:.buffered,defer:false)
    window.contentView = NSHostingView(rootView:Document(lib:lib,note:note))
    window.orderBack(nil)
    defer {window.orderOut(nil)}
    waitFor("格式栏编辑器"){note.navigation.editor?.initialized == true}
    let view = note.navigation.editor!.view!
    view.setSelectedRange(NSRange(location:4,length:0))
    MarkdownFormat.heading(1).apply(to:note)
    spin(0.05)
    precondition(note.text == "# "+original && view.selectedRange().location == 6 && note.dirty)
    view.undoManager?.undo()
    spin(0.05)
    precondition(note.text == original && !note.dirty)
    view.undoManager?.redo()
    spin(0.05)
    MarkdownFormat.heading(2).apply(to:note)
    precondition(note.text == "## "+original && note.index.headings.first?.level == 2)
    view.setSelectedRange((note.text as NSString).range(of:"甲\n乙\n"))
    MarkdownFormat.bullet.apply(to:note)
    precondition(note.text.contains("\n- 甲\n- 乙\n\n正文"))
    MarkdownFormat.numbered.apply(to:note)
    precondition(note.text.contains("\n1. 甲\n2. 乙\n\n正文"))
    MarkdownFormat.numbered.apply(to:note)
    precondition(note.text == "## "+original)
    view.setSelectedRange((note.text as NSString).range(of:"标题🍃"))
    MarkdownFormat.bold.apply(to:note)
    precondition(note.text.hasPrefix("## **标题🍃**"))
    MarkdownFormat.italic.apply(to:note)
    precondition(note.text.hasPrefix("## ***标题🍃***"))
    MarkdownFormat.bold.apply(to:note)
    precondition(note.text.hasPrefix("## *标题🍃*"))
    MarkdownFormat.italic.apply(to:note)
    precondition(note.text == "## "+original)
    note.mode = .source
    waitFor("源码编辑器"){note.navigation.editor?.initialized == true && note.navigation.editor?.live == false}
    let source = note.navigation.editor!.view!
    source.setSelectedRange((note.text as NSString).range(of:"正文"))
    MarkdownFormat.codeBlock.apply(to:note)
    precondition(note.text.hasSuffix("\n```\n正文\n```\n") && (note.text as NSString).substring(with:source.selectedRange()) == "正文")
    source.setSelectedRange(NSRange(location:(note.text as NSString).length,length:0))
    MarkdownFormat.codeBlock.apply(to:note)
    source.insertText("swift🍃",replacementRange:source.selectedRange())
    precondition(note.text.hasSuffix("\n```\nswift🍃\n```"))
    source.setSelectedRange((note.text as NSString).range(of:"```\nswift🍃\n```"))
    MarkdownFormat.codeBlock.apply(to:note)
    precondition(note.text.hasSuffix("\n````\n```\nswift🍃\n```\n````"))
    note.mode = .split
    let web = try requireWeb(note)
    source.setSelectedRange((note.text as NSString).range(of:"甲"))
    MarkdownFormat.quote.apply(to:note)
    waitFor("分屏格式预览"){evaluate(web,"!!document.querySelector('blockquote')") as? Bool == true}
    try note.write()
    let bytes = try Data(contentsOf:file)
    precondition(!note.dirty && bytes == Note.encode(note.text,bom:true,crlf:true))
    print("PASS  Markdown toolbar, Unicode, line selection, undo/redo, split preview and save")
}

private func longHTMLTests(_ root:URL) throws {
    let file = root.appendingPathComponent("超长行.html")
    let long = String(repeating:"a",count:8191)+"🍃ABC"+String(repeating:"中文",count:80000)
    let original = "<body><h1>测试</h1>\n<script type='application/json'>\n"+long+"\n</script>\n<h2>尾部</h2>\n"
    try Note.encode(original,bom:true,crlf:true).write(to:file)
    let note = try Note(file)
    note.mode = .split
    let lib = Library()
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:960,height:600),styleMask:[.titled,.resizable],backing:.buffered,defer:false)
    window.contentView = NSHostingView(rootView:Document(lib:lib,note:note))
    window.orderBack(nil)
    defer {window.orderOut(nil)}
    let web = try requireWeb(note)
    waitFor("超长 HTML 分屏"){note.navigation.editor?.initialized == true}
    let handler = note.navigation.editor!
    let view = handler.view as! HTMLSourceView
    precondition(view.segmented && view.layoutManager!.allowsNonContiguousLayout && !view.layoutManager!.backgroundLayoutEnabled)
    precondition(!note.dirty && evaluate(web,"document.querySelector('script').textContent.includes('🍃ABC')") as? Bool == true)
    window.setContentSize(NSSize(width:860,height:600))
    handler.jump(note.index.headings.last!)
    precondition(view.sourceSelection.location == (original as NSString).range(of:"<h2>").location)
    let word = "a🍃ABC"
    let hit = DocumentFind.match(word,in:original as NSString,selection:NSRange(location:0,length:0),backwards:false)!
    note.navigation.searchSelection = hit
    handler.revealSearch()
    precondition(view.sourceSelection == hit && view.selectedRange().length > hit.length)
    let board = NSPasteboard.withUniqueName()
    defer {board.releaseGlobally()}
    board.declareTypes([.string],owner:nil)
    precondition(view.writeSelection(to:board,type:.string) && board.string(forType:.string) == word)
    view.insertText("替换",replacementRange:view.selectedRange())
    spin(0.05)
    precondition(note.text == original.replacingOccurrences(of:word,with:"替换"))
    view.undoManager?.undo()
    spin(0.05)
    precondition(note.text == original && !note.dirty)
    let insertion = hit.location+3
    view.setSelectedRange(view.displayRange(NSRange(location:insertion,length:0)))
    let pasted = "真实\u{2029}段落\n"+String(repeating:"b",count:20000)
    board.setString(pasted,forType:.string)
    precondition(view.readSelection(from:board,type:.string))
    let expected = (original as NSString).replacingCharacters(in:NSRange(location:insertion,length:0),with:pasted)
    precondition(note.text == expected && view.sourceSelection.location == insertion+pasted.utf16.count)
    try note.write()
    let bytes = try Data(contentsOf:file)
    precondition(bytes == Note.encode(expected,bom:true,crlf:true))
    handler.reloadText()
    precondition(view.segmented && view.sourceText(NSRange(location:0,length:view.textStorage!.length)) == expected)
    precondition(runAsync({await DocumentFind.replace("h2",with:"h3",in:note,all:true)}) == 2)
    precondition(note.text == expected.replacingOccurrences(of:"h2",with:"h3") && view.segmented)
    spin(0.05)
    view.undoManager?.undo()
    spin(0.05)
    precondition(note.text == expected && !note.dirty && view.segmented)
    print("PASS  Long HTML split layout, navigation, search, clipboard, undo, byte-exact save and reload")
}
