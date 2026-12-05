import Foundation

final class BookshelfStore: @unchecked Sendable {
    static let key = "shijuan.ios.books.v2"

    private let defaults: UserDefaults
    private let queue = DispatchQueue(label: "com.storm.shijuan.bookshelf", qos: .utility)
    private let lock = NSLock()
    private var pending: [Book]?
    private var isWriting = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func save(_ books: [Book]) {
        lock.lock()
        defer { lock.unlock() }
        // Keep only the newest snapshot if updates arrive faster than we can encode them.
        pending = books
        guard !isWriting else { return }
        isWriting = true
        queue.async { self.writePendingSnapshots() }
    }

    func flush() async {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume() }
        }
    }

    private func writePendingSnapshots() {
        let encoder = JSONEncoder()
        while let books = takePendingSnapshot() {
            do {
                defaults.set(try encoder.encode(books), forKey: Self.key)
            } catch {
                NSLog("Unable to save bookshelf: %@", error.localizedDescription)
            }
        }
    }

    private func takePendingSnapshot() -> [Book]? {
        lock.lock()
        defer { lock.unlock() }
        let books = pending
        pending = nil
        if books == nil { isWriting = false }
        return books
    }
}
