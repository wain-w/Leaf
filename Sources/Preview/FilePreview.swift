import SwiftUI
import QuickLookUI

struct FilePreview:NSViewRepresentable {
    let note:Note

    func makeNSView(context:Context) -> QLPreviewView {
        let view = QLPreviewView(frame:.zero,style:.normal)!
        view.shouldCloseWithWindow = false
        view.previewItem = note.url as NSURL
        return view
    }

    func updateNSView(_ view:QLPreviewView,context:Context) {}

    static func dismantleNSView(_ view:QLPreviewView,coordinator:()) {
        view.close()
    }
}
