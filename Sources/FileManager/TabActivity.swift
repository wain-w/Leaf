import Foundation

// One timer per workspace, never one per tab. Cold tabs retain their place in
// Library.tabs. A delayed pass also lets the outgoing editor finish detaching.
final class TabActivity {
    private var recent:[UUID] = []
    private var idle:DispatchWorkItem?
    private var trimScheduled = false
    private var pressure:DispatchSourceMemoryPressure?

    func select(in library:Library) {
        let live = Set(library.tabs.map(\.id))
        recent.removeAll {!live.contains($0) || $0 == library.selected?.id}
        if let id = library.selected?.id {recent.insert(id,at:0)}
        idle?.cancel()
        guard library.tabs.count > 1 else {return}
        if pressure == nil {
            let source = DispatchSource.makeMemoryPressureSource(eventMask:[.warning,.critical],queue:.main)
            source.setEventHandler { [weak library] in
                RenderCache.clear()
                if let library {library.activity.trim(library,keep:1,underPressure:true)}
            }
            pressure = source
            source.activate()
        }
        let work = DispatchWorkItem { [weak library] in
            if let library {library.activity.trim(library,keep:1)}
        }
        idle = work
        DispatchQueue.main.asyncAfter(deadline:.now()+300,execute:work)
        let limit = ProcessInfo.processInfo.isLowPowerModeEnabled ? 1 : 3
        if recent.count > limit && !trimScheduled {
            trimScheduled = true
            DispatchQueue.main.async { [weak library] in
                guard let library else {return}
                library.activity.trimScheduled = false
                library.activity.trim(library,keep:limit)
            }
        }
    }

    func trim(_ library:Library,keep:Int,underPressure:Bool = false) {
        let protected = Set(recent.prefix(keep)).union(library.pinned).union(library.liveForms)
        for tab in library.tabs where tab.id != library.selected?.id && !protected.contains(tab.id) {
            switch tab {
            case .file(let note):
                if note !== library.visibleDocument {note.sleep(underPressure:underPressure)}
            case .web(let web):
                web.sleepIfSafe { [weak library] in
                    guard let library else {return false}
                    return !library.pinned.contains(tab.id) && library.selected?.id != tab.id
                }
            }
        }
    }

    deinit {idle?.cancel();pressure?.cancel()}
}
