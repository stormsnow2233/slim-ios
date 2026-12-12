import Foundation
import Combine
import CryptoKit
import ImageIO
import UIKit

enum CoverDiskCache {
    private static let lock = NSLock()
    private static let memory: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    private static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("CoverCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func hashKey(_ string: String) -> String {
        let digest = SHA256.hash(data: Data(string.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func fileURL(for url: URL) -> URL {
        root.appendingPathComponent(hashKey(url.absoluteString) + ".jpg")
    }

    static func existingFileURL(for url: URL) -> URL? {
        if url.isFileURL {
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
        let file = fileURL(for: url)
        if let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
           let size = attrs[.size] as? NSNumber, size.int64Value > 0 {
            return file
        }
        let legacy = root.appendingPathComponent(hashKey(url.absoluteString) + ".img")
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: legacy.path),
              let size = attrs[.size] as? NSNumber, size.int64Value > 0 else { return nil }
        return legacy
    }

    static func loadImage(for url: URL) -> UIImage? {
        if url.isFileURL {
            return UIImage(contentsOfFile: url.path)
        }
        let key = url.absoluteString as NSString
        if let cached = memory.object(forKey: key) { return cached }
        let file = fileURL(for: url)
        guard let data = try? Data(contentsOf: file), !data.isEmpty,
              let image = UIImage(data: data) else { return nil }
        memory.setObject(image, forKey: key, cost: data.count * 4)
        return image
    }

    static func loadData(for url: URL) -> Data? {
        if url.isFileURL {
            return try? Data(contentsOf: url)
        }
        let file = fileURL(for: url)
        guard let data = try? Data(contentsOf: file), !data.isEmpty else { return nil }
        return data
    }

    static func saveImage(_ data: Data, for url: URL) {
        guard !data.isEmpty, let image = UIImage(data: data) else { return }
        memory.setObject(image, forKey: url.absoluteString as NSString, cost: data.count * 4)
        let file = fileURL(for: url)
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    static func fetchAndCache(url: URL, referer: String? = nil, headers: [String: String] = [:]) async -> UIImage? {
        if let existing = loadImage(for: url) { return existing }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )
        let effectiveReferer = referer?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !effectiveReferer.isEmpty {
            request.setValue(effectiveReferer, forHTTPHeaderField: "Referer")
        }
        for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
        guard let (data, response) = try? await ReaderNetwork.session.data(for: request),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let image = UIImage(data: data) else {
            return nil
        }
        saveImage(data, for: url)
        return image
    }

    static func fetchAndCacheFile(url: URL, referer: String? = nil, headers: [String: String] = [:]) async -> URL? {
        if let existing = existingFileURL(for: url) { return existing }
        _ = await fetchAndCache(url: url, referer: referer, headers: headers)
        return existingFileURL(for: url)
    }

    static func clear() {
        memory.removeAllObjects()
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: root)
    }
}

final class ComicCacheStore: @unchecked Sendable {
    static let shared = ComicCacheStore()

    private struct DirectoryEnvelope: Codable {
        var comic: ComicItem
        var chapters: [ComicEpisode]
        var updatedAt: Date
    }

    private struct EpisodeManifest: Codable {
        var episode: ComicEpisode
        var files: [String]
        var savedAt: Date
    }

    private let lock = NSLock()
    private let fm = FileManager.default

    private var root: URL {
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("ComicCache", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private init() {}

    private func hashKey(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func comicDir(for comicURL: URL) -> URL {
        root.appendingPathComponent(hashKey(comicURL.absoluteString), isDirectory: true)
    }

    private func directoryFile(for comicURL: URL) -> URL {
        comicDir(for: comicURL).appendingPathComponent("directory.json")
    }

    private func episodesRoot(for comicURL: URL) -> URL {
        comicDir(for: comicURL).appendingPathComponent("episodes", isDirectory: true)
    }

    private func episodeDir(comicURL: URL, episodeURL: URL) -> URL {
        episodesRoot(for: comicURL).appendingPathComponent(hashKey(episodeURL.absoluteString), isDirectory: true)
    }

    func saveDirectory(comic: ComicItem, chapters: [ComicEpisode]) {
        guard !chapters.isEmpty else { return }
        let dir = comicDir(for: comic.url)
        let file = directoryFile(for: comic.url)
        var merged = chapters
        if let existing = loadDirectory(for: comic.url)?.chapters, existing.count > merged.count {
            let existingSet = Set(merged.map(\.url))
            let extra = existing.filter { !existingSet.contains($0.url) }
            if !extra.isEmpty { merged.append(contentsOf: extra) }
        }
        let envelope = DirectoryEnvelope(comic: comic, chapters: merged, updatedAt: Date())
        guard let data = try? JSONEncoder().encode(envelope) else { return }
        lock.lock()
        defer { lock.unlock() }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    func loadDirectory(for comicURL: URL) -> ComicDetail? {
        let file = directoryFile(for: comicURL)
        lock.lock()
        let data = try? Data(contentsOf: file)
        lock.unlock()
        guard let data,
              let envelope = try? JSONDecoder().decode(DirectoryEnvelope.self, from: data) else { return nil }
        return ComicDetail(comic: envelope.comic, chapters: envelope.chapters)
    }

    func isEpisodeCached(comicURL: URL, episodeURL: URL) -> Bool {
        let dir = episodeDir(comicURL: comicURL, episodeURL: episodeURL)
        let manifestURL = dir.appendingPathComponent("manifest.json")
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(EpisodeManifest.self, from: data),
              !manifest.files.isEmpty else { return false }
        return manifest.files.allSatisfy { name in
            let p = dir.appendingPathComponent(name).path
            guard let attrs = try? fm.attributesOfItem(atPath: p),
                  let size = attrs[.size] as? NSNumber else { return false }
            return size.int64Value > 0
        }
    }

    func cachedEpisodeURLs(for comicURL: URL, among episodes: [ComicEpisode]? = nil) -> Set<URL> {
        if let episodes {
            var set = Set<URL>()
            for ep in episodes where isEpisodeCached(comicURL: comicURL, episodeURL: ep.url) {
                set.insert(ep.url)
            }
            return set
        }
        let epRoot = episodesRoot(for: comicURL)
        lock.lock()
        let subdirs = (try? fm.contentsOfDirectory(at: epRoot, includingPropertiesForKeys: nil)) ?? []
        var urls = Set<URL>()
        for dir in subdirs {
            let manifestURL = dir.appendingPathComponent("manifest.json")
            guard let data = try? Data(contentsOf: manifestURL),
                  let manifest = try? JSONDecoder().decode(EpisodeManifest.self, from: data),
                  !manifest.files.isEmpty else { continue }
            let complete = manifest.files.allSatisfy { name in
                let p = dir.appendingPathComponent(name).path
                guard let attrs = try? fm.attributesOfItem(atPath: p),
                      let size = attrs[.size] as? NSNumber else { return false }
                return size.int64Value > 0
            }
            if complete { urls.insert(manifest.episode.url) }
        }
        lock.unlock()
        return urls
    }

    func localPageList(comic: ComicItem, episode: ComicEpisode) -> ComicPageList? {
        let dir = episodeDir(comicURL: comic.url, episodeURL: episode.url)
        let manifestURL = dir.appendingPathComponent("manifest.json")
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(EpisodeManifest.self, from: data),
              !manifest.files.isEmpty else { return nil }
        var fileURLs: [URL] = []
        for name in manifest.files {
            let file = dir.appendingPathComponent(name)
            guard let attrs = try? fm.attributesOfItem(atPath: file.path),
                  let size = attrs[.size] as? NSNumber,
                  size.int64Value > 0 else { return nil }
            fileURLs.append(file)
        }
        return ComicPageList(images: fileURLs, referer: episode.url)
    }

    func downloadEpisodes(
        comic: ComicItem,
        episodes: [ComicEpisode],
        onProgress: (@MainActor @Sendable (Int, Int) -> Void)? = nil
    ) async -> String? {
        let pending = episodes.filter { !isEpisodeCached(comicURL: comic.url, episodeURL: $0.url) }
        guard !pending.isEmpty else {
            if let onProgress { await onProgress(episodes.count, episodes.count) }
            return nil
        }
        var doneCount = 0
        let totalCount = pending.count
        if let onProgress { await onProgress(0, totalCount) }
        var firstError: String?

        for episode in pending {
            if Task.isCancelled { break }
            do {
                try await downloadSingleEpisode(comic: comic, episode: episode)
            } catch is CancellationError {
                break
            } catch {
                if firstError == nil { firstError = error.localizedDescription }
                DevLog.log("ComicCache", "缓存《\(comic.nameFallback)》\(episode.title) 失败: \(error.localizedDescription)")
            }
            doneCount += 1
            if let onProgress { await onProgress(doneCount, totalCount) }
        }
        return firstError
    }

    private func downloadSingleEpisode(comic: ComicItem, episode: ComicEpisode) async throws {
        let pageList = try await ComicCatalog.pages(episode, comic: comic)
        try Task.checkCancellation()
        guard !pageList.images.isEmpty else { throw ComicFailure("本话没有图片") }

        let epDir = episodeDir(comicURL: comic.url, episodeURL: episode.url)
        lock.lock()
        try? fm.createDirectory(at: epDir, withIntermediateDirectories: true)
        lock.unlock()

        let jm = comic.source == .jm
        let total = pageList.images.count
        var savedNames = [String?](repeating: nil, count: total)

        try await withThrowingTaskGroup(of: (Int, String).self) { group in
            var nextIndex = 0
            func enqueue(_ idx: Int) {
                let imgURL = pageList.images[idx]
                group.addTask {
                    let rawData = try await ComicCatalog.data(
                        imgURL,
                        referer: pageList.referer,
                        headers: jm ? ["X-JM": "1"] : [:]
                    )
                    try Task.checkCancellation()
                    let finalData: Data
                    let ext: String
                    if jm {
                        let restored = try JMService.image(rawData, url: imgURL)
                        guard let jpeg = restored.jpegData(compressionQuality: 0.92) else {
                            throw ComicFailure("JM 图片编码失败")
                        }
                        finalData = jpeg
                        ext = "jpg"
                    } else {
                        guard UIImage(data: rawData) != nil else {
                            throw ComicFailure("源站返回无效图片")
                        }
                        finalData = rawData
                        let rawExt = imgURL.pathExtension.lowercased()
                        ext = ["jpg", "jpeg", "png", "webp", "gif"].contains(rawExt) ? rawExt : "img"
                    }
                    let fileName = String(format: "%04d.%@", idx, ext)
                    let target = epDir.appendingPathComponent(fileName)
                    try finalData.write(to: target, options: .atomic)
                    return (idx, fileName)
                }
            }
            let maxConcurrent = (comic.source == .manhuagui || comic.source == .baozi || comic.source == .jm) ? 8 : 4
            for _ in 0..<min(maxConcurrent, total) {
                enqueue(nextIndex)
                nextIndex += 1
            }
            while let (idx, fileName) = try await group.next() {
                savedNames[idx] = fileName
                if nextIndex < total {
                    enqueue(nextIndex)
                    nextIndex += 1
                }
            }
        }

        let ordered = savedNames.compactMap { $0 }
        guard ordered.count == total else { throw ComicFailure("部分页面下载不完整") }
        let manifest = EpisodeManifest(episode: episode, files: ordered, savedAt: Date())
        let data = try JSONEncoder().encode(manifest)
        lock.lock()
        try data.write(to: epDir.appendingPathComponent("manifest.json"), options: .atomic)
        lock.unlock()
        DevLog.log("ComicCache", "完成缓存 \(comic.title) · \(episode.title) (\(total)页)")
    }

    func removeEpisodes(comicURL: URL, episodeURLs: Set<URL>) {
        guard !episodeURLs.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        for epURL in episodeURLs {
            try? fm.removeItem(at: episodeDir(comicURL: comicURL, episodeURL: epURL))
        }
    }

    func removeComic(comicURL: URL) {
        lock.lock()
        defer { lock.unlock() }
        try? fm.removeItem(at: comicDir(for: comicURL))
    }

    func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        try? fm.removeItem(at: root)
    }

    func cachedComicsSummary() -> [(comic: ComicItem, episodeCount: Int, bytes: Int64)] {
        lock.lock()
        defer { lock.unlock() }
        guard let dirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        var out: [(comic: ComicItem, episodeCount: Int, bytes: Int64)] = []
        for dir in dirs {
            let dirFile = dir.appendingPathComponent("directory.json")
            guard let dirData = try? Data(contentsOf: dirFile),
                  let envelope = try? JSONDecoder().decode(DirectoryEnvelope.self, from: dirData) else { continue }
            let epRoot = dir.appendingPathComponent("episodes", isDirectory: true)
            let epDirs = (try? fm.contentsOfDirectory(at: epRoot, includingPropertiesForKeys: nil)) ?? []
            var count = 0
            var totalBytes: Int64 = 0
            for epDir in epDirs {
                let manifestURL = epDir.appendingPathComponent("manifest.json")
                guard let mData = try? Data(contentsOf: manifestURL),
                      let manifest = try? JSONDecoder().decode(EpisodeManifest.self, from: mData),
                      !manifest.files.isEmpty else { continue }
                var epValid = true
                var epBytes: Int64 = 0
                for name in manifest.files {
                    let f = epDir.appendingPathComponent(name)
                    if let attrs = try? fm.attributesOfItem(atPath: f.path),
                       let sz = attrs[.size] as? NSNumber, sz.int64Value > 0 {
                        epBytes += sz.int64Value
                    } else {
                        epValid = false
                        break
                    }
                }
                if epValid {
                    count += 1
                    totalBytes += epBytes
                }
            }
            if count > 0 {
                out.append((comic: envelope.comic, episodeCount: count, bytes: totalBytes))
            }
        }
        return out.sorted { $0.comic.title.localizedCompare($1.comic.title) == .orderedAscending }
    }
}

private extension ComicItem {
    var nameFallback: String { title.isEmpty ? "漫画" : title }
}

@MainActor
final class DevLog: ObservableObject {
    static let shared = DevLog()

    @Published private(set) var entries: [String] = []

    private init() {}

    nonisolated static func log(_ tag: String, _ message: String) {
        let line = "[\(Self.timestamp())] [\(tag)] \(message)"
        Task { @MainActor in
            DevLog.shared.append(line)
        }
    }

    private nonisolated static func timestamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f.string(from: Date())
    }

    private func append(_ line: String) {
        entries.append(line)
        if entries.count > 400 {
            entries.removeFirst(entries.count - 400)
        }
    }

    func exportText() -> String {
        entries.joined(separator: "\n")
    }

    func clear() {
        entries.removeAll()
    }
}

enum ComicHistory {
    private static let key = "comic.history.items"
    private static var saved: [ComicItem] {
        guard let data = UserDefaults.standard.data(forKey: key) else { return [] }
        return (try? JSONDecoder().decode([ComicItem].self, from: data)) ?? []
    }

    static func record(_ item: ComicItem) {
        let items = [item] + saved.filter { $0.id != item.id }.prefix(39)
        if let data = try? JSONEncoder().encode(items) { UserDefaults.standard.set(data, forKey: key) }
    }

    static func updateMetadata(_ item: ComicItem) {
        var list = saved
        guard let idx = list.firstIndex(where: { $0.id == item.id }) else { return }
        var merged = item
        if merged.coverURL == nil { merged.coverURL = list[idx].coverURL }
        list[idx] = merged
        if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: key) }
    }

    static func items(for sources: [ComicSourceEntry]) -> [ComicItem] {
        let defaults = UserDefaults.standard
        let legacy = sources.compactMap { source -> ComicItem? in
            guard let data = defaults.data(forKey: "comic.recent." + source.id) else { return nil }
            return try? JSONDecoder().decode(ComicItem.self, from: data)
        }
        var seen = Set<URL>()
        return (saved + legacy).compactMap { item in
            guard let source = sources.first(where: { $0.id == item.source.id }), seen.insert(item.url).inserted else { return nil }
            var current = item; current.source = source
            return current
        }
    }
}

enum ComicArtwork {
    private static var pageCacheDir: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("ComicPageCache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func clearPageCache() {
        try? FileManager.default.removeItem(at: pageCacheDir)
    }

    static func preparedPage(_ url: URL, referer: URL, jm: Bool) async throws -> UIImage {
        let image = try await load(url, referer: referer, jm: jm)
        try Task.checkCancellation()
        return await image.byPreparingForDisplay() ?? image
    }

    static func cachedFile(_ url: URL, referer: URL, jm: Bool) async throws -> URL {
        if url.isFileURL { return url }
        let digest = SHA256.hash(data: Data("\(jm ? "jm" : "std")|\(url.absoluteString)".utf8))
            .map { String(format: "%02x", $0) }.joined()
        let file = pageCacheDir.appendingPathComponent("\(digest).img")
        if let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
           let size = attrs[.size] as? NSNumber, size.int64Value > 0 {
            return file
        }
        let rawData = try await ComicCatalog.data(url, referer: referer, headers: jm ? ["X-JM": "1"] : [:])
        try Task.checkCancellation()
        let outData: Data
        if jm {
            let restored = try JMService.image(rawData, url: url)
            guard let jpeg = restored.jpegData(compressionQuality: 0.92) else {
                throw ComicFailure("JM 图片编码失败")
            }
            outData = jpeg
        } else {
            guard UIImage(data: rawData) != nil else { throw ComicFailure("源站返回无效图片") }
            outData = rawData
        }
        try? FileManager.default.createDirectory(at: pageCacheDir, withIntermediateDirectories: true)
        try outData.write(to: file, options: .atomic)
        return file
    }

    static func decodeCover(data: Data) throws -> UIImage {
        if let source = CGImageSourceCreateWithData(data as CFData, nil) {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 384,
            ]
            if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                return UIImage(cgImage: cg)
            }
        }
        guard let image = UIImage(data: data) else { throw ComicFailure("源站未返回有效封面") }
        return image
    }

    static func load(_ url: URL, referer: URL, jm: Bool, thumbnail: Bool = false, page: Bool = true) async throws -> UIImage {
        let data: Data
        if url.isFileURL {
            data = try Data(contentsOf: url)
            try Task.checkCancellation()
            if thumbnail, let source = CGImageSourceCreateWithData(data as CFData, nil) {
                let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 384]
                if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) { return UIImage(cgImage: cg) }
            }
            guard let image = UIImage(data: data) else { throw ComicFailure("本地缓存图片损坏") }
            return image
        }
        data = try await ComicCatalog.data(url, referer: referer, headers: jm ? ["X-JM": "1"] : [:])
        try Task.checkCancellation()
        if thumbnail && !(jm && page), let source = CGImageSourceCreateWithData(data as CFData, nil) {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 384]
            if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) { return UIImage(cgImage: cg) }
        }
        if jm && page {
            let restored = try JMService.image(data, url: url)
            if thumbnail, let small = restored.preparingThumbnail(of: CGSize(width: 320, height: 440)) { return small }
            return restored
        }
        guard let image = UIImage(data: data) else { throw ComicFailure("源站未返回有效图片") }
        return image
    }
}
