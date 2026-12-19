import Foundation
import WebKit

extension Library {
    func follow(_ raw:String,from origin:Note) {
        // Protocol-relative links would otherwise inherit the private leaf-local scheme.
        if raw.hasPrefix("//") {
            if let url = URL(string:"https:" + raw) {openWebLink(url,from:origin)}
            return
        }
        let allowed = CharacterSet.urlFragmentAllowed.union(CharacterSet(charactersIn:"#%"))
        guard current === origin, let encoded = raw.addingPercentEncoding(withAllowedCharacters:allowed),
              let parts = URLComponents(string:encoded),
              parts.host == nil || parts.host == "", parts.scheme == nil || parts.scheme == "file" else {return}
        let path = parts.path
        let base = origin.url.deletingLastPathComponent()
        let target = (path.isEmpty ? origin.url : URL(fileURLWithPath:path,relativeTo:base)).standardizedFileURL.resolvingSymlinksInPath()
        guard formats.contains(target.pathExtension.lowercased()) else {
            _ = ask("无法打开此链接","Leaf 支持 Markdown、HTML 和纯文本文档。")
            return
        }
        if !target.path.hasPrefix(base.path + "/") && !(root.map{target.path.hasPrefix($0.path + "/")} ?? false) {
            guard ask("打开文件夹之外的文档？",target.path,["打开","取消"]) == 0 else {return}
        }
        guard (try? target.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile) == true else {
            _ = ask("找不到链接的文档",target.path)
            return
        }
        open(target)
        guard let note = current, note.url == target else {return}
        if note.mode != .split { note.mode = .read }
        if let fragment = parts.fragment, !fragment.isEmpty {
            note.navigation.anchor = fragment
            note.navigation.preview?.locate()
        }
    }
}

extension LocalPage {
    func locate() {
        guard ready, let fragment = note.navigation.anchor, let web else {return}
        note.navigation.anchor = nil
        web.callAsyncJavaScript("return LeafPage.locate(target)",arguments:["target":fragment],in:nil,in:.defaultClient) { [weak self] result in
            guard let self,case .success(let id) = result, let index = id as? Int else {return}
            if self.note.index.headings.indices.contains(index) {
                self.note.navigation.active = index
                self.note.navigation.editor?.jump(self.note.index.headings[index])
            }
        }
    }
}
