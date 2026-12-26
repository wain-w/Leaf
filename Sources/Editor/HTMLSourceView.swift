import AppKit

// TextKit lays out a whole paragraph even when only a few characters are visible.
// Split exceptionally long HTML runs in the text storage, never in the document.
// An attributed separator survives native undo without reserving a source character.
final class HTMLSourceView:NSTextView, NSTextStorageDelegate {
    private static let boundary = NSAttributedString.Key("LeafLayoutBoundary")
    private static let chunk = 8192
    private var breaks = [Int]()
    var segmented:Bool {!breaks.isEmpty}

    private func segmentedText(_ text:String) -> NSMutableAttributedString? {
        guard text.utf8.count > Self.chunk else {return nil}
        let source = text as NSString
        let result = NSMutableAttributedString()
        var start = 0, copied = 0
        var attributes = typingAttributes
        attributes.removeValue(forKey:Self.boundary)
        while start < source.length {
            var end = 0, contents = 0
            source.getLineStart(nil,end:&end,contentsEnd:&contents,for:NSRange(location:start,length:0))
            while contents-start > Self.chunk {
                let split = NSMaxRange(source.rangeOfComposedCharacterSequence(at:start+Self.chunk-1))
                if split >= contents {break}
                result.append(NSAttributedString(string:source.substring(with:NSRange(location:copied,length:split-copied)),attributes:attributes))
                var marker = attributes
                marker[Self.boundary] = true
                result.append(NSAttributedString(string:"\u{2029}",attributes:marker))
                copied = split
                start = split
            }
            start = end
        }
        guard copied > 0 else {return nil}
        result.append(NSAttributedString(string:source.substring(from:copied),attributes:attributes))
        return result
    }

    func loadSource(_ text:String) {
        textStorage?.delegate = nil
        breaks.removeAll(keepingCapacity:true)
        let content = segmentedText(text)
        layoutManager?.allowsNonContiguousLayout = content != nil
        layoutManager?.backgroundLayoutEnabled = content == nil
        if let content {
            // Read the markers before TextKit can trigger font fallback for the entire file.
            content.enumerateAttribute(Self.boundary,in:NSRange(location:0,length:content.length)) { value, range, _ in
                if value != nil {breaks.append(range.location)}
            }
            textStorage?.setAttributedString(content)
        }
        else {string = text}
        textStorage?.delegate = self
    }

    func textStorage(_ storage:NSTextStorage,didProcessEditing mask:NSTextStorageEditActions,
                     range:NSRange,changeInLength delta:Int) {
        guard mask.contains(.editedCharacters),layoutManager?.allowsNonContiguousLayout == true else {return}
        let oldEnd = NSMaxRange(range)-delta
        let first = breaks.firstIndex {$0 >= range.location} ?? breaks.count
        let end = breaks[first...].firstIndex {$0 >= oldEnd} ?? breaks.count
        for i in end..<breaks.count {breaks[i] += delta}
        // Undo can restore a marker. A literal U+2029 is still part of the source.
        var inserted = [Int]()
        let source = storage.string as NSString
        var start = range.location
        while start < NSMaxRange(range) {
            let i = source.range(of:"\u{2029}",options:.literal,range:NSRange(location:start,length:NSMaxRange(range)-start)).location
            if i == NSNotFound {break}
            if storage.attribute(Self.boundary,at:i,effectiveRange:nil) != nil {
                inserted.append(i)
            }
            start = i+1
        }
        breaks.replaceSubrange(first..<end,with:inserted)
    }

    override func insertText(_ string:Any,replacementRange:NSRange) {
        if typingAttributes[Self.boundary] != nil {typingAttributes.removeValue(forKey:Self.boundary)}
        if let text = string as? String, let content = segmentedText(text) {
            layoutManager?.allowsNonContiguousLayout = true
            layoutManager?.backgroundLayoutEnabled = false
            super.insertText(content,replacementRange:replacementRange)
        } else {super.insertText(string,replacementRange:replacementRange)}
    }

    func sourceText(_ range:NSRange) -> String {
        let text = string as NSString
        var start = range.location
        let result = NSMutableString(capacity:range.length)
        for i in breaks where NSLocationInRange(i,range) {
            result.append(text.substring(with:NSRange(location:start,length:i-start)))
            start = i+1
        }
        result.append(text.substring(with:NSRange(location:start,length:NSMaxRange(range)-start)))
        return result as String
    }

    func sourceOffset(_ position:Int) -> Int {
        position - breaks.prefix(while:{$0 < position}).count
    }
    func displayOffset(_ position:Int) -> Int {
        var offset = position
        for i in breaks {
            if i > offset {break}
            offset += 1
        }
        return offset
    }

    override func readSelection(from pasteboard:NSPasteboard,type:NSPasteboard.PasteboardType) -> Bool {
        if type == .string, let text = pasteboard.string(forType:type), segmented || text.utf8.count > Self.chunk {
            guard isEditable else {return false}
            insertText(text,replacementRange:selectedRange())
            return true
        }
        return super.readSelection(from:pasteboard,type:type)
    }

    override func writeSelection(to pasteboard:NSPasteboard,type:NSPasteboard.PasteboardType) -> Bool {
        guard segmented, type == .string else {return super.writeSelection(to:pasteboard,type:type)}
        return pasteboard.setString(sourceText(selectedRange()),forType:type)
    }
}

extension NSTextView {
    var sourceSelection:NSRange {
        let range = selectedRange()
        guard let html = self as? HTMLSourceView else {return range}
        let start = html.sourceOffset(range.location)
        return NSRange(location:start,length:html.sourceOffset(NSMaxRange(range))-start)
    }
    func displayRange(_ range:NSRange) -> NSRange {
        guard let html = self as? HTMLSourceView else {return range}
        let start = html.displayOffset(range.location)
        return NSRange(location:start,length:html.displayOffset(NSMaxRange(range))-start)
    }
}
