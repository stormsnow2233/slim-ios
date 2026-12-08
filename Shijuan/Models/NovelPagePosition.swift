import Foundation

struct NovelPagePosition {
    let bookID: UUID
    let chapterID: Int
    var defaults = UserDefaults.standard

    private var suffix: String { "\(bookID.uuidString).\(chapterID)" }
    private var pageKey: String { "novel.page.\(suffix)" }
    private var offsetKey: String { "novel.offset.\(suffix)" }
    private var ratioKey: String { "novel.ratio.\(suffix)" }

    func savedRatio() -> Double? {
        guard let value = defaults.object(forKey: ratioKey) as? Double else { return nil }
        return min(max(0, value), 1)
    }

    func saveRatio(_ ratio: Double) {
        defaults.set(min(max(0, ratio), 1), forKey: ratioKey)
    }

    func saveScrollRatio(_ ratio: Double) {
        defaults.set(min(max(0, ratio), 1), forKey: ratioKey)
        defaults.removeObject(forKey: offsetKey)
    }

    func resolve(in pages: [NSRange], keeping anchor: Int?) -> (page: Int, offset: Int)? {
        guard let lastPage = pages.last else { return nil }
        if let saved = anchor ?? (defaults.object(forKey: offsetKey) as? Int) {
            let offset = min(max(0, saved), max(0, NSMaxRange(lastPage) - 1))
            if let page = pages.firstIndex(where: { NSLocationInRange(offset, $0) }) {
                return (page, offset)
            }
        }
        if let ratio = savedRatio() {
            let maxOffset = max(0, NSMaxRange(lastPage) - 1)
            let offset = min(max(0, Int((ratio * Double(maxOffset)).rounded())), maxOffset)
            if let page = pages.firstIndex(where: { NSLocationInRange(offset, $0) }) {
                return (page, offset)
            }
        }
        let page = min(max(0, defaults.integer(forKey: pageKey)), pages.count - 1)
        return (page, pages[page].location)
    }

    func save(page: Int, offset: Int, totalLength: Int? = nil) {
        defaults.set(page, forKey: pageKey)
        defaults.set(offset, forKey: offsetKey)
        if let totalLength, totalLength > 1 {
            saveRatio(Double(offset) / Double(totalLength - 1))
        }
    }
}
