import SwiftUI
import PDFKit
import CoreText

func nativeReaderTests(_ root:URL) throws {
    let json = CodePreview.html(#"{"x":[9007199254740993,"<script>"],"x":false}"#,ext:"json")!
    precondition(json.contains("<details open>") && json.contains("9007199254740993") && json.contains("&lt;script&gt;") && !json.contains("<script>"))
    let code = CodePreview.html("let a = 23\n// test",ext:"swift")!
    precondition(code.contains("<b>let</b>") && code.contains("<i>// test</i>"))
    let large = root.appendingPathComponent("large.log")
    var data = Data(repeating:65,count:TextPages.size-1)
    data.append(Data("跨页💧".utf8))
    data.append(Data(repeating:66,count:Int(Note.previewLimit)))
    data.append(Data("last needle".utf8))
    try data.write(to:large)
    let note = try Note(large)
    precondition(note.paged && note.loaded && !note.canEdit && note.original.isEmpty)
    note.mode = .edit
    note.text = "partial"
    precondition(!note.dirty && note.mode == .read && note.text.isEmpty && (try? note.write()) == nil)
    let unchanged = try Data(contentsOf:large)
    precondition(unchanged == data)
    let pages = TextPages(url:large,stamp:try FileStamp(large))
    let first = try pages.read(0),next = try pages.read(1)
    precondition(first.last == "跨" && next.hasPrefix("页💧"))
    let hit = try pages.search("跨页💧",from:0,after:nil,backwards:false)
    precondition(hit?.page == 0 && hit?.range.location == TextPages.size-1)
    let last = try pages.search("needle",from:0,after:nil,backwards:true)
    precondition(last?.page == pages.count-1)
    let results = try Matches.scan(roots:[root],query:"large",drafts:[:])
    precondition(results.hits.first?.url == large && results.skipped == 1)
    let refresh = FileRefresh()
    refresh.select(note)
    try Data("small".utf8).write(to:large,options:.atomic)
    waitFor("缩小后恢复编辑"){note.canEdit && note.text == "small"}
    note.text = "draft"
    try data.write(to:large,options:.atomic)
    waitFor("外部增大时保护草稿"){note.notice == .conflict}
    precondition(note.dirty && note.text == "draft")
    refresh.reload(note){true}
    waitFor("确认后重新分段"){note.paged && !note.dirty}
    refresh.select(nil)
    var finished = false
    Task { @MainActor in
        try await note.loadEntireFile()
        finished = true
    }
    waitFor("完整载入"){finished}
    precondition(note.canEdit && note.original == data && note.mode == .edit)
    let unedited = note.text
    note.text += "👩‍💻"
    precondition(note.dirty && note.characterCount == nil)
    let pending = Task { @MainActor in await note.countAfterEditing() }
    spin(0.04)
    note.text = unedited
    pending.cancel()
    precondition(!note.dirty)
    note.text += "!"
    Task { @MainActor in await note.countAfterEditing() }
    waitFor("大文件字符统计"){note.characterCount != nil}
    precondition(note.characterCount == unedited.count+1)
    try note.write()
    let updated = try Data(contentsOf:large)
    precondition(updated == data + Data([33]))
    print("PASS  Bounded text, UTF-8 boundaries, search, safe full edit and growth conflicts")

    let table = root.appendingPathComponent("large.csv")
    let sample = "\u{feff}name,number,notes\r\n" + String(repeating:"test,0001,\"a,b\nline\"\r\n",count:25_000) + "final,003,\"a\"\"b\""
    try Data(sample.utf8).write(to:table)
    let rows = try TableRows(source:nil,url:table,stamp:try FileStamp(table),separator:44)
    precondition(rows.columns == 3 && rows.count == 25_002 && rows.row(0)[0] == "name")
    precondition(rows.row(24_000) == ["test","0001","a,b\nline"] && rows.row(25_001)[2] == "a\"b")
    let row = try rows.find("FINAL",from:0,step:-1)
    precondition(row?.0 == 25_001)
    let invalid = String(repeating:",",count:512)
    precondition((try? TableRows(source:invalid,url:table,stamp:nil,separator:44)) == nil)
    let pdf = root.appendingPathComponent("pages.pdf")
    var rect = CGRect(x:0,y:0,width:400,height:600)
    let context = CGContext(pdf as CFURL,mediaBox:&rect,nil)!
    for page in 1...3 {
        context.beginPDFPage(nil)
        context.textPosition = CGPoint(x:24,y:450)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string:"Leaf page \(page)",attributes:[.font:NSFont.systemFont(ofSize:20)])),context)
        context.endPDFPage()
    }
    context.closePDF()
    let lib = Library()
    lib.open(pdf)
    let document = lib.current!
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:960,height:560),styleMask:[.titled],backing:.buffered,defer:false)
    window.contentView = NSHostingView(rootView:Workspace(lib:lib))
    window.orderBack(nil)
    defer {window.orderOut(nil);lib.refresh.select(nil)}
    waitFor("PDFKit"){document.reader.count == 3 && document.reader.pdf?.document != nil}
    document.reader.sidebar = true
    document.reader.move(1)
    waitFor("PDF 翻页"){document.reader.position == 1}
    document.reader.find("page 3",0)
    waitFor("PDF 搜索"){document.reader.pdf?.currentSelection?.string == "page 3"}
    waitFor("PDF 搜索定位"){document.reader.position == 2}
    let restored = try Note(pdf)
    ReadingState(document).restore(restored)
    precondition(restored.reader.position == 2 && !restored.canEdit)
    document.reader.find("page",0)
    waitFor("PDF 查找重新开始"){document.reader.position == 0}
    document.reader.find("page",-1)
    waitFor("PDF 反向循环"){document.reader.position == 2}
    document.reader.find("page",1)
    waitFor("PDF 正向循环"){document.reader.position == 0}
    document.reader.find("missing",0)
    document.reader.find("page 2",0)
    waitFor("PDF 替换未完成查询"){document.reader.pdf?.currentSelection?.string == "page 2" && document.reader.message.isEmpty}
    lib.open(table)
    let csv = lib.current!
    func grid(_ view:NSView)->NSTableView? {
        if let table = view as? NSTableView,table.numberOfRows == 25_001 {return table}
        for child in view.subviews {if let table = grid(child) {return table}}
        return nil
    }
    waitFor("表格视图"){grid(window.contentView!) != nil}
    csv.reader.find("final",0)
    waitFor("选中搜索结果"){grid(window.contentView!)?.selectedRow == 25_000}
    precondition(csv.navigation.preview == nil && document.reader.pdf == nil)
    let file = root.appendingPathComponent("sample.json")
    try Data(#"{"top":{"second":["<script>",true]}}"#.utf8).write(to:file)
    lib.open(file)
    let web = try requireWeb(lib.current!)
    precondition(evaluate(web,"document.querySelectorAll('details[open]').length === 3 && !document.querySelector('script')") as? Bool == true)
    let png = URL(fileURLWithPath:"Tests/Fixture.png")
    precondition(ImageReader.thumbnail(png) != nil)
    let image = root.appendingPathComponent("picture.png"),html = root.appendingPathComponent("article.html")
    let md = root.appendingPathComponent("note.md")
    try FileManager.default.copyItem(at:png,to:image)
    try Data("<button>OK</button>".utf8).write(to:html)
    try Data("# 章节\n正文".utf8).write(to:md)
    lib.open([html,md,large,image])
    let picture = lib.current!
    spin()
    picture.reader.rotation = 1
    picture.adjustZoom(1)
    window.setContentSize(NSSize(width:800,height:460))
    spin()
    precondition(!picture.canEdit && !picture.fitWidth && picture.reader.rotation == 1)
    let log = lib.notes.first {$0.url == large}!
    lib.current = log
    waitFor("大文件模式"){log.paged && log.reader.count > 2}
    log.reader.move(2)
    spin()
    lib.open(html)
    _ = try requireWeb(lib.current!)
    lib.open(md)
    _ = try requireWeb(lib.current!)
    lib.activity.trim(lib,keep:1)
    lib.current = document
    waitFor("重新挂载 PDF"){document.reader.pdf?.currentPage != nil}
    document.reader.move(1)
    waitFor("确认阅读位置"){document.reader.position == 1}
    lib.rememberTabs()
    let session = Library()
    session.restoreFolder()
    precondition(session.notes.map(\.url) == lib.notes.map(\.url) && session.current?.url == pdf)
    window.contentView = NSHostingView(rootView:Workspace(lib:session))
    waitFor("重建后 PDF 实际页码"){
        guard let view = session.current?.reader.pdf,let page = view.currentPage else {return false}
        return view.document?.index(for:page) == 1
    }
    session.open(large)
    let reopened = session.current!
    waitFor("重建后恢复大文件分段"){reopened.paged && reopened.reader.count > 2 && reopened.reader.position == 2}
    session.refresh.select(nil)
    print("PASS  Mixed tabs, compact window, image controls, PDF and large-file position after workspace restore")
    print("PASS  PDFKit view, search and page restore, native grid, image downsampling")
}
