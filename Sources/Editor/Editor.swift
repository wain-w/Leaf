import SwiftUI

struct Editor:NSViewRepresentable {
    @Environment(\.leafPalette) private var colors
    @ObservedObject var note:Note
    let zoom:Double
    let live:Bool
    class Handler:NSObject,NSTextViewDelegate {
        let note:Note
        let writing = Writing()
        weak var view:NSTextView?
        var palette:Palette?
        var zoom:CGFloat = 1
        var live = false
        var styling = false
        var scheduled = false
        var receiving = false
        var initialized = false
        init(_ note:Note) { self.note = note }
        func reloadText() {
            guard let view else {return}
            let top = view.visibleRect.minY
            initialized = false
            view.breakUndoCoalescing()
            view.string = note.text
            view.undoManager?.removeAllActions()
            view.setSelectedRange(note.selection)
            writing.changed(note.index,note.index,storage:nil)
            updateStyle()
            if let box = view.textContainer { view.layoutManager?.ensureLayout(for:box) }
            move(to:top)
            initialized = true
        }
        func textDidChange(_ notification:Notification) {
            guard let view else {return}
            let previous = note.index
            note.text = view.string
            writing.changed(previous, note.index, storage:view.textStorage)
            schedule()
        }
        func textViewDidChangeSelection(_ notification:Notification) {
            if !styling && live {schedule()}
        }
        func schedule() {
            guard !scheduled else {return}
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else {return}
                scheduled = false
                updateStyle()
            }
        }
        func updateStyle() {
            guard let view, live, !view.hasMarkedText() else {return}
            styling = true
            writing.apply(to:view,note:note,zoom:zoom)
            styling = false
        }
        func y(_ line:Int) -> CGFloat {
            guard let view,let lm = view.layoutManager,let box = view.textContainer else {return 0}
            let index = note.index
            guard index.starts.indices.contains(line), index.starts[line] < (view.string as NSString).length else {
                return view.bounds.height
            }
            let rect = lm.boundingRect(forGlyphRange:lm.glyphRange(forCharacterRange:NSRange(location:index.starts[line],length:1),actualCharacterRange:nil),in:box)
            return rect.minY + view.textContainerOrigin.y
        }
        var maximum:CGFloat {
            guard let view else {return 0}
            return max(0,view.bounds.height - view.visibleRect.height)
        }
        func move(to y:CGFloat) {
            guard let clip = view?.enclosingScrollView?.contentView else {return}
            receiving = true
            clip.scroll(to:NSPoint(x:0,y:max(0,min(maximum,y))))
            view?.enclosingScrollView?.reflectScrolledClipView(clip)
            receiving = false
        }
        func jump(_ heading:Heading) {
            guard let view,note.index.starts.indices.contains(heading.line) else {return}
            view.setSelectedRange(NSRange(location:note.index.starts[heading.line],length:0))
            updateStyle()
            move(to:y(heading.line)-20)
        }
        func follow(line:Double,progress:Double) {
            guard !live, maximum > 0 else {return}
            if line < 0 || progress <= 0 || progress >= 0.9999 {
                move(to:progress*maximum)
            } else {
                let i = Int(line)
                let start = y(i)
                move(to:start + (line-Double(i))*(y(i+1)-start)-20)
            }
        }
        @objc func scrolled() {
            guard initialized, !receiving, !styling, let view, !view.hasMarkedText(), let lm = view.layoutManager,
                  let container = view.textContainer, maximum > 0 else {return}
            let top = max(0,view.visibleRect.minY)
            let progress = min(1,top/maximum)
            let yy = top+20
            let position = lm.characterIndex(for:NSPoint(x:1,y:max(0,yy-view.textContainerOrigin.y)),in:container,fractionOfDistanceBetweenInsertionPoints:nil)
            let i = note.index.line(at:position)
            let start = y(i)
            let fraction = min(1,max(0,(yy-start)/max(1,y(i+1)-start)))
            let line = Double(i) + fraction
            DispatchQueue.main.async { [weak self] in
                guard let self, self.note.navigation.editor === self else {return}
                note.navigation.highlight(i,in:note)
                if note.navigation.linked {note.navigation.preview?.follow(line:line,progress:progress)}
            }
        }
    }
    func makeCoordinator()->Handler { Handler(note) }
    func makeNSView(context:Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let editor = scroll.documentView as! NSTextView
        let handler = context.coordinator
        handler.view = editor
        handler.zoom = zoom
        handler.live = live
        handler.writing.colors = colors
        note.navigation.editor = handler
        editor.isRichText = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.usesFindBar = true
        editor.allowsUndo = true
        editor.textContainerInset = live ? NSSize(width:34,height:32) : NSSize(width:20,height:21)
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 5
        editor.defaultParagraphStyle = style
        editor.string = note.text
        let length = (editor.string as NSString).length
        let selection = note.selection
        editor.setSelectedRange(NSMaxRange(selection) <= length ? selection : NSRange(location:length,length:0))
        editor.delegate = handler
        if live {
            editor.textStorage?.delegate = handler.writing
            editor.layoutManager?.delegate = handler.writing
            handler.updateStyle()
        }
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(handler,selector:#selector(Handler.scrolled),name:NSView.boundsDidChangeNotification,object:scroll.contentView)
        DispatchQueue.main.async {
            guard note.navigation.editor === handler else {return}
            if let heading = note.navigation.resumeEditor {
                handler.jump(heading)
                note.navigation.resumeEditor = nil
            } else {
                handler.move(to:note.editOffset.y)
            }
            if note.library?.findFocus == nil {editor.window?.makeFirstResponder(editor)}
            handler.initialized = true
            handler.revealSearch()
            if note.navigation.linked {handler.scrolled()}
        }
        return scroll
    }
    func updateNSView(_ scroll:NSScrollView,context:Context) {
        let editor = scroll.documentView as! NSTextView
        let handler = context.coordinator
        if handler.palette != colors {
            handler.palette = colors
            handler.writing.colors = colors
            scroll.backgroundColor = colors.color(colors.background)
            editor.backgroundColor = scroll.backgroundColor
            editor.insertionPointColor = colors.color(colors.accent)
            if !live {editor.textColor = colors.color(colors.text)}
        }
        if live {
            context.coordinator.zoom = zoom
            context.coordinator.schedule()
        } else if editor.font?.pointSize != 15*zoom { editor.font = .monospacedSystemFont(ofSize:15*zoom,weight:.regular) }
    }
    static func dismantleNSView(_ scroll:NSScrollView,coordinator:Handler) {
        let editor = scroll.documentView as! NSTextView
        NotificationCenter.default.removeObserver(coordinator)
        coordinator.initialized = false
        coordinator.note.selection = editor.selectedRange()
        coordinator.note.editOffset = scroll.contentView.bounds.origin
        editor.delegate = nil
        editor.layoutManager?.delegate = nil
        editor.textStorage?.delegate = nil
    }
}
