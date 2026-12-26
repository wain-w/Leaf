import SwiftUI

// Only presentation state goes to disk, never draft text, scripts or web addresses.
struct ReadingState:Codable {
    let mode:String
    let zoom,readY,editY:Double
    let fit:Bool
    let cursor:Int
    let position:Int?
    let updated:Date

    init(_ note:Note) {
        let editor = note.navigation.editor?.view
        mode = note.mode.rawValue
        zoom = note.zoom
        fit = note.fitWidth
        readY = note.readOffset
        editY = Double(editor?.enclosingScrollView?.contentView.bounds.minY ?? note.editOffset.y)
        cursor = editor?.sourceSelection.location ?? note.selection.location
        position = note.kind.table ? note.reader.tableRow : note.reader.position
        updated = Date()
    }
    func restore(_ note:Note) {
        guard note.kind.searchable else {return}
        note.reader.position = max(0,position ?? 0)
        if note.kind.table {note.reader.tableRow = note.reader.position;note.reader.position = 0}
        if note.kind == .pdf {
            note.fitWidth = fit
            note.zoom = min(8,max(0.1,zoom))
            return
        }
        note.zoom = min(2.5,max(0.6,zoom))
        note.fitWidth = fit
        note.readOffset = max(0,readY)
        note.editOffset.y = CGFloat(max(0,editY))
        note.selection = NSRange(location:min(max(0,cursor),note.loaded ? note.text.utf16.count : Int.max),length:0)
        note.mode = Mode(rawValue:mode) ?? .read
        note.navigation.resumePreview = nil
        note.navigation.resumeEditor = nil
    }
    static func load() -> [String:ReadingState] {
        guard let data = UserDefaults.standard.data(forKey:"leafReading") else {return [:]}
        return (try? JSONDecoder().decode([String:ReadingState].self,from:data)) ?? [:]
    }
    static func store(_ states:inout [String:ReadingState],open:Set<String>) {
        if states.count > 200 {
            let old = states.filter {!open.contains($0.key)}.sorted {$0.value.updated < $1.value.updated}
            for entry in old.prefix(states.count-200) {states.removeValue(forKey:entry.key)}
        }
        if let data = try? JSONEncoder().encode(states) {UserDefaults.standard.set(data,forKey:"leafReading")}
    }
}

extension Library {
    func toggleFavorite(_ url:URL) {
        if favorites.contains(url) {favorites.removeAll {$0 == url}}
        else {favorites.append(url)}
    }
    func locate(_ url:URL) {
        let folder = url.hasDirectoryPath
        if !contains(url) {
            addFolders([folder ? url : url.deletingLastPathComponent()])
        }
        guard let root = root(for:url) else {return}
        sidebar = true
        query = ""
        collapsed.remove(root)
        var parent = folder ? url : url.deletingLastPathComponent()
        var folders = expanded[root,default:[]]
        while parent.path != root.path && parent.path != "/" {
            folders.insert(parent)
            parent = parent.deletingLastPathComponent()
        }
        expanded[root] = folders
        revealTarget = url
        generation += 1
    }
    func reconnect(_ old:URL) {
        let panel = NSOpenPanel()
        panel.message = "重新定位「\(old.lastPathComponent)」"
        panel.canChooseDirectories = old.hasDirectoryPath
        panel.canChooseFiles = !old.hasDirectoryPath
        if panel.runModal() == .OK, let target = panel.url {reconnect(old,to:target)}
    }
    func reconnect(_ old:URL,to target:URL) {
        let file = target.standardizedFileURL.resolvingSymlinksInPath()
        if old.hasDirectoryPath {locate(file)}
        else {
            let resume = !notes.contains {$0.url == file} && positions[file.path] == nil
            open(file)
            guard let note = current,note.url == file else {return}
            if resume,Kind(old) == note.kind {positions[old.path]?.restore(note)}
            missing.removeAll {$0 == old}
            rememberTabs()
        }
        if file != old {forgetRecent(old)}
        if let i = favorites.firstIndex(of:old),file != old {
            if favorites.contains(file) {favorites.remove(at:i)} else {favorites[i] = file}
        }
    }
    func cycleTab(_ step:Int) {
        guard let index = tabs.firstIndex(where:{$0.id == selected?.id}) else {return}
        selected = tabs[(index + step + tabs.count) % tabs.count]
    }
}
