import AppKit

enum MarkdownFormat:Equatable {
    case heading(Int), bullet, numbered, quote, bold, italic, codeBlock

    func apply(to note:Note) {
        guard note.kind == .md, note.canEdit, note.mode != .read,
              let view = note.navigation.editor?.view, view.isEditable,
              !view.hasMarkedText(), view.selectedRanges.count == 1 else {NSSound.beep();return}
        let source = view.string as NSString
        let selection = view.selectedRange()
        var range = selection
        var next = selection
        let replacement:String
        switch self {
        case .bold,.italic:
            let mark = self == .bold ? "**" : "*"
            let size = mark.utf16.count
            let end = NSMaxRange(selection)
            let text = source.substring(with:selection)
            // Three stars combine bold and italic. Remove only the requested style.
            var stars = 0
            while stars < 3, selection.location > stars, end+stars < source.length,
                  source.character(at:selection.location-stars-1) == 42, source.character(at:end+stars) == 42 {
                stars += 1
            }
            if stars == size || stars == 3 {
                range = NSRange(location:selection.location-size,length:selection.length+2*size)
                replacement = text
                next.location -= size
            } else {
                replacement = mark + text + mark
                next.location += size
            }
        case .codeBlock:
            let text = source.substring(with:selection)
            var run = 0, longest = 0
            for byte in text.utf8 {
                run = byte == 96 ? run+1 : 0
                longest = max(longest,run)
            }
            let fence = String(repeating:"`",count:max(3,longest+1))
            let start = selection.location, end = NSMaxRange(selection)
            let before = start > 0 && source.character(at:start-1) != 10 ? "\n" : ""
            let after = end < source.length && source.character(at:end) != 10 ? "\n" : ""
            let opening = before + fence + "\n"
            replacement = opening + text + (text.hasSuffix("\n") ? "" : "\n") + fence + after
            next.location += opening.utf16.count
        default:
            var start = 0, end = 0
            source.getLineStart(&start,end:nil,contentsEnd:&end,for:selection)
            range = NSRange(location:start,length:end-start)
            let lines = source.substring(with:range).components(separatedBy:"\n")
            let markers = lines.map { lines.count > 1 && $0.trimmingCharacters(in:.whitespaces).isEmpty ? nil : marker(in:$0) }
            guard markers.contains(where:{$0 != nil}) else {return}
            let remove = markers.allSatisfy { $0?.same ?? true }
            var number = 0
            var output = [String]()
            for (line,marker) in zip(lines,markers) {
                guard let marker else {output.append(line);continue}
                number += 1
                let prefix = remove ? "" : linePrefix(number)
                output.append((line as NSString).replacingCharacters(in:marker.range,with:prefix))
                if selection.length == 0 {
                    next.location = max(start+marker.range.location+prefix.utf16.count,
                                        selection.location+prefix.utf16.count-marker.range.length)
                }
            }
            replacement = output.joined(separator:"\n")
            if selection.length > 0 {next = NSRange(location:start,length:replacement.utf16.count)}
        }
        view.window?.makeFirstResponder(view)
        view.breakUndoCoalescing()
        view.insertText(replacement,replacementRange:range)
        view.breakUndoCoalescing()
        view.setSelectedRange(next)
        view.scrollRangeToVisible(next)
    }

    private func linePrefix(_ number:Int) -> String {
        switch self {
        case .heading(let level): return String(repeating:"#",count:level)+" "
        case .bullet: return "- "
        case .numbered: return "\(number). "
        case .quote: return "> "
        default: preconditionFailure()
        }
    }

    private func marker(in line:String) -> (range:NSRange,same:Bool) {
        let indent = line.prefix {$0 == " " || $0 == "\t"}.utf16.count
        if let match = Writing.prefix.firstMatch(in:line,range:NSRange(location:0,length:line.utf16.count)),
           let group = [2,3,4,6].first(where:{match.range(at:$0).length > 0}) {
            let range = match.range(at:group)
            let same:Bool
            switch self {
            case .heading(let level):same = group == 2 && line.dropFirst(indent).prefix(while:{$0 == "#"}).count == level
            case .quote:same = group == 3
            case .bullet:same = group == 4
            case .numbered:same = group == 6
            default:preconditionFailure()
            }
            return (range,same)
        }
        return (NSRange(location:indent,length:0),false)
    }
}
