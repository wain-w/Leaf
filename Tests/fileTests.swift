import SwiftUI
import WebKit

func fileTests(_ root:URL) throws {
    let dir = root
    let fm = FileManager.default
    try fm.createDirectory(at:dir.appendingPathComponent("子文件夹"),withIntermediateDirectories:true)
    let library = Library()
    library.open(dir)
    for ext in ["md","html","txt"] {
        let url = dir.appendingPathComponent("回写测试."+ext)
        let content = "\u{FEFF}# 测试\r\n第二行\r\n"
        try Data(content.utf8).write(to:url)
        library.open(url)
        library.open(url)
        let note = library.current!
        precondition(note.text == "# 测试\n第二行\n")
        note.text += "第三行\n"
        try note.write()
        let actual = try Data(contentsOf:url)
        precondition(actual == Data((content+"第三行\r\n").utf8))
        note.text += "changed locally"
        try Data("external change".utf8).write(to:url)
        do { try note.write(); fatalError() } catch { print(ext,"conflict OK") }
        let kept = try Data(contentsOf:url)
        precondition(kept == Data("external change".utf8))
    }
    precondition(library.notes.count == 3)
    let entries = try Entry.children(dir)
    precondition(entries.first?.folder == true && entries.count == 4)
    print("Folder, tabs, round-trip OK")
    let invalid = dir.appendingPathComponent("子文件夹/错误编码.txt")
    try Data([0xff,0xfe,0x00]).write(to:invalid)
    do { _ = try Note(invalid); fatalError() } catch { print("invalid UTF-8 rejected") }


    let source = "# Leaf\n\n**文本**\n\n|条目|值|\n|-|-|\n|a|b|\n\n<script>alert(1)</script>"
    let body = quickPage(source).components(separatedBy:"</style>").last!

    precondition(body.contains("<h1>Leaf</h1>") && body.contains("<strong>文本</strong>") && body.contains("<table>") && !body.contains("<script>"))
}
