import SwiftUI
import WebKit

func fileTests(_ root:URL) throws {
    try externalOpenTests(root.appendingPathComponent("外部打开",isDirectory:true))
    try trashItemTests(root.appendingPathComponent("移除文件",isDirectory:true))
    try treeOrderTests(root.appendingPathComponent("排序",isDirectory:true))
    let dir = root
    let fm = FileManager.default
    try fm.createDirectory(at:dir.appendingPathComponent("01 子文件夹"),withIntermediateDirectories:true)
    let library = Library()
    library.open(dir)
    for ext in ["md","html","txt"] {
        let url = dir.appendingPathComponent("回写测试."+ext)
        let content = "\u{FEFF}# 测试\r\n第二行\r\n"
        try Data(content.utf8).write(to:url)
        library.open(url)
        library.open(url)
        let note = library.current!
        precondition(note.text == "# 测试\n第二行\n")
        note.text += "第三行\n"
        try note.write()
        let actual = try Data(contentsOf:url)
        precondition(actual == Data((content+"第三行\r\n").utf8))
        note.text += "changed locally"
        try Data("external change".utf8).write(to:url)
        do { try note.write(); fatalError() } catch { print(ext,"conflict OK") }
        let kept = try Data(contentsOf:url)
        precondition(kept == Data("external change".utf8))
    }
    precondition(library.notes.count == 3)
    let entries = try Entry.children(dir)
    precondition(entries.first?.name == "01 子文件夹" && entries.count == 4)
    print("Folder, tabs, round-trip OK")
    let first = entries[0].url
    let second = first.appendingPathComponent("下一层",isDirectory:true)
    let third = second.appendingPathComponent("第三层",isDirectory:true)
    try fm.createDirectory(at:third,withIntermediateDirectories:true)
    let path:Set<URL> = [first,second,third]
    var tree = TreeListing(root:dir,expanded:path,generation:0,previous:TreeListing())
    precondition(tree.rows.map(\.depth) == [0,1,2,0,0,0] && tree.rows[2].hint != nil)
    let added = third.appendingPathComponent("新笔记.md")
    try Data("示例".utf8).write(to:added)
    tree = TreeListing(root:dir,expanded:path,generation:1,previous:tree)
    precondition(tree.rows[3].entry.url == added && tree.rows[3].depth == 3 && tree.rows[2].hint == nil)
    precondition(tree.rows.map(\.id) == [first,second,third,added] + entries.dropFirst().map(\.url))
    tree = TreeListing(root:dir,expanded:[],generation:1,previous:tree)
    precondition(tree.rows.map(\.id) == entries.map(\.url))
    try fm.removeItem(at:added)
    tree = TreeListing(root:dir,expanded:path,generation:1,previous:tree)
    precondition(tree.rows.count == 6 && tree.rows[2].hint != nil)
    print("PASS  Nested folders, refresh, collapse & reopen")
    let folderA = dir.appendingPathComponent("文档树",isDirectory:true)
    let folderB = dir.appendingPathComponent("文档树1",isDirectory:true)
    let child = folderA.appendingPathComponent("子目录",isDirectory:true)
    for folder in [child,folderB] {try fm.createDirectory(at:folder,withIntermediateDirectories:true)}
    let a = child.appendingPathComponent("记录.md"), b = folderB.appendingPathComponent("记录.md")
    for url in [a,b] {try Data("跨目录搜索".utf8).write(to:url)}
    let prefs = UserDefaults.standard
    prefs.removeObject(forKey:"leafFolders")
    prefs.removeObject(forKey:"lastFolder")
    prefs.set(folderA.path,forKey:"lastFolderPath")
    prefs.set([a.path],forKey:"lastTabs")
    prefs.set(a.path,forKey:"selectedTab")
    let group = Library()
    group.restoreFolder()
    precondition(group.roots == [folderA] && group.current?.url == a)
    group.addFolders([folderA,folderB,folderB])
    group.open(child)
    precondition(group.roots == [folderA,folderB,child] && group.contains(b))
    let found = try Matches.scan(roots:group.roots,query:"跨目录搜索",drafts:[:])
    precondition(found.hits.map(\.url) == [a,b])
    group.open(b)
    let reopened = Library()
    reopened.restoreFolder()
    precondition(reopened.roots == group.roots && reopened.current?.url == b && reopened.notes.count == 2)
    let draft = group.current!
    draft.text += "未保存"
    group.removeFolder(folderB)
    precondition(!group.contains(b) && group.current === draft && draft.dirty && fm.fileExists(atPath:b.path))
    group.removeFolder(child)
    group.removeFolder(folderA)
    let empty = Library()
    empty.restoreFolder()
    precondition(empty.roots.isEmpty && empty.hasWorkspace && empty.notes.count == 2)
    precondition(FolderSidebar.width(125,available:1200,outline:false) == 170)
    precondition(FolderSidebar.width(385,available:1200,outline:true) == 385)
    precondition(FolderSidebar.width(520,available:800,outline:true) == 224)
    print("PASS  Sidebar width, folder migration, deduplication, search, removal & restore")
    let formats = dir.appendingPathComponent("新格式",isDirectory:true)
    try fm.createDirectory(at:formats,withIntermediateDirectories:true)
    let plist = try Data(contentsOf:URL(fileURLWithPath:"Sources/App/Info.plist"))
    let info = try PropertyListSerialization.propertyList(from:plist,format:nil) as! [String:Any]
    let types = info["CFBundleDocumentTypes"] as! [[String:Any]]
    var declared = Set<String>()
    for type in types {
        let role = type["CFBundleTypeRole"] as! String
        for ext in type["CFBundleTypeExtensions"] as! [String] {
            let file = formats.appendingPathComponent("文件." + ext.uppercased())
            precondition(declared.insert(ext).inserted && Kind(file)?.editable == (role == "Editor"))
        }
    }
    precondition(declared == Set(Kind.extensions.values.flatMap {$0.split(separator:" ").map(String.init)}))
    let mixed = Library()
    mixed.open(formats)
    for ext in ["JSON","log","sql","yaml","xml","java","py","js","csv","tsv"] {
        let file = formats.appendingPathComponent("样例." + ext)
        let data = Data("\u{FEFF}原文\r\n".utf8)
        try data.write(to:file)
        let note = try Note(file)
        note.text += "第二行\n"
        try note.write()
        let bytes = try Data(contentsOf:file)
        precondition(bytes == data + Data("第二行\r\n".utf8))
    }
    let json = formats.appendingPathComponent("样例.JSON")
    mixed.open(json)
    let binary = Data([0,255,0,12])
    for ext in ["PDF","png","JPG","docx","xlsx","pptx","rtf"] {
        let file = formats.appendingPathComponent("只读." + ext)
        try binary.write(to:file)
        let note = try Note(file)
        precondition(!note.kind.editable && note.text.isEmpty && !note.dirty)
        note.text = "禁止回写"
        do {try note.write(); fatalError("只读文件不能保存")} catch {}
        let kept = try Data(contentsOf:file)
        precondition(kept == binary)
    }
    let byName = try Matches.scan(roots:[formats],query:"只读",drafts:[:])
    precondition(byName.hits.count == 7 && byName.skipped == 0 && byName.hits.allSatisfy {$0.line == 0})
    let byBody = try Matches.scan(roots:[formats],query:"第二行",drafts:[:])
    precondition(byBody.hits.count == 10 && byBody.hits.allSatisfy {$0.line == 2})
    mixed.follow("只读.PDF",from:mixed.current!)
    precondition(mixed.current?.kind == .pdf && mixed.current?.mode == .read)
    let session = Library()
    session.restoreFolder()
    precondition(session.notes.map(\.kind) == [.code,.pdf] && session.current?.kind == .pdf)
    precondition(Kind(formats.appendingPathComponent("不支持.bin")) == nil)
    print("PASS  File associations, UTF-8 editing, read-only protection, search, links & mixed tabs")
    let invalid = first.appendingPathComponent("错误编码.txt")
    try Data([0xff,0xfe,0x00]).write(to:invalid)
    do { _ = try Note(invalid); fatalError() } catch { print("invalid UTF-8 rejected") }


    let source = "# Leaf\n\n**文本**\n\n|条目|值|\n|-|-|\n|a|b|\n\n<script>alert(1)</script>"
    let body = quickPage(source).components(separatedBy:"</style>").last!

    precondition(body.contains("<h1>Leaf</h1>") && body.contains("<strong>文本</strong>") && body.contains("<table>") && !body.contains("<script>"))
}

private func trashItemTests(_ root:URL) throws {
    let fm = FileManager.default
    let folder = root.appendingPathComponent("其他",isDirectory:true)
    try fm.createDirectory(at:folder,withIntermediateDirectories:true)
    defer {try? fm.removeItem(at:root)}
    let file = root.appendingPathComponent("记录.md")
    let other = folder.appendingPathComponent(file.lastPathComponent)
    let link = root.appendingPathComponent("链接.md")
    let pdf = root.appendingPathComponent("附件.pdf")
    for url in [file,other,pdf] {try Data("原文".utf8).write(to:url)}
    try fm.createSymbolicLink(at:link,withDestinationURL:file)
    let lib = Library()
    lib.addFolders([root])
    lib.open(file)
    lib.close(lib.tabs[0])
    lib.open([file,other])
    let note = lib.notes[0], keep = lib.notes[1]
    lib.pin(lib.tabs[0])
    lib.toggleFavorite(file)
    lib.toggleTreePin(file)
    let version = lib.generation
    func blocked(_ url:URL,confirm:()->Bool = {fatalError("无效文件或草稿不应进入确认")}) {
        do {
            try lib.trashItem(url,confirm:confirm,move:{_ in fatalError("不应移走文件")})
            fatalError("应提示用户")
        } catch {}
    }
    blocked(URL(fileURLWithPath:"/",isDirectory:true))
    blocked(fm.homeDirectoryForCurrentUser)
    blocked(link)
    blocked(root.appendingPathComponent("不存在.md"))
    note.text += "草稿"
    blocked(file)
    precondition(note.dirty && note.text.hasSuffix("草稿"))
    note.text = "原文"
    blocked(file) {note.text = "确认时继续编辑";return true}
    note.text = "原文"
    blocked(file) {try! Data("其他应用替换了文件".utf8).write(to:file,options:.atomic);return true}
    try lib.trashItem(file,confirm:{false},move:{_ in fatalError("取消后不应移走文件")})
    do {
        try lib.trashItem(file,confirm:{true},move:{_ in throw CocoaError(.fileWriteNoPermission)})
        fatalError("操作失败后应提示")
    } catch let error as CocoaError {precondition(error.code == .fileWriteNoPermission)}
    precondition(lib.generation == version && lib.current === keep && lib.notes.count == 2)
    precondition(lib.treePins.contains(file.path) && lib.favorites == [file] && lib.pinned.contains(note.id))
    precondition(fm.fileExists(atPath:file.path) && lib.closed.count == 1)
    // Keep simulated moves inside the disposable test directory.
    func move(_ url:URL) throws {try fm.moveItem(at:url,to:folder.appendingPathComponent(UUID().uuidString))}
    try lib.trashItem(file,confirm:{true},move:move)
    precondition(lib.generation == version+1 && lib.current === keep && lib.notes.count == 1)
    precondition(lib.closed.isEmpty && lib.positions[file.path] == nil && lib.pinned.isEmpty)
    precondition(!fm.fileExists(atPath:file.path) && fm.fileExists(atPath:other.path))
    let restored = Library()
    restored.restoreFolder()
    precondition(restored.notes.map(\.url) == [other] && restored.missing.isEmpty)
    precondition(restored.treePins.isEmpty && restored.favorites.isEmpty && restored.positions[file.path] == nil)
    try lib.trashItem(pdf,confirm:{true},move:move)
    precondition(!fm.fileExists(atPath:pdf.path) && lib.current === keep)
    try lib.trashItem(other,confirm:{true},move:move)
    precondition(lib.tabs.isEmpty && lib.selected == nil && lib.closed.isEmpty)
    print("PASS  Trash confirmation, drafts, replacement, errors, pins, favorites and session cleanup")

    let target = root.appendingPathComponent("资料",isDirectory:true)
    let nested = target.appendingPathComponent("子目录",isDirectory:true)
    let sibling = root.appendingPathComponent("资料备份",isDirectory:true)
    for dir in [nested,sibling] {try fm.createDirectory(at:dir,withIntermediateDirectories:true)}
    let first = target.appendingPathComponent("笔记.md")
    let child = nested.appendingPathComponent("记录.txt")
    let saved = sibling.appendingPathComponent("笔记.md")
    for url in [first,child,saved] {try Data("原文".utf8).write(to:url)}
    lib.addFolders([target,nested])
    lib.open([first,child,saved])
    lib.pin(lib.tabs[0])
    lib.expanded[root] = [target,nested,sibling]
    lib.collapsed.insert(nested)
    for url in [target,child,saved] {lib.toggleFavorite(url);lib.toggleTreePin(url)}
    let draft = lib.notes[1]
    draft.text += "草稿"
    blocked(target)
    draft.text = "原文"
    blocked(target) {draft.text += "草稿";return true}
    draft.text = "原文"
    try lib.trashItem(target,confirm:{false},move:{_ in fatalError("不应移走目录")})
    precondition(lib.notes.count == 3 && fm.fileExists(atPath:child.path))
    try lib.trashItem(target,confirm:{true},move:move)
    precondition(!fm.fileExists(atPath:target.path) && fm.fileExists(atPath:saved.path))
    precondition(lib.roots == [root] && lib.expanded[root] == [sibling] && lib.collapsed.isEmpty)
    precondition(lib.notes.map(\.url) == [saved] && lib.current?.url == saved && lib.closed.isEmpty)
    let reopened = Library()
    reopened.restoreFolder()
    precondition(reopened.roots == [root] && reopened.notes.map(\.url) == [saved])
    precondition(reopened.favorites == [saved] && reopened.treePins == [saved.path])
    precondition(reopened.positions[child.path] == nil && reopened.pinned.isEmpty && reopened.missing.isEmpty)
    try reopened.trashItem(sibling,confirm:{true},move:move)
    precondition(reopened.tabs.isEmpty && reopened.favorites.isEmpty && reopened.treePins.isEmpty)
    print("PASS  Folder trash, nested drafts and roots, similar names, tabs and restored workspace")
}

private func treeOrderTests(_ root:URL) throws {
    let fm = FileManager.default
    let home = root.appendingPathComponent("00 首页.html")
    let folder = root.appendingPathComponent("2 目录",isDirectory:true)
    let file = root.appendingPathComponent("10 笔记.md")
    let child = folder.appendingPathComponent(file.lastPathComponent)
    let index = folder.appendingPathComponent("01 目录.md")
    try fm.createDirectory(at:folder,withIntermediateDirectories:true)
    defer {try? fm.removeItem(at:root)}
    for url in [home,file,child,index] {try Data("test".utf8).write(to:url)}
    let lib = Library()
    lib.addFolders([root,folder])
    var tree = TreeListing()
    func check(_ expected:[URL],_ sort:TreeOrder.Sort = .name,foldersFirst:Bool = false) {
        tree = TreeListing(root:root,expanded:[folder],generation:0,previous:tree,pins:lib.treePins,
                           order:TreeOrder(sort:sort,foldersFirst:foldersFirst))
        precondition(tree.rows.map(\.id) == expected)
    }
    check([home,folder,index,child,file])
    check([file,folder,child,index,home],.reverseName)
    check([folder,child,index,file,home],.reverseName,foldersFirst:true)
    let now = Date()
    for (i,url) in [folder,home,file,index,child].enumerated() {
        try fm.setAttributes([.creationDate:now.addingTimeInterval(Double(i*60-3600))],ofItemAtPath:url.path)
    }
    for (i,url) in [file,folder,home,child,index].enumerated() {
        try fm.setAttributes([.modificationDate:now.addingTimeInterval(Double(i*60-600))],ofItemAtPath:url.path)
    }
    check([home,folder,index,child,file],.newest)
    check([file,folder,child,index,home],.oldest)
    check([file,home,folder,child,index],.created)
    let tie = now.addingTimeInterval(-60)
    for url in [file,home] {try fm.setAttributes([.modificationDate:tie],ofItemAtPath:url.path)}
    check([home,file,folder,index,child],.newest)
    lib.toggleTreePin(file)
    check([file,folder,index,child,home],.newest,foldersFirst:true)
    check([file,home,folder,index,child])
    lib.toggleTreePin(folder)
    lib.toggleTreePin(child)
    check([folder,child,index,file,home])
    check([file,folder,child,index,home],.reverseName)
    check([folder,child,index,file,home],.reverseName,foldersFirst:true)
    check([folder,child,index,file,home])
    precondition(lib.sidebarRoots == [folder,root] && lib.roots == [root,folder])
    precondition(lib.favorites.isEmpty && lib.pinned.isEmpty)
    let restored = Library()
    precondition(restored.treePins == lib.treePins)
    let fresh = TreeListing(root:root,expanded:[folder],generation:1,previous:tree,pins:restored.treePins)
    precondition(fresh.rows.map(\.id) == tree.rows.map(\.id))
    for url in [folder,file,child] {lib.toggleTreePin(url)}
    check([home,folder,index,child,file])
    precondition(Library().treePins.isEmpty && lib.sidebarRoots == lib.roots)
    print("PASS  Five tree orders, date ties, folders first, nested and root pins, cache, persistence and unpin")
}

private func externalOpenTests(_ folder:URL) throws {
    let fm = FileManager.default
    try fm.createDirectory(at:folder,withIntermediateDirectories:true)
    defer {try? fm.removeItem(at:folder)}
    let lib = Library()
    let html = folder.appendingPathComponent("测试 1.html"), pdf = folder.appendingPathComponent("附件.pdf")
    try Data("原文".utf8).write(to:html)
    try Data("%PDF-".utf8).write(to:pdf)
    lib.open([html,pdf])
    let note = lib.notes[0]
    let leaf = Bundle(url:URL(fileURLWithPath:"build/Leaf.app"))!.bundleIdentifier!
    let menu = lib.applicationMenu(html,excluding:leaf)
    let choices = menu.items.compactMap {$0.representedObject as? (URL,URL?)}
    precondition(!choices.isEmpty && choices.allSatisfy {$0.0 == html} && choices.last!.1 == nil)
    let ids = choices.compactMap {$0.1.flatMap {Bundle(url:$0)?.bundleIdentifier}}
    precondition(!ids.contains(leaf) && ids.count == Set(ids).count)
    if let browser = Library.defaultBrowser {precondition(choices.first?.1 == browser)}
    let attachment = try lib.externalFile(pdf) {_ in fatalError("只读文件不应提示保存")}
    precondition(attachment == pdf)
    note.text = "新内容"
    try Library.openDirectory(html) {file,root in file == html.path && root == folder.path}
    try Library.openDirectory(folder) {file,root in file == nil && root == folder.path}
    do {try Library.openDirectory(pdf) {_,_ in false}; fatalError("未提示访达打开失败")} catch {}
    let cancel = try lib.externalFile(html) {_ in 1}
    let disk = try lib.externalFile(html) {_ in 2}
    let original = try Data(contentsOf:html)
    precondition(cancel == nil && disk == html && note.dirty && original == Data("原文".utf8))
    let saved = try lib.externalFile(html) {_ in 0}
    let updated = try Data(contentsOf:html)
    precondition(saved == html && !note.dirty && updated == Data("新内容".utf8))
    note.text = "草稿"
    try Data("外部修改".utf8).write(to:html)
    do { _ = try lib.externalFile(html) {_ in 0}; fatalError("未阻止冲突保存") } catch {}
    let unchanged = try Data(contentsOf:html)
    precondition(unchanged == Data("外部修改".utf8) && note.dirty)
    try fm.removeItem(at:html)
    do {try Library.openDirectory(html) {_,_ in fatalError("不应请求访达打开缺失文件")}; fatalError("未提示文件缺失")} catch {}
    for url in [html,folder] {
        do { _ = try lib.externalFile(url) {_ in 2}; fatalError("未阻止无效文件") } catch {}
    }
    precondition(lib.current?.url == pdf && lib.notes.count == 2 && note.text == "草稿")
    print("PASS  External apps, browser priority, draft choices, save conflicts and missing files")
}
