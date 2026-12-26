import SwiftUI
import Combine

class App:NSObject,NSApplicationDelegate,NSWindowDelegate,NSMenuItemValidation,NSMenuDelegate {
    private var lib:Library!
    private var pending:[URL] = []
    var window:NSWindow!
    private var appearanceBinding:AnyCancellable?
    func applicationWillFinishLaunching(_ notification:Notification) {
        let main = NSMenu()
        func menu(_ name:String) -> NSMenu {
            let item = NSMenuItem()
            main.addItem(item)
            let m = NSMenu(title:name)
            item.submenu = m
            return m
        }
        func command(_ m:NSMenu,_ name:String,_ key:String,_ action:Selector,_ modifiers:NSEvent.ModifierFlags = .command) {
            let item = m.addItem(withTitle:name,action:action,keyEquivalent:key)
            item.keyEquivalentModifierMask = modifiers
        }
        let app = menu("Leaf")
        command(app,"关于 Leaf","",#selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        app.addItem(.separator())
        command(app,"隐藏 Leaf","h",#selector(NSApplication.hide(_:)))
        command(app,"退出 Leaf","q",#selector(NSApplication.terminate(_:)))
        let file = menu("文件")
        command(file,"新建…","n",#selector(newNote))
        command(file,"打开…","o",#selector(openFile))
        let recent = NSMenu(title:"打开最近使用的文件")
        recent.delegate = self
        file.addItem(withTitle:recent.title,action:nil,keyEquivalent:"").submenu = recent
        command(file,"快速打开…","p",#selector(quickOpen))
        command(file,"添加文件夹…","o",#selector(openFolder),[.command,.shift])
        file.addItem(.separator())
        command(file,"重新加载","r",#selector(reload))
        command(file,"保存","s",#selector(save))
        command(file,"全部保存","s",#selector(saveAll),[.control,.command])
        command(file,"存储副本…","s",#selector(copyNote),[.command,.shift])
        let autosave = NSMenu(title:"自动保存")
        file.addItem(withTitle:autosave.title,action:nil,keyEquivalent:"").submenu = autosave
        for seconds in [0,5,10,30] {
            let limit = Int(Library.maxAutoSaveDelay(Double(seconds)))
            let title = seconds == 0 ? "关闭" : "停止输入 \(seconds) 秒后（最长 \(limit) 秒）"
            autosave.addItem(withTitle:title,action:#selector(setAutoSave(_:)),keyEquivalent:"").tag = seconds
        }
        command(file,"自动备份未保存的编辑","",#selector(toggleDrafts))
        command(file,"恢复草稿…","",#selector(recoverDrafts))
        command(file,"用其他应用打开…","o",#selector(openExternal),[.command,.control])
        command(file,"在访达中显示","r",#selector(reveal),[.command,.shift])
        command(file,"关闭标签页","w",#selector(closeTab))
        command(file,"重新打开关闭的标签页","t",#selector(reopen),[.command,.shift])
        let edit = menu("编辑")
        for (name,key,selector) in [("撤销","z","undo:"),("重做","Z","redo:"),("剪切","x","cut:"),("拷贝","c","copy:"),("粘贴","v","paste:"),("全选","a","selectAll:")] {
            command(edit,name,key,NSSelectorFromString(selector))
        }
        edit.addItem(.separator())
        command(edit,"Markdown 加粗","b",#selector(bold))
        command(edit,"Markdown 斜体","i",#selector(italic))
        edit.addItem(.separator())
        command(edit,"在当前文档中查找…","f",#selector(findDocument))
        command(edit,"查找和替换…","f",#selector(findReplace),[.option,.command])
        command(edit,"查找下一个","g",#selector(findNext))
        command(edit,"查找上一个","g",#selector(findPrevious),[.command,.shift])
        command(edit,"在文件夹中查找","f",#selector(search),[.command,.shift])
        let view = menu("显示")
        command(view,"切换侧边栏","s",#selector(sidebar),[.command,.option])
        command(view,"主题","t",#selector(toggleThemes),[.command,.option])
        command(view,"文档大纲","o",#selector(toggleOutline),[.command,.option])
        command(view,"分屏同步滚动","l",#selector(toggleSync),[.command,.option])
        for (index,mode) in Mode.allCases.enumerated() {
            command(view,mode == .source ? "Markdown 源码" : mode == .edit ? "即时编辑" : mode.rawValue,String(index+1),#selector(switchMode(_:)))
            view.items.last?.tag = index
        }
        command(view,"放大","=",#selector(larger))
        command(view,"缩小","-",#selector(smaller))
        command(view,"实际大小","0",#selector(resetZoom))
        let win = menu("窗口")
        command(win,"下一个标签页","\t",#selector(nextTab),[.control])
        command(win,"上一个标签页","\t",#selector(previousTab),[.control,.shift])
        command(win,"最小化","m",#selector(NSWindow.miniaturize(_:)))
        NSApp.windowsMenu = win
        NSApp.mainMenu = main
    }
    func applicationDidFinishLaunching(_ notification:Notification) {
        let frame = NSScreen.main?.visibleFrame ?? NSRect(x:0,y:0,width:1260,height:850)
        let size = NSSize(width:min(1160,frame.width*0.9),height:min(790,frame.height*0.9))
        window = NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        window.title = "Leaf"
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView:ProgressView("正在恢复文档…").frame(maxWidth:.infinity,maxHeight:.infinity))
        window.setContentSize(size)
        window.contentMinSize = NSSize(width:800,height:460)
        window.center()
        window.setFrameAutosaveName("LeafMain")
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        // Bookmarks, file reads and indexing may block. Publish only the finished session.
        DispatchQueue.global(qos:.userInitiated).async {
            let workspace = Library(drafts:DraftStore.applicationStore())
            workspace.restoreFolder()
            DispatchQueue.main.async {self.show(workspace)}
        }
    }
    private func show(_ workspace:Library) {
        lib = workspace
        Task {await workspace.pruneRecents()}
        lib.autoSaveSeconds = UserDefaults.standard.object(forKey:"autoSaveSeconds") as? Double ?? 10
        appearanceBinding = lib.$theme.map { theme -> NSAppearance? in
            guard theme != .system else {return nil}
            return NSAppearance(named:theme.palette(.light).dark ? .darkAqua:.aqua)
        }.assign(to:\.appearance,on:window)
        window.contentView = NSHostingView(rootView:Workspace(lib:workspace))
        if !pending.isEmpty {workspace.open(pending);pending.removeAll()}
        DispatchQueue.main.async {self.reviewDrafts(atLaunch:true)}
        guard !workspace.hasWorkspace else {return}
        let fm = FileManager.default
        let samples = fm.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Leaf/示例笔记")
        let start = samples.appendingPathComponent("Leaf 1.2 体验.md")
        if let folder = Bundle.main.resourceURL?.appendingPathComponent("示例笔记") {
            if !fm.fileExists(atPath:samples.path) {
                try? fm.createDirectory(at:samples.deletingLastPathComponent(),withIntermediateDirectories:true)
                try? fm.copyItem(at:folder,to:samples)
            } else if !fm.fileExists(atPath:start.path) {
                try? fm.copyItem(at:folder.appendingPathComponent(start.lastPathComponent),to:start)
            }
        }
        if fm.fileExists(atPath:start.path) {workspace.open(start,sample:true)}
    }
    func application(_ application:NSApplication,open urls:[URL]) {
        let files = urls.filter(\.isFileURL)
        if let lib {lib.open(files)} else {pending.append(contentsOf:files)}
        window?.makeKeyAndOrderFront(nil)
    }
    func windowShouldClose(_ sender:NSWindow) -> Bool { NSApp.terminate(nil); return false }
    func windowDidMiniaturize(_ notification:Notification) {
        if let lib {lib.activity.trim(lib,keep:1)}
        RenderCache.clear()
    }
    func applicationDidResignActive(_ notification:Notification) {
        if let lib {lib.drafts?.flush(lib.notes)}
    }
    func applicationDidBecomeActive(_ notification:Notification) {
        if let lib {Task {await lib.pruneRecents()}}
    }
    func applicationWillTerminate(_ notification:Notification) {
        lib?.rememberTabs()
        if let lib {lib.drafts?.finish(lib.notes)}
    }
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        guard let lib else {return .terminateNow}
        return lib.notes.allSatisfy(lib.confirm) ? .terminateNow : .terminateCancel
    }
    func menuNeedsUpdate(_ menu:NSMenu) {
        guard let lib else {return}
        menu.removeAllItems()
        let files = lib.recentFiles
        for url in files {
            var title = url.lastPathComponent
            if files.contains(where:{$0 != url && $0.lastPathComponent == title}) {
                title += " — " + (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
            }
            let item = menu.addItem(withTitle:title,action:#selector(openRecent(_:)),keyEquivalent:"")
            item.representedObject = url
            item.toolTip = url.path
        }
        if files.isEmpty {menu.addItem(withTitle:"暂无最近文件",action:nil,keyEquivalent:"")}
        else {
            menu.addItem(.separator())
            menu.addItem(withTitle:"清除最近记录",action:#selector(clearRecents),keyEquivalent:"")
        }
    }
    func validateMenuItem(_ item:NSMenuItem) -> Bool {
        guard let lib else {return false}
        switch item.action {
        case #selector(setAutoSave(_:)):
            item.state = Double(item.tag) == lib.autoSaveSeconds ? .on : .off
            return true
        case #selector(toggleDrafts):
            item.state = lib.drafts?.enabled == true ? .on : .off
            return true
        case #selector(recoverDrafts): return !reviewingDrafts
        case #selector(saveAll): return !lib.savingAll && lib.notes.contains(where:\.dirty)
        case #selector(bold),#selector(italic):
            guard let note = lib.current,let editor = note.navigation.editor?.view else {return false}
            return note.kind == .md && note.canEdit && note.mode != .read && window.firstResponder === editor
        case #selector(findReplace):
            return lib.current?.canEdit == true && lib.current?.mode != .read
        case #selector(findDocument): return lib.current?.kind.searchable == true || lib.browser != nil
        case #selector(findPrevious), #selector(findNext): return lib.findFocus != nil
        case #selector(reload): return lib.selected != nil
        case #selector(reopen): return !lib.closed.isEmpty
        case #selector(nextTab), #selector(previousTab): return lib.tabs.count > 1
        case #selector(reveal), #selector(openExternal): return lib.current != nil
        case #selector(switchMode(_:)) where item.tag == Mode.allCases.firstIndex(of:.source): return lib.current?.kind == .md && lib.current?.canEdit == true
        case #selector(larger), #selector(smaller), #selector(resetZoom):
            return lib.current?.kind.searchable == true || lib.current?.nativeImage == true
        case #selector(toggleOutline): return lib.current?.hasOutline == true || lib.current?.kind == .pdf
        case #selector(toggleSync): return lib.current?.hasOutline == true && lib.current?.mode == .split
        case #selector(save), #selector(copyNote), #selector(switchMode(_:)): return lib.current?.canEdit == true
        default: return true
        }
    }
    @objc func setAutoSave(_ item:NSMenuItem) {
        lib.autoSaveSeconds = Double(item.tag)
        UserDefaults.standard.set(lib.autoSaveSeconds,forKey:"autoSaveSeconds")
    }
    @objc func toggleDrafts() {
        guard let drafts = lib.drafts else {return}
        if drafts.enabled {
            guard ask("关闭草稿备份并清理恢复文件？","将删除本机所有 Leaf 恢复草稿，包括尚未恢复的内容。已打开的编辑和原文件不受影响。",["取消","关闭并清理"]) == 1 else {return}
            do {try drafts.disable(lib.notes)} catch {showError(error)}
        } else {drafts.enable(lib.notes)}
        UserDefaults.standard.set(!drafts.enabled,forKey:"disableDrafts")
    }
    @objc func recoverDrafts() {reviewDrafts(atLaunch:false)}
    private var reviewingDrafts = false
    private func reviewDrafts(atLaunch:Bool) {
        guard !reviewingDrafts,let drafts = lib.drafts else {return}
        reviewingDrafts = true
        Task { @MainActor in
            defer {self.reviewingDrafts = false}
            await self.offerDrafts(drafts,atLaunch:atLaunch)
        }
    }
    @MainActor private func offerDrafts(_ drafts:DraftStore,atLaunch:Bool) async {
        do {
            let files = try drafts.records()
            if files.isEmpty && !atLaunch {_ = ask("没有待恢复的草稿","当前编辑中的文档可直接保存。")}
            for file in files {
                let draft:RecoveryDraft
                do {draft = try await readInBackground {try drafts.read(file)}}
                catch {
                    _ = ask("无法读取一份恢复草稿","已保留原始恢复文件，其他草稿仍可恢复。")
                    continue
                }
                guard drafts.enabled else {return}
                let warning = draft.bytes.count > Note.previewLimit ? "恢复将完整载入大文件，可能增加内存占用。" : ""
                let choice = ask("恢复「\(draft.url.lastPathComponent)」？",
                    "\(draft.url.path)\n\(draft.updated.formatted())\n恢复只会打开未保存的编辑。\(warning)选择稍后可从「文件 → 恢复草稿」继续。",["稍后","恢复","另存副本…","删除草稿"])
                switch choice {
                case 1:
                    do {try await drafts.restore(draft,from:file,in:lib)}
                    catch {showError(error)}
                case 2:
                    let save = NSSavePanel()
                    save.nameFieldStringValue = "恢复的 " + draft.url.lastPathComponent
                    guard save.runModal() == .OK, let url = save.url else {continue}
                    try draft.bytes.write(to:url,options:.withoutOverwriting)
                    try FileManager.default.removeItem(at:file)
                    lib.open(url)
                case 3:
                    if ask("永久删除此恢复草稿？",draft.url.lastPathComponent,["取消","删除"]) == 1 {
                        try FileManager.default.removeItem(at:file)
                    }
                default:return
                }
            }
        } catch {showError(error)}
    }
    @objc func newNote(){lib.create()}
    @objc func openFolder(){lib.choose(true)}
    @objc func openFile(){lib.choose(false)}
    @objc func openRecent(_ sender:NSMenuItem) {
        if let url = sender.representedObject as? URL {lib.open(url)}
    }
    @objc func clearRecents(){lib.clearRecents()}
    @objc func saveAll() {
        Task { @MainActor in
            let failures = await lib.saveAll()
            if !failures.isEmpty {
                _ = ask("\(failures.count) 个文件未保存，已保留编辑",failures.joined(separator:"\n\n"))
            }
        }
    }
    @objc func bold(){if let note = lib.current {MarkdownFormat.bold.apply(to:note)}}
    @objc func italic(){if let note = lib.current {MarkdownFormat.italic.apply(to:note)}}
    @objc func findReplace(){lib.showReplace = true;lib.findFocus = UUID()}
    @objc func save(){if let n = lib.current { lib.save(n) }}
    @objc func copyNote(){if let n = lib.current { lib.create(n) }}
    @objc func openExternal(){if let n = lib.current {lib.chooseApplication(n.url)}}
    @objc func reveal(){if let n = lib.current { NSWorkspace.shared.activateFileViewerSelecting([n.url]) }}
    @objc func closeTab(){
        if let tab = lib.selected {lib.close(tab)}
        else {window.performClose(nil)}
    }
    @objc func quickOpen(){lib.quickOpen = true}
    @objc func findDocument(){lib.findFocus = UUID()}
    @objc func findNext(){lib.findStep += 1}
    @objc func findPrevious(){lib.findStep -= 1}
    @objc func reload(){if let tab = lib.selected {lib.reload(tab)}}
    @objc func reopen(){lib.reopen()}
    @objc func nextTab(){lib.cycleTab(1)}
    @objc func previousTab(){lib.cycleTab(-1)}
    @objc func search(){lib.sidebar = true;lib.searchFocus = UUID()}
    @objc func sidebar(){lib.sidebar.toggle()}
    @objc func toggleThemes(){lib.showThemes.toggle()}
    @objc func toggleOutline(){if lib.current?.kind == .pdf {lib.current?.reader.sidebar.toggle()} else {lib.outline.toggle()}}
    @objc func toggleSync(){lib.sync.toggle()}
    @objc func switchMode(_ item:NSMenuItem){
        let mode = Mode.allCases[item.tag]
        lib.current?.mode = mode
    }
    @objc func larger(){lib.current?.adjustZoom(1)}
    @objc func smaller(){lib.current?.adjustZoom(-1)}
    @objc func resetZoom(){lib.current?.adjustZoom(0)}
}
signal(SIGPIPE,SIG_IGN)
let app = NSApplication.shared
let delegate = App()
app.setActivationPolicy(.regular)
app.delegate = delegate
app.run()
