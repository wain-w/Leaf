import SwiftUI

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
    var limited = false
    static func scan(roots:[URL],query:String,drafts:[URL:String]) throws -> Matches {
        var result = Matches()
        guard !query.isEmpty else {return result}
        var folders = Array(roots.reversed())
        var visited = Set<URL>()
        while let folder = folders.popLast() {
            try Task.checkCancellation()
            guard visited.insert(folder).inserted else {continue}
            guard let items = try? Entry.children(folder) else {result.skipped += 1; continue}
            for file in items {
                try Task.checkCancellation()
                if file.folder {folders.append(file.url);continue}
                try autoreleasepool {
                    guard let source = drafts[file.url] ?? (try? String(contentsOf:file.url,encoding:.utf8)) else {
                        result.skipped += 1; return
                    }
                    let text = source as NSString
                    var found = false, start = 0, line = 1
                    while start < text.length {
                        try Task.checkCancellation()
                        let range = text.range(of:query,options:.caseInsensitive,range:NSRange(location:start,length:text.length-start))
                        if range.location == NSNotFound {break}
                        found = true
                        line += text.substring(with:NSRange(location:start,length:range.location-start)).utf8.filter{$0 == 10}.count
                        let first = max(range.location-18,0)
                        let end = min(text.length,NSMaxRange(range)+32)
                        let snippet = text.substring(with:text.rangeOfComposedCharacterSequences(for:NSRange(location:first,length:end-first)))
                            .replacingOccurrences(of:"\n",with:" ").trimmingCharacters(in:.whitespaces)
                        result.hits.append(SearchHit(url:file.url,range:range,line:line,snippet:snippet))
                        if result.hits.count >= 500 {result.limited = true;return}
                        start = NSMaxRange(range)
                    }
                    if !found && file.name.localizedCaseInsensitiveContains(query) {
                        result.hits.append(SearchHit(url:file.url,range:NSRange(location:NSNotFound,length:0),line:0,snippet:"文件名匹配"))
                    }
                }
                if result.limited || result.hits.count >= 500 {result.limited = true;return result}
            }
        }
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
                    let drafts = Dictionary(uniqueKeysWithValues:lib.notes.map{($0.url,$0.text)})
                    let worker = Task.detached(priority:.userInitiated){try Matches.scan(roots:roots,query:key,drafts:drafts)}
                    let result = try await withTaskCancellationHandler(operation:{try await worker.value},onCancel:{worker.cancel()})
                    try Task.checkCancellation()
                    matches = result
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
        guard let n = current,n.url == hit.url, hit.line > 0 else {return}
        let query = query.trimmingCharacters(in:.whitespacesAndNewlines)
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
        guard initialized,let view,let range = note.navigation.searchSelection,
              NSMaxRange(range) <= (view.string as NSString).length else {return}
        note.navigation.searchSelection = nil
        view.window?.makeFirstResponder(view)
        view.setSelectedRange(range)
        view.scrollRangeToVisible(range)
        view.showFindIndicator(for:range)
    }
}
