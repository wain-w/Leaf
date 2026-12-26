import AppKit

enum FileNotice:Equatable {
    case conflict, formChanged, unavailable(String)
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
        stamp = next?.diskStamp
        manualRevision = nil
        note = next
        if next != nil {check()}
    }

    func reload(_ target:Note,confirm:()->Bool) {
        guard target.navigation.editor?.view?.hasMarkedText() != true else {NSSound.beep();return}
        let revision = target.revision
        guard !(target.dirty || target.hasFormInput) || confirm(),target.revision == revision else {return}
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
        let limit = max(Note.previewLimit,note.fullSize), wasPaged = note.paged
        let savedVersion = note.savedVersion
        let discardingDraft = !note.loaded || (manual != nil && note.dirty)
        observe(url)
        queue.async { [weak self,weak note] in
            do {
                let file = try FileStamp(url)
                var replacement:DiskText?
                let paged = kind.editable && file.size > limit
                if kind.editable && !paged && (manual != nil || file != previous) {
                    let bytes = try Data(contentsOf:url)
                    if try FileStamp(url) != file {
                        DispatchQueue.main.async { [weak self] in
                            if self?.generation == requestGeneration {self?.check(delay:0.35)}
                        }
                        return
                    }
                    if bytes != baseline || discardingDraft || wasPaged {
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
                    if (paged || replacement != nil) && note.navigation.editor?.view?.hasMarkedText() == true {
                        self.check(delay:0.35)
                        return
                    }
                    self.manualRevision = nil
                    guard manual != nil || file != previous else {return}
                    self.stamp = file
                    if note.hasFormInput && manual != note.revision && (paged || replacement != nil || manual != nil) {
                        if note.ignoredChange != file {note.notice = .formChanged}
                        return
                    }
                    if paged {
                        // A full-load request may have completed while this check ran.
                        if note.fullSize >= file.size && !note.paged {self.stamp = nil;self.check();return}
                        if note.dirty && manual != note.revision {
                            if note.ignoredChange != file {note.notice = .conflict}
                            return
                        }
                        note.showPages(file)
                    } else if let replacement {
                        if note.dirty && manual != note.revision {
                            if replacement.data != baseline && note.ignoredChange != file {note.notice = .conflict}
                            return
                        }
                        note.replaceFromDisk(replacement)
                        if let (hit,term) = note.pendingHit {
                            note.pendingHit = nil
                            note.library?.reveal(hit,query:term)
                        }
                    } else if !kind.editable {
                        note.reloadAttachment(file)
                    } else if manual != nil {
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

    func formCleared(_ target:Note) {
        guard note === target, target.notice == .formChanged else {return}
        stamp = nil
        check()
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
                let detail = note.hasFormInput
                    ? "重新加载会清空网页表单输入和未保存的源码修改。存储副本仅包含源码。"
                    : "重新加载将丢弃 Leaf 中未保存的修改。可以先用「存储副本」保留草稿。"
                return ask("重新加载「\(note.name)」？",detail,["取消","丢弃修改并重新加载"]) == 1
            }
        }
    }
}
