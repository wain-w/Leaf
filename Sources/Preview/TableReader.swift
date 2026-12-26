import SwiftUI

// Only row offsets are retained. pread lets the background search and visible
// cells share a descriptor without sharing a cursor or mapping a mutable file.
final class TableRows:Sendable {
    let bytes:Data?
    let file:FileHandle?
    let separator:UInt8
    let starts:[Int]
    let columns:Int
    var count:Int {starts.count-1}

    init(source:String?,url:URL,stamp:FileStamp?,separator:UInt8) throws {
        self.separator = separator
        let data = source.map {Data($0.utf8)}
        bytes = data
        let handle = try data == nil ? FileHandle(forReadingFrom:url) : nil
        file = handle
        var offsets = [0], width = 1, fields = 1, offset = 0
        var quoted = false,closed = false,empty = true,cr = false
        let invalid = problem("引号未闭合或分隔符错误")
        let limit = problem("表格超过 512 列、200 万行或单行超过 512 KiB")
        func scan(_ chunk:Data) throws {
            let bom = offset == 0 && chunk.starts(with:[239,187,191])
            if bom {offset = 3;offsets[0] = 3}
            for byte in chunk.dropFirst(bom ? 3 : 0) {
                if offset % 65536 == 0 {try Task.checkCancellation()}
                offset += 1
                if cr {
                    cr = false
                    if byte == 10 {offsets[offsets.count-1] = offset;continue}
                }
                guard offset-offsets.last! <= 524288 else {throw limit}
                if quoted {
                    if byte == 34 {quoted = false;closed = true}
                } else if byte == separator {
                    fields += 1
                    if fields > 512 {throw limit}
                    width = max(width,fields)
                    empty = true;closed = false
                } else if byte == 13 || byte == 10 {
                    cr = byte == 13
                    offsets.append(offset)
                    if offsets.count > 2_000_001 {throw limit}
                    fields = 1;empty = true;closed = false
                } else if byte == 34 && (empty || closed) {
                    quoted = true;closed = false;empty = false
                } else {
                    if closed {throw invalid}
                    empty = false
                }
            }
        }
        if let data {try scan(data)}
        if let handle {
            guard let stamp,try FileStamp(url) == stamp else {throw problem("文件已变化，请刷新")}
            while let block = try handle.read(upToCount:262144),!block.isEmpty {try scan(block)}
            guard try FileStamp(url) == stamp,offset == stamp.size else {throw problem("文件已变化，请刷新")}
        }
        if quoted {throw invalid}
        if offsets.last != offset {offsets.append(offset)}
        starts = offsets
        columns = width
    }

    func row(_ index:Int)->[String] {
        guard index >= 0,index < count else {return []}
        let range = starts[index]..<starts[index+1]
        var line:Data
        if let bytes {line = bytes[range]}
        else if let file {
            line = Data(count:range.count)
            let n = line.withUnsafeMutableBytes {pread(file.fileDescriptor,$0.baseAddress,range.count,off_t(range.lowerBound))}
            guard n == range.count else {return ["读取失败，请刷新"]}
        } else {return []}
        while line.last == 13 || line.last == 10 {line.removeLast()}
        var result = [String](), quoted = false,field = [UInt8](),closed = false
        for b in line {
            if b == 34 && (quoted || closed || field.isEmpty) {
                if closed {field.append(34)}
                quoted.toggle()
                closed = !quoted
            } else if b == separator && !quoted {
                result.append(String(decoding:field,as:UTF8.self))
                field.removeAll(keepingCapacity:true)
                closed = false
            } else {field.append(b)}
        }
        result.append(String(decoding:field,as:UTF8.self))
        return result
    }
    func find(_ term:String,from start:Int,step:Int) throws -> (Int,Int)? {
        guard count > 0 else {return nil}
        for i in 0..<count {
            if i % 128 == 0 {try Task.checkCancellation()}
            let index = (start + (step < 0 ? -i : i) + count) % count
            if let col = row(index).firstIndex(where:{$0.localizedCaseInsensitiveContains(term)}) {return (index,col)}
        }
        return nil
    }
}

private struct GridView:NSViewRepresentable {
    let rows:TableRows
    let state:ReaderState
    let zoom:Double
    let hit:(Int,Int)?
    final class Coordinator:NSObject,NSTableViewDataSource,NSTableViewDelegate {
        let rows:TableRows
        let state:ReaderState
        weak var table:NSTableView?
        var last = -1
        var values = [String]()
        var font = NSFont.systemFont(ofSize:13)
        var zoom = 0.0
        init(_ rows:TableRows,_ state:ReaderState) {self.rows = rows;self.state = state}
        func numberOfRows(in tableView:NSTableView)->Int {max(0,rows.count-1)}
        func tableView(_ tableView:NSTableView,viewFor column:NSTableColumn?,row:Int)->NSView? {
            guard let column,let i = Int(column.identifier.rawValue) else {return nil}
            if last != row {last = row;values = rows.row(row+1)}
            let id = NSUserInterfaceItemIdentifier("cell")
            let cell = tableView.makeView(withIdentifier:id,owner:nil) as? NSTextField ?? NSTextField(labelWithString:"")
            cell.identifier = id
            cell.font = font
            cell.lineBreakMode = .byTruncatingTail
            cell.stringValue = i < values.count ? values[i] : ""
            cell.toolTip = cell.stringValue
            return cell
        }
        @objc func scrolled() {
            guard let table else {return}
            let first = table.rows(in:table.visibleRect).location
            if first != NSNotFound {state.tableRow = first}
        }
    }
    func makeCoordinator()->Coordinator {Coordinator(rows,state)}
    func makeNSView(context:Context)->NSScrollView {
        let scroll = NSScrollView(), table = NSTableView()
        let c = context.coordinator
        c.table = table
        table.dataSource = c
        table.delegate = c
        table.usesAlternatingRowBackgroundColors = true
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.allowsColumnReordering = false
        table.gridStyleMask = [.solidVerticalGridLineMask]
        let header = rows.row(0)
        for i in 0..<rows.columns {
            let column = NSTableColumn(identifier:NSUserInterfaceItemIdentifier(String(i)))
            column.title = header.indices.contains(i) && !header[i].isEmpty ? header[i] : "列 \(i+1)"
            column.width = 160
            table.addTableColumn(column)
        }
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = true
        scroll.documentView = table
        DispatchQueue.main.async { [weak c] in
            guard let c,let table = c.table,let clip = table.enclosingScrollView?.contentView else {return}
            let row = min(c.state.tableRow,table.numberOfRows-1)
            if row >= 0 {table.scroll(NSPoint(x:0,y:table.rect(ofRow:row).minY))}
            clip.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(c,selector:#selector(c.scrolled),name:NSView.boundsDidChangeNotification,object:clip)
        }
        return scroll
    }
    func updateNSView(_ scroll:NSScrollView,context:Context) {
        let c = context.coordinator
        guard let table = c.table else {return}
        if c.zoom != zoom {
            c.font = .systemFont(ofSize:13*zoom)
            c.zoom = zoom
            table.rowHeight = 24*zoom
            table.reloadData()
        }
        if let (row,col) = hit {
            table.scrollColumnToVisible(col)
            if row > 0 {
                table.selectRowIndexes(IndexSet(integer:row-1),byExtendingSelection:false)
                table.scrollRowToVisible(row-1)
            } else {table.deselectAll(nil);table.scrollToBeginningOfDocument(nil)}
        }
    }
}

struct TableReader:View {
    @ObservedObject var note:Note
    @ObservedObject var state:ReaderState
    @State private var rows:TableRows?
    @State private var error:String?
    @State private var hit:(Int,Int)?
    var body:some View {
        VStack(spacing:0) {
            if let error {
                Text("\(error)，显示原文").font(.caption).padding(6)
                if note.paged,let stamp = note.diskStamp {
                    LargeText(note:note,state:state,pages:TextPages(url:note.url,stamp:stamp))
                } else {Preview(note:note,zoom:note.zoom)}
            } else if let rows {
                GridView(rows:rows,state:state,zoom:note.zoom,hit:hit).id(ObjectIdentifier(rows))
                    .task(id:state.request) {
                        let request = state.request
                        guard !request.query.isEmpty else {hit = nil;return}
                        let start = request.step == 0 ? 0 : (hit?.0 ?? 0)+request.step
                        do {
                            if request.step == 0 {try await Task.sleep(for:.milliseconds(200))}
                            state.message = "查找中…"
                            hit = try await readInBackground {try rows.find(request.query,from:start,step:request.step)}
                            state.message = hit.map {"第 \($0.0+1) 行 · 第 \($0.1+1) 列"} ?? "未找到"
                        } catch {}
                    }
                Text("\(max(0,rows.count-1)) 行数据 · \(rows.columns) 列 · 首行作为表头").font(.caption).padding(5)
            } else {ProgressView("正在读取表格…")}
        }.task(id:note.revision) {
            let source = note.paged ? nil : note.text,file = note.url,stamp = note.diskStamp
            let separator:UInt8 = note.kind == .csv ? 44 : 9
            do {
                if note.mode == .split {try await Task.sleep(for:.milliseconds(200))}
                rows = try await readInBackground {try TableRows(source:source,url:file,stamp:stamp,separator:separator)}
                error = nil
                hit = nil
            } catch {if !Task.isCancelled {rows = nil;self.error = error.localizedDescription}}
        }
    }
}
