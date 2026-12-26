import SwiftUI

// A cancelled view must stop the scan and never publish stale results.
func readInBackground<T:Sendable>(_ work:@escaping @Sendable () throws -> T) async throws -> T {
    try Task.checkCancellation()
    let task = Task.detached(priority:.userInitiated) {try work()}
    let value = try await withTaskCancellationHandler(operation:{try await task.value},onCancel:{task.cancel()})
    try Task.checkCancellation()
    return value
}

struct SearchHit:Identifiable {
    let url:URL
    let range:NSRange
    let line:Int
    let snippet:String
    var id:String { "\(url.path):\(range.location)" }
}

struct Matches {
    var hits:[SearchHit] = []
    var skipped = 0
    var limited:Bool {hits.count >= 500}
    static func scan(roots:[URL],query:String,drafts:[URL:String]) throws -> Matches {
        var result = Matches()
        guard !query.isEmpty else {return result}
        let skipped = try Entry.walk(roots,sorted:true) {file in
            try autoreleasepool {
                let nameMatches = file.name.localizedCaseInsensitiveContains(query)
                func matchName() {
                    if nameMatches {result.hits.append(SearchHit(url:file.url,range:NSRange(location:NSNotFound,length:0),line:0,snippet:"文件名匹配"))}
                }
                guard Kind(file.url)?.editable == true else {matchName(); return}
                if drafts[file.url] == nil, let stamp = try? FileStamp(file.url), stamp.size > Note.previewLimit {
                    matchName(); result.skipped += 1; return
                }
                guard let source = drafts[file.url] ?? (try? Note.decode(Data(contentsOf:file.url),file.url).text) else {
                    matchName(); result.skipped += 1; return
                }
                let text = source as NSString
                var found = false, start = 0, line = 1
                while start < text.length {
                    try Task.checkCancellation()
                    let range = text.range(of:query,options:.caseInsensitive,range:NSRange(location:start,length:text.length-start))
                    if range.location == NSNotFound {break}
                    found = true
                    line += text.substring(with:NSRange(location:start,length:range.location-start)).utf8.reduce(0) {$1 == 10 ? $0+1 : $0}
                    let first = max(range.location-18,0)
                    let end = min(text.length,NSMaxRange(range)+32)
                    let snippet = text.substring(with:text.rangeOfComposedCharacterSequences(for:NSRange(location:first,length:end-first)))
                        .replacingOccurrences(of:"\n",with:" ").trimmingCharacters(in:.whitespaces)
                    result.hits.append(SearchHit(url:file.url,range:range,line:line,snippet:snippet))
                    if result.limited {return}
                    start = NSMaxRange(range)
                }
                if !found {matchName()}
            }
            return !result.limited
        }
        try Task.checkCancellation()
        result.skipped += skipped
        return result
    }
}

struct FolderSearch:View {
    @Environment(\.leafPalette) private var colors
    @ObservedObject var lib:Library
    @FocusState private var focused:Bool
    @State private var matches = Matches()
    @State private var searching = false
    var body:some View {
        HStack(spacing:5) {
            Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
            TextField("搜索文件名和正文",text:$lib.query).textFieldStyle(.plain).focused($focused)
                .onSubmit {if !searching,let hit = matches.hits.first {lib.visit(hit)}}
                .onExitCommand {lib.query = "";focused = false}
            if !lib.query.isEmpty {
                Button {lib.query = ""} label:{ Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain).help("清空搜索")
            }
        }.padding(.horizontal,8).frame(height:29).background(colors.page.opacity(0.88),in:RoundedRectangle(cornerRadius:8))
            .padding(.horizontal,10).padding(.bottom,6)
            .onChange(of:lib.searchFocus,initial:true){_,value in if value != nil {focused = true;lib.searchFocus = nil}}
            .task(id:SearchKey(query:lib.query,roots:lib.roots,version:lib.generation)) {
                let key = lib.query.trimmingCharacters(in:.whitespacesAndNewlines)
                matches = Matches()
                guard !key.isEmpty, !lib.roots.isEmpty else {searching = false;return}
                searching = true
                do {
                    try await Task.sleep(for:.milliseconds(190))
                    let roots = lib.roots
                    let drafts = Dictionary(uniqueKeysWithValues:lib.notes.filter(\.dirty).map{($0.url,$0.text)})
                    matches = try await readInBackground {try Matches.scan(roots:roots,query:key,drafts:drafts)}
                    searching = false
                } catch {if !Task.isCancelled {searching = false}}
            }
        if !lib.query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
            HStack {
                Text(searching ? "正在搜索…" : matches.limited ? "前 500 条结果" : "\(matches.hits.count) 条结果")
                Spacer()
                if matches.skipped > 0 {Text("跳过 \(matches.skipped) 项")}
            }.font(.caption).foregroundStyle(.secondary).padding(.horizontal,13).padding(.vertical,5)
            ScrollView {
                LazyVStack(spacing:3) {
                    ForEach(matches.hits) {hit in
                        Button {lib.visit(hit)} label:{
                            VStack(alignment:.leading,spacing:4) {
                                HStack {
                                    Text(hit.url.lastPathComponent).lineLimit(1).truncationMode(.middle).fontWeight(.medium)
                                    Spacer()
                                    if hit.line > 0 {Text("L\(hit.line)").font(.caption).foregroundStyle(colors.tint)}
                                }
                                if lib.roots.count > 1 {
                                    Text(hit.url.deletingLastPathComponent().path).font(.caption2).foregroundStyle(.secondary)
                                        .lineLimit(1).truncationMode(.head)
                                }
                                Text(hit.snippet).font(.caption).foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
                            }.padding(8).background(lib.current?.url == hit.url ? colors.tint.opacity(0.08) : .clear,in:RoundedRectangle(cornerRadius:6)).contentShape(Rectangle())
                        }.buttonStyle(.plain).help(hit.url.path)
                    }
                }.padding(.horizontal,7)
            }
        }
    }
    struct SearchKey:Equatable {let query:String;let roots:[URL];let version:Int}
}

extension Library {
    func visit(_ hit:SearchHit) {
        open(hit.url)
        guard let n = current,n.url == hit.url,hit.line > 0 else {return}
        let term = query.trimmingCharacters(in:.whitespacesAndNewlines)
        if !n.loaded {n.pendingHit = (hit,term);return}
        reveal(hit,query:term)
    }
    func reveal(_ hit:SearchHit,query:String) {
        guard let n = current,n.url == hit.url,n.canEdit else {return}
        let text = n.text as NSString
        var range = hit.range
        if NSMaxRange(range) > text.length || text.substring(with:range).caseInsensitiveCompare(query) != .orderedSame {
            generation += 1
            range = text.range(of:query,options:.caseInsensitive)
            if range.location == NSNotFound {return}
        }
        n.mode = n.kind == .md ? .source : .edit
        n.navigation.resumeEditor = nil
        n.selection = range
        n.navigation.searchSelection = range
        DispatchQueue.main.async {n.navigation.editor?.revealSearch()}
    }
}

extension Editor.Handler {
    func revealSearch() {
        guard initialized,let view,let source = note.navigation.searchSelection,
              NSMaxRange(source) <= note.text.utf16.count else {return}
        let range = view.displayRange(source)
        note.navigation.searchSelection = nil
        view.window?.makeFirstResponder(view)
        view.setSelectedRange(range)
        view.scrollRangeToVisible(range)
        view.showFindIndicator(for:range)
    }
}
