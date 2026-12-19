import AppKit

// Keep the Markdown string unchanged. Only presentation attributes and list glyphs vary.
final class Writing:NSObject, NSLayoutManagerDelegate, NSTextStorageDelegate {
    private static let prefix = try! NSRegularExpression(pattern:#"^(\s*)(?:(#{1,6}[ \t]+)|(>[ \t]?)|([-+*]\s+)(\[[xX ]\]\s+)?|(\d+[.)]\s+))"#)
    private static let spans = try! NSRegularExpression(pattern:#"(?<!\\)(?:(\x60+)([^\x60]+?)\1|(\*\*|__|~~|\*|_)(?=\S)(.+?)(?<!\s)\3|!?\[([^\]]+)\]\([^)]+\))"#)
    private static let glyphKey = NSAttributedString.Key("LeafListGlyph")
    private var lastLine = -1
    private var scale:CGFloat = 0
    var colors = Palette.green {
        didSet {if oldValue != colors {fullUpdate = true}}
    }
    private var textAttributes:[NSAttributedString.Key:Any] = [:]
    private var fullUpdate = true
    private var dirty = IndexSet()
    private var edited = NSRange(location:0,length:0)
    func changed(_ old:DocumentIndex, _ new:DocumentIndex, storage:NSTextStorage?) {
        guard let storage, old.starts.count == new.starts.count, old.fences == new.fences,
              old.code == new.code, edited.location != NSNotFound, edited.location <= storage.length else {
            fullUpdate = true
            return
        }
        let start = new.line(at:edited.location)
        let end = new.line(at:NSMaxRange(edited))
        dirty.insert(integersIn:max(0,start-1)...min(new.starts.count-1,end+1))
    }
    func textStorage(_ textStorage:NSTextStorage,didProcessEditing mask:NSTextStorageEditActions,range:NSRange,changeInLength delta:Int) {
        if mask.contains(.editedCharacters) { edited = range }
    }

    func apply(to view:NSTextView, note:Note, zoom:CGFloat) {
        guard !view.hasMarkedText(), let storage = view.textStorage, storage.length == note.text.utf16.count else { return }
        let index = note.index
        let line = index.line(at:view.selectedRange().location)
        let all = fullUpdate || scale != zoom
        guard all || !dirty.isEmpty || line != lastLine else {return}
        scale = zoom
        let accent = colors.color(colors.accent)
        let base = 17*zoom
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 6*zoom
        style.paragraphSpacing = 2*zoom
        textAttributes = [.font:NSFont.systemFont(ofSize:base),.foregroundColor:colors.color(colors.text),.paragraphStyle:style]
        storage.beginEditing()
        let source = storage.string as NSString
        if all {storage.setAttributes(textAttributes,range:NSRange(location:0,length:storage.length))}
        let rows = all ? IndexSet(integersIn:index.starts.indices) : dirty.union(IndexSet([lastLine,line]))
        dirty.removeAll()
        let levels = Dictionary(index.headings.map { ($0.line,$0.level) }, uniquingKeysWith: min)
        for i in rows where index.starts.indices.contains(i) {
            let r = index.lineRange(i,length:storage.length)
            if !all { storage.setAttributes(textAttributes,range:NSRange(location:r.location,length:r.length + (i+1 < index.starts.count ? 1 : 0))) }
            let active = i == line
            func paint(_ attrs:[NSAttributedString.Key:Any],_ range:NSRange) {
                if range.length > 0 {storage.addAttributes(attrs,range:range)}
            }
            func marker(_ range:NSRange) {
                if active {paint([.foregroundColor:accent.withAlphaComponent(0.65)],range)}
                else {paint([.foregroundColor:NSColor.clear,.font:NSFont.systemFont(ofSize:0.01)],range)}
            }
            if r.length == 0 {
                if i+1 < index.starts.count {paint([.font:NSFont.systemFont(ofSize:(active ? 17 : 7)*zoom)],NSRange(location:r.location,length:1))}
                continue
            }
            let mono = NSFont.monospacedSystemFont(ofSize:base*0.88,weight:.regular)
            let soft = colors.color(colors.soft)
            if index.code.contains(i) {
                paint([.font:mono,.backgroundColor:soft],r)
                if index.fences.contains(i) {marker(r)}
                continue
            }
            let s = source.substring(with:r)
            var size = base
            if let level = levels[i] {
                size = CGFloat([32,25,21,19,18,17][level-1])*zoom
                paint([.font:NSFont.systemFont(ofSize:size,weight:.bold),.foregroundColor:colors.color(colors.title)],r)
            } else if s.hasPrefix("|") {
                paint([.font:mono,.backgroundColor:soft],r)
            }
            let local = NSRange(location:0,length:r.length)
            if let m = Self.prefix.firstMatch(in:s,range:local)?.adjustingRanges(offset:r.location) {
                if m.range(at:2).length > 0 {marker(m.range(at:2))}
                if m.range(at:3).length > 0 {
                    let p = style.mutableCopy() as! NSMutableParagraphStyle
                    p.firstLineHeadIndent = 14
                    p.headIndent = 14
                    paint([.paragraphStyle:p,.foregroundColor:colors.color(colors.muted),.backgroundColor:soft],r)
                    marker(m.range(at:3))
                }
                if m.range(at:4).length > 0 {
                    let bullet = m.range(at:4)
                    let task = m.range(at:5)
                    if active {marker(bullet);marker(task)}
                    else {
                        let symbol = task.length == 0 ? "•" : (source.substring(with:task).lowercased().contains("x") ? "☑" : "☐")
                        paint([Self.glyphKey:symbol,.foregroundColor:accent],NSRange(location:bullet.location,length:1))
                        if task.length > 0 {marker(task)}
                    }
                }
                if m.range(at:6).length > 0 {paint([.foregroundColor:accent],m.range(at:6))}
            }
            for result in Self.spans.matches(in:s,range:local) {
                let m = result.adjustingRanges(offset:r.location)
                let content:NSRange
                if m.range(at:1).length > 0 {
                    content = m.range(at:2)
                    paint([.font:mono,.foregroundColor:accent,.backgroundColor:soft],content)
                } else if m.range(at:3).length > 0 {
                    content = m.range(at:4)
                    switch source.substring(with:m.range(at:3)) {
                    case "~~":paint([.strikethroughStyle:1,.foregroundColor:colors.color(colors.muted)],content)
                    case "*","_":paint([.obliqueness:0.18],content)
                    default:paint([.font:NSFont.systemFont(ofSize:size,weight:.bold)],content)
                    }
                } else {
                    content = m.range(at:5)
                    paint([.foregroundColor:accent,.underlineStyle:1],content)
                }
                marker(NSRange(location:m.range.location,length:content.location-m.range.location))
                marker(NSRange(location:NSMaxRange(content),length:NSMaxRange(m.range)-NSMaxRange(content)))
            }
        }
        lastLine = line
        fullUpdate = false
        storage.endEditing()
        view.typingAttributes = textAttributes
    }

    func layoutManager(_ manager:NSLayoutManager,shouldGenerateGlyphs glyphs:UnsafePointer<CGGlyph>,properties:UnsafePointer<NSLayoutManager.GlyphProperty>,characterIndexes indexes:UnsafePointer<Int>,font:NSFont,forGlyphRange range:NSRange) -> Int {
        guard let storage = manager.textStorage else {return 0}
        var edited:[CGGlyph]?
        for i in 0..<range.length where indexes[i] < storage.length {
            guard let symbol = storage.attribute(Self.glyphKey,at:indexes[i],effectiveRange:nil) as? String else { continue }
            var c = symbol.utf16.first!, g:CGGlyph = 0
            if CTFontGetGlyphsForCharacters(font,&c,&g,1) {
                if edited == nil {edited = Array(UnsafeBufferPointer(start:glyphs,count:range.length))}
                edited?[i] = g
            }
        }
        guard let edited else {return 0}
        manager.setGlyphs(edited,properties:properties,characterIndexes:indexes,font:font,forGlyphRange:range)
        return range.length
    }
}
