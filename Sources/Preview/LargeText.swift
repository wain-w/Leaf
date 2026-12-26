import SwiftUI

struct TextPages:Sendable {
    static let size = 128 * 1024
    let url:URL
    let stamp:FileStamp
    var count:Int {max(1,(Int(stamp.size)-1)/Self.size+1)}

    // A scalar straddling two blocks belongs to the block where its first byte lives.
    func read(_ page:Int) throws -> String {
        guard (0..<count).contains(page),try FileStamp(url) == stamp else {throw problem("文件已变化，请刷新。")}
        let file = try FileHandle(forReadingFrom:url)
        defer {try? file.close()}
        try file.seek(toOffset:UInt64(page*Self.size))
        let bytes = try file.read(upToCount:Self.size+3) ?? Data()
        var first = page == 0 && bytes.starts(with:[239,187,191]) ? 3 : 0
        var end = min(bytes.count,Self.size)
        while first < end && bytes[first] & 192 == 128 {first += 1}
        while end < bytes.count && bytes[end] & 192 == 128 {end += 1}
        guard let text = String(data:bytes[first..<end],encoding:.utf8),!text.utf8.contains(0) else {
            throw problem("当前分段无法以 UTF-8 读取。")
        }
        return text
    }

    struct Hit:Sendable {
        let page:Int
        let text:String
        let range:NSRange
    }
    func search(_ term:String,from page:Int,after selection:NSRange?,backwards:Bool) throws -> Hit? {
        guard !term.isEmpty else {return nil}
        for distance in 0...count {
            try Task.checkCancellation()
            let p = (page + (backwards ? -distance : distance) + count) % count
            let body = try read(p)
            let length = body.utf16.count
            var text = body
            if p+1 < count && term.count > 1 {text += try read(p+1).prefix(term.count-1)}
            let string = text as NSString
            let start = distance == 0 && !backwards ? min(selection.map(NSMaxRange) ?? 0,string.length) : 0
            var end = string.length
            if distance == 0 && backwards,let selection {end = min(end,selection.location)}
            let options:NSString.CompareOptions = backwards ? [.caseInsensitive,.backwards] : [.caseInsensitive]
            var range = string.range(of:term,options:options,range:NSRange(location:start,length:end-start))
            if backwards && range.location != NSNotFound && range.location >= length {
                range = string.range(of:term,options:options,range:NSRange(location:0,length:length))
            }
            if range.location < length {
                return Hit(page:p,text:NSMaxRange(range) > length ? text : body,range:range)
            }
            if distance == count-1 && selection == nil {break}
        }
        return nil
    }
}

private struct TextBlock:NSViewRepresentable {
    let text:String
    let zoom:Double
    let range:NSRange?
    func makeNSView(context:Context)->NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let view = scroll.documentView as! NSTextView
        view.isEditable = false
        view.isRichText = false
        view.textContainerInset = NSSize(width:16,height:12)
        return scroll
    }
    func updateNSView(_ scroll:NSScrollView,context:Context) {
        let view = scroll.documentView as! NSTextView
        if view.string != text {view.string = text;view.scrollToBeginningOfDocument(nil)}
        view.font = .monospacedSystemFont(ofSize:14*zoom,weight:.regular)
        if let range {
            view.setSelectedRange(range)
            view.scrollRangeToVisible(range)
            view.showFindIndicator(for:range)
        }
    }
}

struct LargeText:View {
    @ObservedObject var note:Note
    @ObservedObject var state:ReaderState
    let pages:TextPages
    @State private var content = ""
    @State private var error:String?
    @State private var hit:TextPages.Hit?
    var body:some View {
        VStack(spacing:0) {
            if let error {ContentUnavailableView(error,systemImage:"doc.badge.ellipsis")}
            else {TextBlock(text:content,zoom:note.zoom,range:hit?.range)}
            Divider()
            HStack {
                Text("UTF-8 · 分段只读")
                Spacer()
                PageButtons(state:state)
                Spacer()
                Tool(icon:"minus",label:"缩小"){note.adjustZoom(-1)}
                Tool(icon:"plus",label:"放大"){note.adjustZoom(1)}
            }.padding(.horizontal,12).frame(height:34)
        }
        .onAppear {state.count = pages.count;state.position = min(state.position,pages.count-1)}
        .task(id:state.position) {
            let p = min(state.position,pages.count-1), source = pages
            if let hit,hit.page == p {content = hit.text;error = nil;return}
            hit = nil
            do {
                content = try await readInBackground {try source.read(p)}
                error = nil
            } catch {if !Task.isCancelled {self.error = error.localizedDescription}}
        }
        .task(id:state.request) {
            let request = state.request
            if request.query.isEmpty {
                if let hit {content = (try? pages.read(hit.page)) ?? content;self.hit = nil}
                return
            }
            let p = state.position, source = pages, after = request.step == 0 ? nil : hit?.range
            do {
                if request.step == 0 {try await Task.sleep(for:.milliseconds(250))}
                state.message = "查找中…"
                let result = try await readInBackground {
                    try source.search(request.query,from:p,after:after,backwards:request.step < 0)
                }
                state.message = result == nil ? "未找到" : ""
                if let result {
                    hit = result
                    content = result.text
                    error = nil
                    state.position = result.page
                }
            } catch {if !Task.isCancelled {state.message = error.localizedDescription}}
        }
    }
}

struct FullLoad:View {
    @ObservedObject var note:Note
    @State private var loading = false
    var body:some View {
        Text("大文件 · 只读").foregroundStyle(.secondary)
        Button(loading ? "载入中…" : "完整载入…") {
            let size = ByteCountFormatter.string(fromByteCount:note.diskStamp?.size ?? 0,countStyle:.file)
            guard ask("完整载入并编辑？","文件大小为 \(size)。载入全文会增加内存占用，超大文件可能导致卡顿。",["取消","完整载入"]) == 1 else {return}
            loading = true
        }.disabled(loading).task(id:loading) {
            guard loading else {return}
            defer {loading = false}
            do {try await note.loadEntireFile()}
            catch {if !Task.isCancelled {showError(error)}}
        }
    }
}
