import SwiftUI
import WebKit

func readingTests(_ root:URL) throws {
    let fm = FileManager.default
    let group = root.appendingPathComponent("子目录",isDirectory:true)
    let extra = root.appendingPathComponent("资料",isDirectory:true)
    for dir in [group,extra] {try fm.createDirectory(at:dir,withIntermediateDirectories:true)}
    let a = group.appendingPathComponent("阅读计划.md")
    let b = extra.appendingPathComponent("阅读计划.md")
    let c = root.appendingPathComponent("LeafDemo.html")
    let d = root.appendingPathComponent("说明.txt")
    let content = "# 第一节\n\n🌱Leaf\n\n" + String(repeating:"一段正文。\n\n",count:100) + "第二次 LEAF\n"
    for url in [a,b,d,root.appendingPathComponent(".hidden.md"),root.appendingPathComponent("skip.bin")] {
        try Data(content.utf8).write(to:url)
    }
    try Data("<h1></h1><script>document.querySelector('h1').textContent='Leaf'</script><p style='height:3000px'>测试</p><p>Leaf</p>".utf8).write(to:c)
    let index = QuickOpen.collect(roots:[root,group],preferred:[a,group])
    precondition(index.first == a && index.count == 4 && Set(index) == [a,b,c,d])
    precondition(QuickOpen.matches(index,"阅计") == [a,b])
    precondition(QuickOpen.matches(index,"lfD") == [c])
    precondition(QuickOpen.matches(index,"计阅").isEmpty)
    let lib = Library()
    lib.clearRecents()
    lib.addFolders([root,extra])
    lib.open([a,b,c,b,d])
    precondition(lib.recentFiles == [d,b,c,a])
    precondition(lib.notes.map(\.url) == [a,b,c,d] && lib.current?.url == d)
    lib.toggleFavorite(a)
    lib.toggleFavorite(group)
    lib.collapsed = [root,extra]
    lib.locate(a)
    precondition(lib.revealTarget == a && lib.expanded[root] == [group] && lib.collapsed == [extra])
    let first = lib.tabs[0], second = lib.tabs[1]
    lib.pin(second)
    lib.moveTab(first.id,onto:second.id)
    precondition(lib.notes.map(\.url) == [b,a,c,d])
    lib.moveTab(lib.tabs[3].id,onto:first.id)
    precondition(lib.notes.map(\.url) == [b,d,a,c])
    lib.cycleTab(-1)
    precondition(lib.current?.url == b)
    lib.cycleTab(-1)
    precondition(lib.current?.url == c)
    second.note!.text += "未保存"
    lib.closeOthers(first,rightOnly:true)
    precondition(lib.notes.map(\.url) == [b,d,a] && lib.current?.url == a)
    lib.closeOthers(first,rightOnly:false)
    precondition(lib.notes.map(\.url) == [b,a] && second.note!.dirty)
    lib.reopen()
    precondition(lib.current?.url == d)
    lib.reopen()
    precondition(lib.current?.url == c)
    let html = lib.current!
    html.zoom = 1.2
    html.fitWidth = false
    lib.open(a)
    let n = lib.current!
    n.mode = .source
    n.zoom = 1.3
    n.selection = NSRange(location:14,length:0)
    n.editOffset.y = 250
    lib.open(c)
    lib.toggleFavorite(d)
    lib.notes.first {$0.url == d}!.zoom = 1.6
    lib.rememberTabs()
    let reopened = Library()
    reopened.restoreFolder()
    precondition(reopened.recentFiles == lib.recentFiles && reopened.recentFiles.first == c)
    reopened.clearRecents()
    precondition(Library().recentFiles.isEmpty && reopened.notes.count == 4)
    precondition(reopened.favorites == [a,group,d] && reopened.collapsed == [extra] && reopened.expanded[root] == [group])
    reopened.toggleFavorite(group)
    precondition(Library().favorites == [a,d] && fm.fileExists(atPath:group.path))
    precondition(reopened.notes.map(\.url) == [b,a,d,c] && reopened.pinned == [reopened.notes[0].id])
    precondition(reopened.notes[0].text == content && !reopened.notes[0].dirty)
    let recovered = reopened.current!
    precondition(recovered.url == c && !recovered.fitWidth && recovered.zoom == 1.2)
    let source = reopened.notes[1]
    precondition(source.mode == .source && source.zoom == 1.3 && source.selection.location == 14 && source.editOffset.y == 250)
    print("PASS  Quick open, favorites, tree, pinned tabs, reorder, close, reopen and per-file state")

    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1080,height:650),styleMask:[.titled,.resizable],backing:.buffered,defer:false)
    window.contentView = NSHostingView(rootView:Workspace(lib:reopened))
    window.orderBack(nil)
    defer {window.orderOut(nil)}
    let web = try requireWeb(recovered)
    precondition(evaluate(web,"document.querySelector('h1').textContent") as? String == "Leaf")
    func input(in view:NSView?) -> NSTextField? {
        if let field = view as? NSTextField,field.placeholderString == "在当前文档中查找" {return field}
        for child in view?.subviews ?? [] {if let field = input(in:child) {return field}}
        return nil
    }
    func search(_ text:String) {
        reopened.findFocus = UUID()
        waitFor("查找框") {input(in:window.contentView) != nil}
        let field = input(in:window.contentView)!
        field.stringValue = text
        NotificationCenter.default.post(name:NSControl.textDidChangeNotification,object:field)
        spin()
    }
    search("leaf")
    reopened.findStep += 1
    waitFor("阅读查找下一个") {evaluate(web,"window.scrollY > 1000") as? Bool == true}
    reopened.findStep -= 1
    waitFor("阅读查找上一个") {evaluate(web,"window.scrollY < 100") as? Bool == true}
    reopened.findFocus = nil
    spin()
    _ = evaluate(web,"window.scrollTo(0,930);1")
    waitFor("记录阅读位置") {abs(recovered.readOffset-930) < 2}
    let bookmark = recovered.readOffset
    reopened.open(a)
    waitFor("源码编辑器") {source.navigation.editor?.view != nil}
    let editor = source.navigation.editor!.view!
    spin()
    precondition(editor.selectedRange().location == 14)
    precondition(abs(editor.visibleRect.minY-250) < 3)
    editor.setSelectedRange(NSRange(location:0,length:0))
    search("Leaf")
    let text = content as NSString
    let firstHit = text.range(of:"Leaf"),lastHit = text.range(of:"LEAF")
    waitFor("源码查找") {editor.selectedRange() == firstHit}
    reopened.findStep += 1
    waitFor("下一个") {editor.selectedRange() == lastHit}
    reopened.findStep += 1
    waitFor("循环") {editor.selectedRange() == firstHit}
    reopened.findStep -= 1
    waitFor("上一个") {editor.selectedRange() == lastHit}
    reopened.showReplace = true
    spin()
    precondition(runAsync({await DocumentFind.replace("",with:"a",in:source,all:true)}) == 0)
    precondition(runAsync({await DocumentFind.replace("leaf",with:"",in:source,all:false)}) == 1)
    precondition(source.text == content.replacingOccurrences(of:"LEAF",with:""))
    spin(0.05)
    editor.undoManager?.undo()
    spin(0.05)
    precondition(source.text == content)
    precondition(runAsync({await DocumentFind.replace("leaf",with:"🌳$1",in:source,all:true)}) == 2)
    precondition(source.text == content.replacingOccurrences(of:"leaf",with:"🌳$1",options:.caseInsensitive))
    spin(0.05)
    editor.undoManager?.undo()
    spin(0.05)
    precondition(source.text == content && runAsync({await DocumentFind.replace("Leaf",with:"",in:recovered,all:true)}) == 0)
    precondition(!source.dirty && !recovered.dirty)
    reopened.open(c)
    precondition(reopened.findFocus == nil && !reopened.showReplace)
    let back = try requireWeb(recovered)
    waitFor("切换后恢复阅读位置") {evaluate(back,"Math.abs(scrollY-\(bookmark))<1.5") as? Bool == true}
    reopened.rememberTabs()
    try fm.removeItem(at:d)
    let restored = Library()
    restored.restoreFolder()
    precondition(restored.missing == [d] && restored.current?.url == c && restored.current?.readOffset == bookmark)
    window.contentView = NSHostingView(rootView:Workspace(lib:restored))
    let fresh = try requireWeb(restored.current!)
    spin()
    waitFor("重建工作区恢复位置") {evaluate(fresh,"Math.abs(scrollY-\(bookmark))<1.5") as? Bool == true}
    precondition(restored.current?.readOffset == bookmark)
    print("PASS  WebKit and source find, wrap, position after tab switch and session restore, missing file")

    // Scroll handlers should read cached positions even in a long document.
    let measurements = evaluate(fresh,"""
        (() => {
            const rect = Element.prototype.getBoundingClientRect;
            let reads = 0;
            Element.prototype.getBoundingClientRect = function() {reads++;return rect.call(this)};
            try {
                scrollTo(0,600);
                for (let i=0;i<10;i++) LeafScroll.report();
                return reads;
            } finally {Element.prototype.getBoundingClientRect = rect}
        })()
        """)
    precondition(measurements as? Int == 0)
    waitFor("滚动进度更新") {abs(restored.current!.readOffset-600) < 2}
    let moved = extra.appendingPathComponent("说明新路径.txt")
    try Data(content.utf8).write(to:moved)
    restored.reconnect(d,to:moved)
    precondition(restored.current?.zoom == 1.6 && restored.missing.isEmpty)
    let next = Library()
    next.restoreFolder()
    precondition(next.favorites == [a,moved] && next.current?.url == moved && next.missing.isEmpty)
    let movedNote = next.current!
    let before = movedNote.characterCount!
    movedNote.text += "👩‍💻"
    precondition(movedNote.characterCount == before+1 && movedNote.dirty)
    movedNote.text = content
    precondition(movedNote.characterCount == before && !movedNote.dirty)
    let unicode = root.appendingPathComponent("unicode.txt")
    try Data("éab".utf8).write(to:unicode)
    let exact = try Note(unicode)
    exact.text = "éac"
    precondition(exact.dirty)
    exact.text = "e\u{301}ab"
    precondition(exact.dirty)
    exact.text = "éab"
    precondition(!exact.dirty)
    let file = root.appendingPathComponent("换行.txt")
    try Data("\u{FEFF}🌱 命中\r\n第二次 命中\r\n".utf8).write(to:file)
    let hits = try Matches.scan(roots:[root,extra],query:"命中",drafts:[:]).hits
    let decoded = try Note(file)
    precondition(hits.map(\.line) == [1,2])
    precondition(hits.last!.range == (decoded.text as NSString).range(of:"命中",options:.backwards))
    next.query = "命中"
    next.visit(hits.last!)
    precondition(next.current?.selection == hits.last!.range)
    let limited = try Matches.scan(roots:[root],query:"命中",drafts:[file:String(repeating:"命中",count:501)])
    precondition(limited.limited && limited.hits.count == 500)
    print("PASS  Relocation, favorites, text counts, undo, BOM + CRLF search offsets and result limit")
    try next.createFolder("新资料",in:group)
    let folder = group.appendingPathComponent("新资料",isDirectory:true)
    precondition(next.revealTarget == folder && fm.fileExists(atPath:folder.path))
    for invalid in ["","..","../越界","新资料","a/b"] {
        precondition((try? next.createFolder(invalid,in:group)) == nil)
    }
    precondition(!fm.fileExists(atPath:root.appendingPathComponent("越界").path))
    let batch = Library()
    let files = (0..<14).map {folder.appendingPathComponent("\($0).txt")}
    for url in files {try Data("old".utf8).write(to:url)}
    batch.open(files)
    precondition(batch.recentFiles == Array(files.reversed().prefix(12)))
    for url in files.suffix(3) {batch.open(url);batch.current!.text = "new"}
    try Data("ext".utf8).write(to:files[12])
    let errors = runAsync {await batch.saveAll()}
    let values = try files.suffix(3).map {try String(contentsOf:$0,encoding:.utf8)}
    precondition(errors.count == 1 && errors[0].contains(files[12].path) && values == ["new","ext","new"])
    precondition(batch.notes.filter(\.dirty).map(\.url) == [files[12]])
    let movedFile = folder.appendingPathComponent("moved.txt")
    try fm.moveItem(at:files[5],to:movedFile)
    batch.reconnect(files[5],to:movedFile)
    precondition(!batch.recentFiles.contains(files[5]) && batch.recentFiles.first == movedFile)
    try fm.removeItem(at:files[6])
    runAsync {await batch.pruneRecents()}
    precondition(!batch.recentFiles.contains(files[6]) && Library().recentFiles == batch.recentFiles)
    try saveSafetyTests(folder)
    print("PASS  Replace and undo, recent files, create folder, save all with a disk conflict")
}

private func saveSafetyTests(_ root:URL) throws {
    let lib = Library()
    let file = root.appendingPathComponent("locked.txt")
    try Data("before".utf8).write(to:file)
    lib.open(file)
    let note = lib.current!
    note.text = "pending"
    let fm = FileManager.default
    try fm.setAttributes([.posixPermissions:0o444],ofItemAtPath:file.path)
    precondition((try? note.write()) == nil)
    precondition(runAsync({await lib.saveAll()}).count == 1)
    lib.autoSaveSeconds = 0.1
    note.scheduleAutoSave()
    waitFor("只读文件自动保存保护"){note.notice != nil}
    precondition(note.dirty && note.savedVersion == 0 && (try? Data(contentsOf:file)) == Data("before".utf8))
    try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
    let interrupted = runAsync {
        Task { @MainActor in note.text = "newer" }
        return await lib.saveAll()
    }
    precondition(interrupted.count == 1 && note.dirty && (try? Data(contentsOf:file)) == Data("before".utf8))
    precondition(runAsync({await lib.saveAll()}).isEmpty && !note.autoSaved && !note.dirty)
    precondition((try? Data(contentsOf:file)) == Data("newer".utf8))
    print("PASS  Read-only manual, batch and autosave, stale batch, recent path migration and pruning")
}
