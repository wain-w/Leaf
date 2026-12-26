import SwiftUI
import WebKit

func lifecycleTests(_ root:URL) throws {
    let files = (0..<50).map {root.appendingPathComponent("page-\($0).md")}
    for file in files {try Data("# 原文\n\n123456".utf8).write(to:file)}
    let lib = Library()
    lib.open(files)
    precondition(lib.notes.filter(\.loaded).count == 1 && lib.current?.url == files.last)
    let last = lib.current!
    last.mode = .source
    last.zoom = 1.4
    last.selection = NSRange(location:5,length:0)
    lib.rememberTabs()
    let saved = Library()
    saved.restoreFolder()
    precondition(saved.notes.count == 50 && saved.notes.filter(\.loaded).count == 1)
    precondition(saved.current?.url == files.last && saved.current?.selection.location == 5)
    lib.current = lib.notes[1]
    lib.current!.text = "草稿"
    lib.current = lib.notes[2]
    lib.pin(lib.tabs[2])
    let pinned = lib.current!
    lib.current = lib.notes[4]
    let selected = lib.current!
    lib.activity.trim(lib,keep:1)
    precondition(!last.loaded && last.original.isEmpty && last.index.headings.isEmpty)
    precondition(pinned.loaded && selected.loaded && lib.notes.filter(\.loaded).count == 3)
    try Data("短".utf8).write(to:files.last!,options:.atomic)
    lib.current = last
    precondition(last.loaded && last.text == "短" && last.selection.location == 1 && last.zoom == 1.4 && last.mode == .source)
    precondition(lib.notes.first(where:{$0.dirty})?.text == "草稿")
    let invalid = lib.notes[7]
    try Data([0xFF,0x00]).write(to:invalid.url)
    lib.current = invalid
    precondition(!invalid.loaded && invalid.notice != nil && !invalid.dirty)
    try Data("恢复".utf8).write(to:invalid.url)
    lib.refresh.select(invalid)
    waitFor("延迟读取失败后恢复") {invalid.loaded && invalid.text == "恢复"}
    lib.refresh.select(nil)
    print("PASS  Lazy batch and restore, pressure eviction, pinned notes, cursors, protected drafts and invalid files")

    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:850,height:500),styleMask:[.titled],backing:.buffered,defer:false)
    defer {window.orderOut(nil)}
    let note = try Note(files[3])
    let key = RenderCache.key(note,positions:false)
    window.contentView = NSHostingView(rootView:Preview(note:note,zoom:1))
    window.orderBack(nil)
    let view = try requireWeb(note)
    precondition(RenderCache.get(key)?.contains("原文") == true && RenderCache.get(RenderCache.key(note,positions:true)) == nil)
    for i in 0..<25 {note.text = "# value \(i)"}
    waitFor("仅渲染最后一次修改") {evaluate(view,"document.body?.innerText.includes('value 24')") as? Bool == true}
    precondition(key != RenderCache.key(note,positions:false))
    let updated = RenderCache.key(note,positions:false)
    precondition(RenderCache.get(updated) != nil)
    note.reloadID += 1
    precondition(updated != RenderCache.key(note,positions:false))
    RenderCache.clear()
    precondition(RenderCache.get(updated) == nil)
    let job = RenderJob()
    job.cancel()
    do {_ = try markdown("cancelled",positions:false,job:job);preconditionFailure()} catch is CancellationError {}
    print("PASS  Render cache, edit coalescing, reload and split isolation, cancellation")

    let form = root.appendingPathComponent("form.html")
    try Data("<input id='name'><script>document.title='before'</script>".utf8).write(to:form)
    let forms = Library()
    forms.open(form)
    let localForm = forms.current!
    window.contentView = NSHostingView(rootView:Workspace(lib:forms))
    window.makeKeyAndOrderFront(nil)
    let field = try requireWeb(localForm)
    _ = evaluate(field,"document.querySelector('input').focus();document.execCommand('insertText',false,'typed')")
    waitFor("保护本地表单") {forms.liveForms.contains(localForm.id)}
    localForm.mode = .edit
    spin()
    localForm.mode = .read
    spin()
    precondition(localForm.navigation.preview?.web === field && localForm.hasFormInput)
    localForm.mode = .split
    waitFor("挂载源码"){localForm.navigation.editor?.initialized == true}
    localForm.navigation.editor?.view?.insertText(" ",replacementRange:NSRange(location:0,length:0))
    spin(0.45)
    precondition(localForm.dirty && localForm.hasFormInput && evaluate(field,"document.querySelector('input').value") as? String == "typed")
    try localForm.write()
    localForm.mode = .read
    forms.open(files[2])
    _ = try requireWeb(forms.current!)
    forms.activity.trim(forms,keep:1)
    forms.current = localForm
    spin()
    precondition(localForm.navigation.preview?.web === field && evaluate(field,"document.querySelector('input').value") as? String == "typed")
    try Data("<title>updated</title><input>".utf8).write(to:form,options:.atomic)
    waitFor("暂停自动刷新"){localForm.notice == .formChanged}
    var asked = false
    forms.refresh.reload(localForm){asked = true;return false}
    precondition(asked && evaluate(field,"document.querySelector('input').value") as? String == "typed")
    _ = evaluate(field,"document.querySelector('input').select();document.execCommand('delete')")
    waitFor("清空后恢复刷新"){!localForm.hasFormInput && localForm.notice == nil && field.title == "updated"}
    _ = evaluate(field,"document.querySelector('input').focus();document.execCommand('insertText',false,'test')")
    waitFor("二次输入"){localForm.hasFormInput}
    localForm.text = "<input><script>document.title='resumed'</script>"
    spin(0.4)
    precondition(field.title == "updated")
    _ = evaluate(field,"document.querySelector('input').select();document.execCommand('delete')")
    waitFor("清空后刷新最新源码"){!localForm.hasFormInput && field.title == "resumed"}
    try localForm.write()
    // One cleared field must not release another frame's live input.
    try Data("<title>frames</title><input><iframe srcdoc='<input>'></iframe>".utf8).write(to:form,options:.atomic)
    waitFor("内嵌表单"){field.title == "frames" && !field.isLoading}
    _ = evaluate(field,"document.querySelector('input').focus();document.execCommand('insertText',false,'main')")
    _ = evaluate(field,"const sub = document.querySelector('iframe').contentDocument;sub.querySelector('input').focus();sub.execCommand('insertText',false,'inside')")
    waitFor("两个独立表单"){localForm.navigation.preview?.activeForms.count == 2}
    _ = evaluate(field,"document.querySelector('input').select();document.execCommand('delete')")
    waitFor("保留内嵌输入"){localForm.navigation.preview?.activeForms.count == 1 && localForm.hasFormInput}
    forms.refresh.reload(localForm){true}
    waitFor("确认刷新清除输入"){!localForm.hasFormInput && !field.isLoading}
    forms.open(files[2])
    spin()
    forms.activity.trim(forms,keep:1)
    waitFor("释放窗口和正文"){field.window == nil && !localForm.loaded}
    forms.close(.file(localForm))
    precondition(forms.liveForms.isEmpty)
    window.contentView = nil
    print("PASS  Local HTML input survives switching and memory cleanup")

    let local = URL(string:"http://127.0.0.1:0/example")!
    var session:WebSession!
    func render(_ body:String) {
        session.view.stopLoading()
        session.view.loadSimulatedRequest(URLRequest(url:local),responseHTML:"<title>ready</title><body>"+body)
        waitFor("模拟网页载入") {session.view.title == "ready" && !session.view.isLoading && !session.loading}
    }
    weak var previous:WKWebView?
    autoreleasepool {
        session = WebSession(local,sourceID:note.id)
        render("<p>plain</p>")
        previous = session.view
        session.sleepIfSafe {true}
        waitFor("网页休眠") {session.sleeping}
    }
    waitFor("旧网页释放") {previous == nil}
    session.resume()
    render("<form><input value='typed'></form>")
    session.sleepIfSafe {true}
    spin()
    precondition(!session.sleeping && evaluate(session.view,"document.querySelector('input').value") as? String == "typed")
    session.close()
    print("PASS  Web view release, resume and form retention")
}

func recoveryTests(_ root:URL) throws {
    func recover(_ path:URL,_ store:DraftStore,_ library:Library) throws {
        var result:Result<Void,Error>?
        Task { @MainActor in
            do {
                try await store.restore(store.read(path),from:path,in:library)
                result = .success(())
            } catch {result = .failure(error)}
        }
        waitFor("草稿恢复结果"){result != nil}
        try result!.get()
    }
    let dir = root.appendingPathComponent("recovery",isDirectory:true)
    let file = root.appendingPathComponent("草稿.md")
    let bytes = Data("\u{FEFF}first\r\nsecond".utf8)
    try bytes.write(to:file)
    let store = DraftStore(dir)
    let lib = Library(drafts:store)
    lib.open(file)
    let note = lib.current!
    note.text = "ignore"
    note.text = "甲\n乙"
    spin(1)
    let records = try DraftStore(dir).records()
    precondition(records.count == 1)
    let record = try store.read(records[0])
    precondition(record.bytes == Data("\u{FEFF}甲\r\n乙".utf8))
    let disk = try Data(contentsOf:file)
    precondition(disk == bytes)
    let second = DraftStore(dir)
    let restored = Library(drafts:second)
    restored.autoSaveSeconds = 0.1
    try Data("other".utf8).write(to:file)
    do {try recover(records[0],second,restored);preconditionFailure("changed disk accepted")} catch {}
    let changed = try Data(contentsOf:file)
    precondition(changed == Data("other".utf8))
    try FileManager.default.removeItem(at:file)
    do {try recover(records[0],second,restored);preconditionFailure("missing file accepted")} catch {}
    try bytes.write(to:file)
    try recover(records[0],second,restored)
    let recovered = restored.current!
    spin(0.2)
    precondition(recovered.dirty && recovered.text == "甲\n乙" && recovered.mode == .source)
    let unchanged = try Data(contentsOf:file)
    precondition(unchanged == bytes)
    try recovered.write()
    let result = try Data(contentsOf:file)
    let leftover = try second.records()
    precondition(result == record.bytes && leftover.isEmpty)
    recovered.text += "test"
    second.flush([recovered])
    recovered.text += "new"
    try second.disable([recovered])
    spin(0.9)
    let cleared = try second.records()
    precondition(cleared.isEmpty && recovered.dirty && !second.enabled)
    second.enable([recovered])
    second.flush([recovered])
    second.finish([recovered])
    let final = try second.records()
    precondition(final.isEmpty)
    let big = root.appendingPathComponent("large.log")
    var original = Data([239,187,191])
    original.append(Data(repeating:65,count:Int(Note.previewLimit)))
    original.append(Data("\r\n".utf8))
    try original.write(to:big)
    let editing = Library(drafts:store)
    editing.open(big)
    let source = editing.current!
    precondition(source.paged)
    Task { @MainActor in try await source.loadEntireFile() }
    waitFor("完整载入原件"){source.canEdit}
    source.text += "新内容\n"
    store.flush([source])
    _ = try store.records()
    let recovery = DraftStore(dir)
    let path = try recovery.records().first!
    var different = original
    different[4] = 66
    try different.write(to:big,options:.atomic)
    let app = Library(drafts:recovery)
    do {try recover(path,recovery,app);preconditionFailure("同大小外改不得恢复")} catch {}
    precondition(FileManager.default.fileExists(atPath:path.path))
    try original.write(to:big,options:.atomic)
    app.open(big)
    precondition(app.current!.paged)
    try recover(path,recovery,app)
    let full = app.current!
    let diskBefore = try Data(contentsOf:big)
    precondition(full.canEdit && full.dirty && full.text == source.text && diskBefore == original)
    try full.write()
    let bytesAfter = try Data(contentsOf:big)
    let afterSave = try recovery.records()
    precondition(bytesAfter == original + Data("新内容\r\n".utf8) && afterSave.isEmpty)
    print("PASS  Large draft recovery, same-size conflict, BOM/CRLF and explicit save")
    print("PASS  Crash record, BOM/CRLF, conflicts, missing source, explicit save, disable and cleanup")
}
