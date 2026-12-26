import Foundation

// Cache immutable markup only. No JS contexts, page storage, or mutable DOM.
enum RenderCache {
    static let queue:OperationQueue = {
        let q = OperationQueue()
        q.name = "Leaf.preview"
        q.qualityOfService = .userInitiated
        q.maxConcurrentOperationCount = 2
        return q
    }()
    private static let entries:NSCache<NSString,NSString> = {
        let cache = NSCache<NSString,NSString>()
        cache.countLimit = 8
        cache.totalCostLimit = 16 * 1024 * 1024
        return cache
    }()
    static func key(_ note:Note,positions:Bool)->NSString {
        "\(note.id):\(note.revision):\(note.reloadID):\(positions)" as NSString
    }
    static func get(_ key:NSString)->String? {entries.object(forKey:key) as String?}
    static func store(_ html:String,key:NSString) {
        let cost = html.utf16.count * 2
        if cost <= 4 * 1024 * 1024 {entries.setObject(html as NSString,forKey:key,cost:cost)}
    }
    static func discard(_ note:Note) {
        for split in [true,false] {entries.removeObject(forKey:key(note,positions:split))}
    }
    static func clear() {entries.removeAllObjects()}
}

final class RenderJob {
    private let lock = NSLock()
    private var child:Process?
    private var stopped = false
    var cancelled:Bool {lock.withLock {stopped}}
    var failed = false

    func start(_ process:Process) throws {
        guard !cancelled else {throw CancellationError()}
        try process.run()
        lock.withLock {
            child = process
            if stopped && process.isRunning {process.terminate()}
        }
    }
    func cancel() {
        lock.withLock {
            stopped = true
            if let child, child.isRunning {child.terminate()}
            child = nil
        }
    }
}
