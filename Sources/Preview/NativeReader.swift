import SwiftUI
import PDFKit
import ImageIO

// Keep only lightweight navigation state when a tab's native view is detached.
final class ReaderState:ObservableObject {
    struct Find:Equatable {
        let id = UUID()
        var query = ""
        var step = 0
    }
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var request = Find()
    @Published var message = ""
    @Published var sidebar = false
    @Published var position = 0
    @Published var count = 0
    @Published var rotation = 0
    var tableRow = 0
    weak var pdf:PDFView?

    func move(_ index:Int) {
        guard (0..<count).contains(index) else {return}
        if let pdf {
            if let page = pdf.document?.page(at:index) {pdf.go(to:page)}
        } else {position = index}
    }
    func find(_ query:String,_ step:Int) {
        message = ""
        request = Find(query:query,step:step)
    }
}

struct PageButtons:View {
    @ObservedObject var state:ReaderState
    @State private var page = ""
    var body:some View {
        Tool(icon:"chevron.left",label:"上一页"){state.move(state.position-1)}.disabled(state.position == 0)
        TextField("页码",text:$page)
            .frame(width:52).multilineTextAlignment(.center).accessibilityLabel("跳转到页码")
            .onChange(of:state.position,initial:true){page = String(state.position+1)}
            .onSubmit {
                if let value = Int(page),value > 0 {state.move(value-1)}
                page = String(state.position+1)
            }
        Text("/ \(state.count)").monospacedDigit()
        Tool(icon:"chevron.right",label:"下一页"){state.move(state.position+1)}.disabled(state.position+1 >= state.count)
    }
}

private struct PDFCanvas:NSViewRepresentable {
    let note:Note
    let document:PDFDocument
    let fit:Bool
    let zoom:Double
    let sidebar:Bool
    final class Coordinator:NSObject {
        weak var note:Note?
        let view = PDFView()
        let thumbnails = PDFThumbnailView()
        var lastZoom:Double?
        var lastFit:Bool?
        @objc func pageChanged() {
            guard let document = view.document,let page = view.currentPage else {return}
            let index = document.index(for:page)
            DispatchQueue.main.async { [weak self] in
                guard let self,let state = self.note?.reader,state.pdf === self.view,index < state.count else {return}
                if state.position != index {state.position = index}
            }
        }
        @objc func scaleChanged() {
            let factor = view.scaleFactor
            DispatchQueue.main.async { [weak self] in
                guard let self,let note = self.note,note.reader.pdf === self.view,
                      self.view.scaleFactor == factor,factor > 0 else {return}
                self.lastZoom = factor
                if note.zoom != factor {note.zoom = factor}
                if note.fitWidth != self.view.autoScales {note.fitWidth = self.view.autoScales}
            }
        }
    }
    func makeCoordinator()->Coordinator {Coordinator()}
    func makeNSView(context:Context)->NSStackView {
        let c = context.coordinator
        c.note = note
        let view = c.view
        view.displayMode = .singlePageContinuous
        view.document = document
        c.thumbnails.pdfView = view
        c.thumbnails.thumbnailSize = NSSize(width:92,height:128)
        c.thumbnails.widthAnchor.constraint(equalToConstant:122).isActive = true
        let stack = NSStackView(views:[c.thumbnails,view])
        stack.spacing = 0
        stack.alignment = .height
        note.reader.pdf = view
        let initial = min(note.reader.position,document.pageCount-1)
        DispatchQueue.main.async { [weak c] in
            guard let c,let state = c.note?.reader,state.pdf === c.view else {return}
            state.count = document.pageCount
            state.position = initial
            if let page = document.page(at:initial) {c.view.go(to:page)}
            NotificationCenter.default.addObserver(c,selector:#selector(c.pageChanged),name:.PDFViewPageChanged,object:c.view)
            NotificationCenter.default.addObserver(c,selector:#selector(c.scaleChanged),name:.PDFViewScaleChanged,object:c.view)
            c.scaleChanged()
        }
        return stack
    }
    func updateNSView(_ stack:NSStackView,context:Context) {
        let c = context.coordinator
        c.thumbnails.isHidden = !sidebar
        if c.lastFit != fit || (!fit && c.lastZoom != zoom) {
            c.lastFit = fit
            c.lastZoom = zoom
            c.view.autoScales = fit
            if !fit {c.view.scaleFactor = zoom}
        }
    }
    static func dismantleNSView(_ stack:NSStackView,coordinator c:Coordinator) {
        NotificationCenter.default.removeObserver(c)
        if c.note?.reader.pdf === c.view {c.note?.reader.pdf = nil}
        c.view.clearSelection()
        c.thumbnails.pdfView = nil
        // Let the view and its document leave together. PDFKit can still be
        // drawing the outgoing selection while SwiftUI removes the stack.
        c.note = nil
    }
}

struct PDFReader:View {
    @ObservedObject var note:Note
    @ObservedObject var state:ReaderState
    @State private var document:PDFDocument?
    @State private var failed = false
    private func outline(_ root:PDFOutline)->AnyView {
        AnyView(ForEach(0..<root.numberOfChildren,id:\.self) { i in
            if let item = root.child(at:i) {
                let label = item.label ?? "未命名"
                if item.numberOfChildren > 0 {
                    Menu(label) {
                        Button("前往本节"){jump(item)}
                        outline(item)
                    }
                } else {Button(label){jump(item)}}
            }
        })
    }
    private func jump(_ item:PDFOutline) {
        if let target = item.destination ?? (item.action as? PDFActionGoTo)?.destination {state.pdf?.go(to:target)}
    }
    var body:some View {
        if let document {
            VStack(spacing:0) {
                PDFCanvas(note:note,document:document,fit:note.fitWidth,zoom:note.zoom,sidebar:state.sidebar)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
                Divider()
                HStack {
                    if let root = document.outlineRoot,root.numberOfChildren > 0 {
                        Menu("目录"){outline(root)}.fixedSize()
                    }
                    Text("PDF · 只读").foregroundStyle(.secondary)
                    Spacer()
                    PageButtons(state:state)
                    Spacer()
                    Text("\(Int(note.zoom*100))%").monospacedDigit()
                }.padding(.horizontal,12).frame(height:34)
            }.task(id:state.request) {
                let request = state.request
                if request.query.isEmpty {state.pdf?.clearSelection();return}
                if request.step == 0 {try? await Task.sleep(for:.milliseconds(250))}
                guard !Task.isCancelled,let view = state.pdf else {return}
                state.message = "查找中…"
                let backwards = request.step < 0
                let options:NSString.CompareOptions = backwards ? [.caseInsensitive,.backwards] : [.caseInsensitive]
                let selection = request.step == 0 ? nil : view.currentSelection
                let origin = selection?.pages.first
                let count = document.pageCount
                let start = origin.map {document.index(for:$0)} ?? (backwards ? count-1 : 0)
                // Look at one page at a time. Never queue a synchronous whole-document
                // search on the UI thread or hold thousands of PDFSelection objects.
                for offset in 0..<(count + (origin == nil ? 0 : 1)) {
                    await Task.yield()
                    guard !Task.isCancelled,view.document === document else {return}
                    let index = (start + count + (backwards ? -offset : offset)) % count
                    guard let page = document.page(at:index),let text = page.string as NSString? else {continue}
                    var range = NSRange(location:0,length:text.length)
                    if offset == 0,let selection,selection.numberOfTextRanges(on:page) > 0 {
                        let current = selection.range(at:0,on:page)
                        if NSMaxRange(current) <= text.length {
                            if backwards {range.length = current.location}
                            else {range = NSRange(location:NSMaxRange(current),length:text.length-NSMaxRange(current))}
                        }
                    }
                    let found = text.range(of:request.query,options:options,range:range)
                    if found.location != NSNotFound,let hit = page.selection(for:found) {
                        state.message = ""
                        view.setCurrentSelection(hit,animate:false)
                        view.go(to:hit)
                        return
                    }
                }
                view.clearSelection()
                state.message = "未找到"
            }
        } else if failed {
            ContentUnavailableView("PDF 已加密或无法读取",systemImage:"doc.richtext",description:Text("可通过标签页右键菜单用其他应用打开。"))
        } else {
            ProgressView().task {
                let file = note.url
                guard let pdf = try? await readInBackground({PDFDocument(url:file)}),!pdf.isLocked,pdf.pageCount > 0 else {
                    failed = !Task.isCancelled
                    return
                }
                document = pdf
            }
        }
    }
}

struct ImageReader:View {
    @ObservedObject var note:Note
    @ObservedObject var state:ReaderState
    @State private var bitmap:CGImage?
    @State private var failed = false
    nonisolated static func thumbnail(_ file:URL)->CGImage? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL,nil) else {return nil}
        return CGImageSourceCreateThumbnailAtIndex(source,0,[
            kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceCreateThumbnailWithTransform:true,
            kCGImageSourceThumbnailMaxPixelSize:4096,
            kCGImageSourceShouldCacheImmediately:true
        ] as CFDictionary)
    }
    var body:some View {
        if let bitmap {
            GeometryReader { bounds in
                let w = CGFloat(bitmap.width),h = CGFloat(bitmap.height)
                let rotated = state.rotation % 2 == 1
                let width = rotated ? h : w,height = rotated ? w : h
                let fit = min(1,bounds.size.width/width,bounds.size.height/height)
                let scale = note.fitWidth ? fit : note.zoom
                ScrollView([.horizontal,.vertical]) {
                    Image(decorative:bitmap,scale:1).resizable()
                        .frame(width:w*scale,height:h*scale)
                        .rotationEffect(.degrees(Double(state.rotation)*90))
                        .frame(width:width*scale,height:height*scale)
                        .frame(minWidth:bounds.size.width,minHeight:bounds.size.height)
                }.onChange(of:scale,initial:true) {if note.fitWidth {note.zoom = scale}}
            }
        } else if failed {FilePreview(note:note)}
        else {
            ProgressView().task {
                let file = note.url
                bitmap = try? await readInBackground {Self.thumbnail(file)}
                failed = bitmap == nil && !Task.isCancelled
            }
        }
    }
}
