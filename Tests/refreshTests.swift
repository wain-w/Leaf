import SwiftUI
import WebKit

func refreshTests(_ root:URL) throws {
    let file = root.appendingPathComponent("笔记.md")
    let page = root.appendingPathComponent("导航.html")
    let script = root.appendingPathComponent("data.js")
    let image = root.appendingPathComponent("图片.png")
    let html = """
    <div style="height:900px"></div><h2>目标</h2><div style="height:1300px"></div>
    <script src="data.js"></script><script>document.title += location.hash</script>
    """
    try Data("原文".utf8).write(to:file)
    try Data(html.utf8).write(to:page)
    try Data("document.title='初始'".utf8).write(to:script)
    let png = try Data(contentsOf:URL(fileURLWithPath:"Tests/Fixture.png"))
    try png.write(to:image)
    let lib = Library()
    lib.open(file)
    let note = lib.current!
    note.mode = .split
    note.zoom = 1.1
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1100,height:620),styleMask:[.titled],backing:.buffered,defer:false)
    window.contentView = NSHostingView(rootView:Workspace(lib:lib))
    window.orderBack(nil)
    defer {window.orderOut(nil);lib.refresh.select(nil)}
    let web = try requireWeb(note)
    let editor = note.navigation.editor!.view!
    editor.setSelectedRange(NSRange(location:1,length:0))
    for i in 1...6 {
        try Data("版本 \(i)".utf8).write(to:file,options:.atomic)
        spin(0.03)
    }
    waitFor("原子替换和连续保存") {note.text == "版本 6" && editor.string == note.text}
    precondition(!note.dirty && note.reloadID == 1 && note.mode == .split && note.zoom == 1.1)
    precondition(editor.selectedRange().location == 1)
    waitFor("同步分屏预览") {evaluate(web,"document.body.innerText.includes('版本 6')") as? Bool == true}
    try Data("\u{feff}# 修改\r\n正文".utf8).write(to:file)
    waitFor("替换后继续监听原地写入") {note.text == "# 修改\n正文"}
    precondition(note.index.headings.first?.title == "修改")
    editor.insertText("新增",replacementRange:NSRange(location:0,length:0))
    try note.write()
    let saved = try Data(contentsOf:file)
    precondition(saved == Data("\u{feff}新增# 修改\r\n正文".utf8))
    let reloads = note.reloadID
    spin(0.65)
    precondition(!note.dirty && note.reloadID == reloads && note.notice == nil)
    editor.insertText("草稿",replacementRange:NSRange(location:0,length:0))
    let draft = note.text
    try Data("外部".utf8).write(to:file,options:.atomic)
    waitFor("冲突提示") {note.notice == .conflict}
    lib.refresh.keepDraft(note)
    precondition(note.text == draft && note.dirty && note.notice == nil)
    do {try note.write(); fatalError("不应覆盖磁盘")} catch {}
    lib.refresh.reload(note){false}
    spin()
    precondition(note.text == draft && editor.string == draft)
    lib.refresh.reload(note){true}
    editor.insertText("后续输入",replacementRange:NSRange(location:0,length:0))
    waitFor("确认之后的新编辑必须保留") {note.notice == .conflict}
    precondition(note.dirty && note.text.hasPrefix("后续输入"))
    lib.refresh.reload(note){true}
    waitFor("确认后丢弃草稿") {note.text == "外部" && editor.string == note.text && !note.dirty}
    try FileManager.default.removeItem(at:file)
    waitFor("文件移走") {note.notice != nil}
    precondition(note.text == "外部")
    try Data([0xff,0xff]).write(to:file)
    spin(0.65)
    precondition(note.notice != nil && note.text == "外部")
    try Data("恢复".utf8).write(to:file,options:.atomic)
    waitFor("文件重新出现") {note.text == "恢复" && note.notice == nil}
    print("PASS  Debounce, atomic saves, split editor, encoding, drafts, missing and invalid files")
    lib.open(page)
    let article = lib.current!
    let initialRevision = article.revision
    let preview = try requireWeb(article)
    try Data("后台更新".utf8).write(to:file)
    _ = evaluate(preview,"location.hash='browse';scrollTo(0,935);1")
    waitFor("滚动记录") {article.readOffset > 920}
    try Data("document.title='更新'".utf8).write(to:script)
    lib.reload(.file(article))
    waitFor("手动刷新脚本并恢复 HTML 路由") {
        preview.title == "更新#browse" && evaluate(preview,"scrollY>920") as? Bool == true
    }
    precondition(article.revision == initialRevision)
    try Data(html.replacingOccurrences(of:"900px",with:"1150px").appending("<p>追加正文</p>").utf8).write(to:page,options:.atomic)
    waitFor("HTML 更新保持原章节") {
        article.navigation.preview?.ready == true && evaluate(preview,"location.hash==='#browse' && document.body.innerText.includes('追加正文') && Math.abs(scrollY-1185)<4") as? Bool == true
    }
    precondition(note.text == "恢复" && lib.tabs.count == 2)
    lib.current = note
    waitFor("激活后台标签再刷新") {note.text == "后台更新"}
    lib.open(image)
    let attachment = lib.current!
    spin()
    try png.write(to:image,options:.atomic)
    waitFor("快速预览更新") {attachment.reloadID > 0}
    precondition(!attachment.dirty && attachment.text.isEmpty)
    print("PASS  HTML route, resources, chapter, background tab and Quick Look refresh")
}
