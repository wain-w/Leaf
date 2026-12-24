import AppKit

enum FileNotice:Equatable {
    case conflict, unavailable(String)
}

// Include identity as well as timestamps: many editors replace the inode on save.
struct FileStamp:Equatable {
    let device:dev_t, inode:ino_t, size:off_t
    let modified, modifiedNanos, changed, changedNanos:Int

    init(_ url:URL,directory:Bool = false) throws {
        var info = stat()
        guard lstat(url.path,&info) == 0, info.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG),
              FileManager.default.isReadableFile(atPath:url.path) else {
            throw problem(directory ? "原文件夹已移走、删除或无法读取。" : "原文件已移走、删除或无法读取。")
        }
        device = info.st_dev
        inode = info.st_ino
        size = info.st_size
        modified = info.st_mtimespec.tv_sec
        modifiedNanos = info.st_mtimespec.tv_nsec
        changed = info.st_ctimespec.tv_sec
        changedNanos = info.st_ctimespec.tv_nsec
    }
}

struct DiskText {
    let data:Data
    let text:String
    let bom,crlf:Bool
    let index:DocumentIndex

    init(_ data:Data,_ url:URL,_ kind:Kind) throws {
        self.data = data
        (text,bom,crlf) = try Note.decode(data,url)
        index = DocumentIndex(text,kind)
    }
}

// One active document per workspace. Reopen the descriptor after replacement;
// while the file is missing, the parent directory tells us when it returns.
final class FileRefresh {
    private let queue = DispatchQueue(label:"Leaf.file-refresh",qos:.userInitiated)
    private weak var note:Note?
    private var source:DispatchSourceFileSystemObject?
    private var pending:DispatchWorkItem?
    private var generation = 0
    private var stamp:FileStamp?
    private var manualRevision:Int?

    deinit {source?.cancel(); pending?.cancel()}

    func select(_ next:Note?) {
        guard next !== note || next == nil else {return}
        generation += 1
        pending?.cancel()
        source?.cancel()
        source = nil
        stamp = nil
        manualRevision = nil
        note = next
        if next != nil {check()}
    }

    func reload(_ target:Note,confirm:()->Bool) {
        guard target.navigation.editor?.view?.hasMarkedText() != true else {NSSound.beep();return}
        guard !target.dirty || confirm() else {return}
        select(target)
        target.ignoredChange = nil
        manualRevision = target.revision
        check()
    }

    func check(delay:Double = 0) {
        guard let note else {return}
        pending?.cancel()
        generation += 1
        let requestGeneration = generation
        let work = DispatchWorkItem { [weak self,weak note] in
            guard let self,let note,requestGeneration == self.generation else {return}
            self.read(note,requestGeneration)
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:work)
    }

    private func observe(_ url:URL) {
        source?.cancel()
        var fd = open(url.path,O_EVTONLY | O_NOFOLLOW)
        if fd < 0 {fd = open(url.deletingLastPathComponent().path,O_EVTONLY)}
        guard fd >= 0 else {source = nil;return}
        let descriptor = fd
        let watcher = DispatchSource.makeFileSystemObjectSource(fileDescriptor:descriptor,
            eventMask:[.write,.extend,.delete,.rename,.revoke,.attrib],queue:.main)
        watcher.setCancelHandler {close(descriptor)}
        watcher.setEventHandler { [weak self] in self?.check(delay:0.35) }
        source = watcher
        watcher.resume()
    }

    private func read(_ note:Note,_ requestGeneration:Int) {
        let url = note.url, kind = note.kind, baseline = note.original
        let previous = stamp, manual = manualRevision
        let savedVersion = note.savedVersion
        let discardingDraft = manual != nil && note.dirty
        observe(url)
        queue.async { [weak self,weak note] in
            do {
                let file = try FileStamp(url)
                var replacement:DiskText?
                if kind.editable && (manual != nil || file != previous) {
                    let bytes = try Data(contentsOf:url)
                    if try FileStamp(url) != file {
                        DispatchQueue.main.async { [weak self] in
                            if self?.generation == requestGeneration {self?.check(delay:0.35)}
                        }
                        return
                    }
                    if bytes != baseline || discardingDraft {
                        replacement = try DiskText(bytes,url,kind)
                    }
                }
                DispatchQueue.main.async { [weak self,weak note,replacement] in
                    guard let self,let note,requestGeneration == self.generation else {return}
                    guard note.savedVersion == savedVersion else {
                        self.manualRevision = nil
                        self.check()
                        return
                    }
                    if replacement != nil && note.navigation.editor?.view?.hasMarkedText() == true {
                        self.check(delay:0.35)
                        return
                    }
                    self.manualRevision = nil
                    guard manual != nil || file != previous else {return}
                    self.stamp = file
                    if let replacement {
                        if note.dirty && manual != note.revision {
                            if replacement.data != baseline && note.ignoredChange != file {note.notice = .conflict}
                            return
                        }
                        note.replaceFromDisk(replacement)
                    } else if manual != nil || (!kind.editable && (previous != nil || note.notice != nil)) {
                        // Reload dependent resources even when the document bytes are identical.
                        note.reloadID += 1
                    }
                    note.notice = nil
                    note.ignoredChange = nil
                }
            } catch {
                DispatchQueue.main.async { [weak self,weak note] in
                    guard let self,let note,requestGeneration == self.generation else {return}
                    self.stamp = nil
                    self.manualRevision = nil
                    note.notice = .unavailable(error.localizedDescription)
                }
            }
        }
    }

    func keepDraft(_ target:Note) {
        target.ignoredChange = stamp
        target.notice = nil
    }
}

extension Library {
    func reload(_ tab:WorkspaceTab) {
        if selected?.id != tab.id {selected = tab}
        switch tab {
        case .web(let web): web.load(web.address)
        case .file(let note):
            refresh.reload(note) {
                ask("重新加载「\(note.name)」？","重新加载将丢弃 Leaf 中未保存的修改。可以先用「存储副本」保留草稿。",["取消","丢弃修改并重新加载"]) == 1
            }
        }
    }
}
