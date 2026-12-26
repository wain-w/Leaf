import SwiftUI

struct QuickOpen:View {
    @ObservedObject var lib:Library
    @State private var focus = UUID()
    @State private var query = ""
    @State private var files:[URL] = []
    @State private var results:[URL] = []
    @State private var loading = true
    @State private var matchedQuery:String?
    @State private var pendingSubmit:String?
    @State private var index = 0
    @Environment(\.leafPalette) private var colors

    nonisolated static func collect(roots:[URL],preferred:[URL]) -> [URL] {
        var seen = Set<URL>()
        var files = preferred.filter {Kind($0) != nil && !$0.hasDirectoryPath && seen.insert($0).inserted}
        _ = Entry.walk(roots,sorted:false) {entry in
            if !seen.contains(entry.url) {files.append(entry.url)}
            return true
        }
        return files
    }
    nonisolated static func matches(_ files:[URL],_ query:String) -> [URL] {
        let term = query.lowercased().trimmingCharacters(in:.whitespaces)
        if term.isEmpty {return Array(files.prefix(80))}
        var buckets = [[URL]](repeating:[],count:3)
        for url in files {
            if Task.isCancelled {return []}
            let name = url.lastPathComponent.lowercased()
            if name.hasPrefix(term) {buckets[0].append(url)}
            else if buckets[1].count < 80 && name.contains(term) {buckets[1].append(url)}
            else if buckets[2].count < 80 {
                var rest = name[...]
                if term.allSatisfy({letter in
                    guard let i = rest.firstIndex(of:letter) else {return false}
                    rest = rest[rest.index(after:i)...]
                    return true
                }) {buckets[2].append(url)}
            }
            if buckets[0].count == 80 {break}
        }
        return Array(buckets.joined().prefix(80))
    }
    private func open(_ url:URL) {
        lib.quickOpen = false
        DispatchQueue.main.async {lib.open(url)}
    }
    var body:some View {
        VStack(spacing:0) {
            HStack {
                Image(systemName:"magnifyingglass").foregroundStyle(colors.tint)
                SearchInput(placeholder:"输入文件名，支持不连续的字母或汉字",text:$query,focus:focus,
                            move:{index = max(0,min(results.count-1,index+$0))},
                            submit:{
                                if matchedQuery != query {pendingSubmit = query}
                                else if results.indices.contains(index) {open(results[index])}
                            },
                            cancel:{lib.quickOpen = false})
                Button("取消"){lib.quickOpen = false}.keyboardShortcut(.cancelAction)
            }.padding(.horizontal,16).frame(height:48)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing:2) {
                        ForEach(results,id:\.self) {url in
                            Button {open(url)} label:{
                                HStack {
                                    Image(systemName:Kind(url)?.icon ?? "doc").frame(width:22)
                                    VStack(alignment:.leading,spacing:2) {
                                        Text(url.lastPathComponent).fontWeight(.medium)
                                        Text((url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                                            .font(.caption).foregroundStyle(.secondary)
                                    }.lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                }.padding(.horizontal,10).frame(height:44).contentShape(Rectangle())
                                    .background(results.indices.contains(index) && results[index] == url ? colors.tint.opacity(0.16) : .clear,in:RoundedRectangle(cornerRadius:6))
                            }.buttonStyle(.plain)
                        }
                    }.padding(8)
                }.disabled(matchedQuery != query)
                .onChange(of:index) {if results.indices.contains(index) {proxy.scrollTo(results[index])}}
                .onChange(of:results.first) {if let first = results.first {proxy.scrollTo(first,anchor:.top)}}
                .overlay {if results.isEmpty {Text(loading ? "正在读取文件名…" : "没有匹配的文件").foregroundStyle(.secondary)}}
            }
            Divider()
            Text("↑ ↓ 选择    ↩ 打开    Esc 取消").font(.caption).foregroundStyle(.secondary).frame(height:30)
        }.frame(width:560,height:410)
        .task {
            guard let urls = try? await readInBackground({ [roots = lib.roots,preferred = lib.notes.map(\.url) + lib.favorites,recent = lib.recentFiles] in
                Self.collect(roots:roots,preferred:preferred + recent.filter {FileManager.default.isReadableFile(atPath:$0.path)})
            }) else {return}
            files = urls
            loading = false
        }
        .task(id:loading ? nil : query) {
            guard !loading,let found = try? await readInBackground({ [files,query] in Self.matches(files,query) }) else {return}
            index = 0
            results = found
            matchedQuery = query
            if pendingSubmit == query,let first = found.first {open(first)}
            pendingSubmit = nil
        }
    }
}
