import SwiftUI
import QuickLookUI

struct FilePreview:NSViewRepresentable {
    @ObservedObject var note:Note
    final class Coordinator {
        var revision:Int
        init(_ revision:Int) {self.revision = revision}
    }
    func makeCoordinator() -> Coordinator {Coordinator(note.reloadID)}

    func makeNSView(context:Context) -> QLPreviewView {
        let view = QLPreviewView(frame:.zero,style:.normal)!
        view.shouldCloseWithWindow = false
        view.previewItem = note.url as NSURL
        return view
    }

    func updateNSView(_ view:QLPreviewView,context:Context) {
        if context.coordinator.revision != note.reloadID {
            context.coordinator.revision = note.reloadID
            view.refreshPreviewItem()
        }
    }

    static func dismantleNSView(_ view:QLPreviewView,coordinator:Coordinator) {
        view.close()
    }
}
