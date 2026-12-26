import AppKit
import UniformTypeIdentifiers

extension Library {
    static func openDirectory(_ url:URL, select:(String?,String)->Bool = NSWorkspace.shared.selectFile) throws {
        var directory:ObjCBool = false
        guard url.isFileURL, FileManager.default.fileExists(atPath:url.path,isDirectory:&directory)
        else {throw problem("找不到「\(url.lastPathComponent)」，请刷新文件树。")}
        let folder = directory.boolValue ? url : url.deletingLastPathComponent()
        guard select(directory.boolValue ? nil : url.path,folder.path)
        else {throw problem("无法在访达中打开「\(folder.lastPathComponent)」。")}
    }

    // Ask Launch Services for the HTTPS handler even if Leaf owns .html files.
    static var defaultBrowser:URL? {
        NSWorkspace.shared.urlForApplication(toOpen:URL(string:"https://example.com")!)
    }

    func openInBrowser(_ file:URL) {
        guard let browser = Self.defaultBrowser else {chooseApplication(file);return}
        openExternally(file,with:browser)
    }

    func chooseApplication(_ file:URL) {
        // Wait for the invoking context menu to close. Never query apps while scrolling the tree.
        DispatchQueue.main.async {
            let menu = self.applicationMenu(file)
            menu.popUp(positioning:nil,at:NSEvent.mouseLocation,in:nil)
        }
    }

    func applicationMenu(_ file:URL,excluding currentApp:String? = Bundle.main.bundleIdentifier) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(.sectionHeader(title:file.lastPathComponent))
        let workspace = NSWorkspace.shared
        let browser = Kind(file) == .html ? Self.defaultBrowser : nil
        var seen = Set<String>()
        func add(_ name:String,_ app:URL?) {
            let item = menu.addItem(withTitle:name,action:#selector(openWith(_:)),keyEquivalent:"")
            item.target = self
            item.representedObject = (file,app)
            if let app {
                let icon = workspace.icon(forFile:app.path)
                icon.size = NSSize(width:16,height:16)
                item.image = icon
            }
        }
        var apps = workspace.urlsForApplications(toOpen:file)
        if let browser {apps.insert(browser,at:0)}
        for app in apps {
            guard let id = Bundle(url:app)?.bundleIdentifier, id != currentApp,
                  seen.insert(id).inserted else {continue}
            let name = FileManager.default.displayName(atPath:app.path)
            add(app == browser ? name + "（默认浏览器）" : name,app)
        }
        if !seen.isEmpty {menu.addItem(.separator())}
        add("其他应用…",nil)
        return menu
    }

    @objc private func openWith(_ sender:NSMenuItem) {
        guard let (file,app) = sender.representedObject as? (URL,URL?) else {return}
        if let app {openExternally(file,with:app);return}
        let panel = NSOpenPanel()
        panel.title = "选择打开「\(file.lastPathComponent)」的应用"
        panel.directoryURL = FileManager.default.urls(for:.applicationDirectory,in:.localDomainMask).first
        panel.allowedContentTypes = [.applicationBundle]
        guard panel.runModal() == .OK, let chosen = panel.url else {return}
        openExternally(file,with:chosen)
    }

    func externalFile(_ url:URL, decision:(Note)->Int) throws -> URL? {
        let file = url.standardizedFileURL.resolvingSymlinksInPath()
        guard file.isFileURL, Kind(file) != nil,
              (try? file.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile) == true,
              FileManager.default.isReadableFile(atPath:file.path) else {
            throw problem("无法读取「\(url.lastPathComponent)」，请检查原文件是否已移动。")
        }
        if let note = notes.first(where:{$0.url == file && $0.dirty}) {
            switch decision(note) {
            case 0: try note.write()
            case 2: break
            default: return nil
            }
        }
        return file
    }

    private func openExternally(_ url:URL,with app:URL) {
        do {
            guard let id = Bundle(url:app)?.bundleIdentifier, id != Bundle.main.bundleIdentifier else {
                throw problem("请选择 Leaf 以外的应用。")
            }
            let file = try externalFile(url) {note in
                ask("「\(note.name)」有未保存的修改","打开磁盘版本会保留 Leaf 中的修改，外部应用只能看到已保存的内容。",["保存后打开","取消","打开磁盘版本"])
            }
            guard let file else {return}
            NSWorkspace.shared.open([file],withApplicationAt:app,configuration:.init()) { _,error in
                if let error {DispatchQueue.main.async {showError(error)}}
            }
        } catch {showError(error)}
    }
}
