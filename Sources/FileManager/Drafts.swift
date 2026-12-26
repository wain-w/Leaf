import AppKit
import CryptoKit

// Each editing session owns its own file. Deferring recovery and opening the
// same document again must never replace the old recovery record.
struct RecoveryDraft:Codable {
    let url:URL
    let baseline:Data
    let bytes:Data
    let updated:Date
}

final class DraftStore {
    let directory:URL
    private let queue = DispatchQueue(label:"Leaf.draft-writer",qos:.utility)
    private var pending:[UUID:DispatchWorkItem] = [:]
    private var paths:[UUID:URL] = [:]
    private(set) var enabled:Bool
    static func applicationStore() -> DraftStore {
        let base = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        return DraftStore(base.appendingPathComponent("Leaf/Drafts",isDirectory:true),
                          enabled:!UserDefaults.standard.bool(forKey:"disableDrafts"))
    }
    init(_ directory:URL,enabled:Bool = true) {
        self.directory = directory
        self.enabled = enabled
    }

    func changed(_ note:Note) {
        guard enabled, note.kind.editable else {return}
        guard note.dirty else {remove(note);return}
        pending[note.id]?.cancel()
        let work = DispatchWorkItem { [weak self,weak note] in
            if let note {self?.backup(note)}
        }
        pending[note.id] = work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.8,execute:work)
    }

    func backup(_ note:Note) {
        pending.removeValue(forKey:note.id)?.cancel()
        guard enabled, note.dirty, note.kind.editable else {return}
        if note.navigation.editor?.view?.hasMarkedText() == true {changed(note);return}
        let path = paths[note.id] ?? directory.appendingPathComponent(note.id.uuidString+".leafdraft")
        paths[note.id] = path
        let original = note.original, revision = note.revision, url = note.url
        let text = note.text, bom = note.bom, crlf = note.crlf
        queue.async { [weak note,directory] in
            do {
                var folder = directory
                let fm = FileManager.default
                try fm.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
                let attrs = try fm.attributesOfItem(atPath:folder.path)
                guard attrs[.type] as? FileAttributeType == .typeDirectory,
                      attrs[.ownerAccountID] as? UInt32 == getuid() else {throw problem("恢复目录不可用")}
                if attrs[.posixPermissions] as? Int != 0o700 {
                    try fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:folder.path)
                }
                var flags = URLResourceValues()
                flags.isExcludedFromBackup = true
                try folder.setResourceValues(flags)
                let draft = RecoveryDraft(url:url,baseline:Data(SHA256.hash(data:original)),
                    bytes:Note.encode(text,bom:bom,crlf:crlf),updated:Date())
                let bytes = try PropertyListEncoder().encode(draft)
                try bytes.write(to:path,options:.atomic)
                try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:path.path)
                DispatchQueue.main.async {
                    if let note, note.revision == revision && note.draftError {note.draftError = false}
                }
            } catch {
                DispatchQueue.main.async {
                    if let note, note.revision == revision && note.dirty {note.draftError = true}
                }
            }
        }
    }

    func flush(_ notes:[Note]) {
        for note in notes where pending[note.id] != nil {backup(note)}
    }
    func remove(_ note:Note) {
        pending.removeValue(forKey:note.id)?.cancel()
        if note.draftError {note.draftError = false}
        guard let path = paths.removeValue(forKey:note.id) else {return}
        queue.async {try? FileManager.default.removeItem(at:path)}
    }
    func finish(_ notes:[Note]) {
        for note in notes {remove(note)}
        queue.sync {}
    }

    func records() throws -> [URL] {
        try queue.sync {
            guard FileManager.default.fileExists(atPath:directory.path) else {return []}
            let active = Set(paths.values)
            let files = try FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil)
            return files.filter {$0.pathExtension == "leafdraft" && !active.contains($0) &&
                UUID(uuidString:$0.deletingPathExtension().lastPathComponent) != nil && (try? FileStamp($0)) != nil}
        }
    }
    func read(_ path:URL) throws -> RecoveryDraft {
        try PropertyListDecoder().decode(RecoveryDraft.self,from:Data(contentsOf:path))
    }
    @MainActor func restore(_ draft:RecoveryDraft,from path:URL,in library:Library) async throws {
        let file = draft.url
        guard file.isFileURL,let kind = Kind(file),kind.editable,
              file.standardizedFileURL.resolvingSymlinksInPath() == file else {
            throw problem("原文件路径已变化，请将草稿另存为副本。")
        }
        // A confirmed recovery can promote a paged document to a full editor.
        // Verify the entire original, including BOM and line endings, off the UI thread.
        let (stamp,bytes,full,text) = try await readInBackground {
            guard let stamp = try? FileStamp(file),let bytes = try? Data(contentsOf:file),
                  Data(SHA256.hash(data:bytes)) == draft.baseline else {
                throw problem("原文件已变化或不可用，请将草稿另存为副本。")
            }
            let snapshot = stamp.size > Note.backgroundLimit ? try DiskText(bytes,file,kind) : nil
            return (stamp,bytes,snapshot,try Note.decode(draft.bytes,file).text)
        }
        guard enabled,(try? FileStamp(file)) == stamp else {throw problem("文件或备份设置已变化，请重新核对。")}
        library.open(file)
        guard let note = library.current, note.url == file, !note.dirty, !note.hasFormInput,
              note.navigation.editor?.view?.hasMarkedText() != true,
              (!note.loaded && full != nil) || (note.paged && full != nil && note.diskStamp == stamp) || (note.canEdit && note.original == bytes)
        else {throw problem("当前文档已有修改或无法打开。请先另存草稿。")}
        if !note.loaded,let full {
            note.replaceFromDisk(full)
            library.refresh.check()
        } else if note.paged,let full {note.installFullFile(full,stamp:stamp)}
        paths[note.id] = path
        note.mode = kind == .md ? .source : .edit
        note.text = text
        note.navigation.editor?.reloadText()
    }

    func disable(_ notes:[Note]) throws {
        enabled = false
        finish(notes)
        for file in try records() {try FileManager.default.removeItem(at:file)}
    }
    func enable(_ notes:[Note]) {
        enabled = true
        for note in notes where note.dirty {changed(note)}
    }
}
