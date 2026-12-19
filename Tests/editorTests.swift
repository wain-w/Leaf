import SwiftUI
import WebKit

func editorTests(_ root:URL) throws {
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
    precondition(next.root?.path == lib.root?.path && next.current?.text == text)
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
