import Foundation
import React
import Combine
import PhotosUI
import UIKit
import UniformTypeIdentifiers

@MainActor
final class ShijuanRuntime {
    static let shared = ShijuanRuntime()
    let state = AppState()
    let background = NovelBackground()
    let speech = NovelSpeechPlayer()
    private init() {}
}

@objc(ShijuanBridge)
final class ShijuanBridge: RCTEventEmitter {
    private static weak var activeInstance: ShijuanBridge?
    private var hasListeners = false
    private var hapticGenerator = UISelectionFeedbackGenerator()
    private var docPickerDelegate: DocumentPickerCoordinator?
    private var photoPickerDelegate: PhotoPickerCoordinator?

    override init() {
        super.init()
        ShijuanBridge.activeInstance = self
        Task { @MainActor in
            ShijuanRuntime.shared.speech.onStateChanged = {
                ShijuanBridge.emitEvent(
                    type: "ttsState",
                    data: ShijuanRuntime.shared.speech.statePayload
                )
            }
        }
    }

    override static func requiresMainQueueSetup() -> Bool { true }

    override func supportedEvents() -> [String]! { ["shijuanEvent"] }

    override func startObserving() { hasListeners = true }

    override func stopObserving() { hasListeners = false }

    nonisolated static func emitEvent(type: String, data: [String: Any]) {
        DispatchQueue.main.async {
            guard let bridge = activeInstance, bridge.hasListeners else { return }
            bridge.sendEvent(withName: "shijuanEvent", body: ["type": type, "data": data])
        }
    }

    @objc(call:payload:resolver:rejecter:)
    func call(
        _ action: String,
        payload: NSDictionary,
        resolver resolve: @escaping RCTPromiseResolveBlock,
        rejecter reject: @escaping RCTPromiseRejectBlock
    ) {
        let payloadData = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
        Task { @MainActor in
            do {
                let params = (try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any]) ?? [:]
                let result = try await self.handleAction(action, params: params)
                resolve(result)
            } catch {
                reject("ERR_SHIJUAN", error.localizedDescription, error)
            }
        }
    }

    // MARK: - Action Dispatch

    @MainActor
    private func handleAction(_ action: String, params: [String: Any]) async throws -> Any {
        let runtime = ShijuanRuntime.shared
        let state = runtime.state

        switch action {
        case "confirmBundleBoot":
            OTABundleManager.shared.confirmBoot()
            return OTABundleManager.shared.statusDictionary()

        case "getBootstrap":
            let recentComics = ComicHistory.items(for: state.comicSources)
            let windows = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
            let safeInsets = (windows.first(where: \.isKeyWindow) ?? windows.first)?.safeAreaInsets ?? .zero
            return [
                "books": state.books.map { serializeBook($0, includeChapters: true) },
                "comicShelf": state.comicShelf.map { serializeComic($0) },
                "recentComics": recentComics.map { serializeComic($0) },
                "comicSources": state.comicSources.map { ["id": $0.id, "name": $0.name, "base": $0.base.absoluteString] },
                "isOnline": state.isOnline,
                "preferences": readPreferencesPayload(state: state, runtime: runtime),
                "ota": OTABundleManager.shared.statusDictionary(),
                "safeAreaInsets": [
                    "top": Double(safeInsets.top),
                    "bottom": Double(safeInsets.bottom),
                ],
            ] as [String: Any]

        case "getOTAInfo":
            return OTABundleManager.shared.statusDictionary()

        case "checkOTAUpdate":
            let mirror = params["customMirror"] as? String
            return try await OTABundleManager.shared.checkUpdate(customMirror: mirror)

        case "applyOTAUpdate":
            let mirror = params["customMirror"] as? String
            let info = try await OTABundleManager.shared.applyUpdate(customMirror: mirror) { progress, message in
                ShijuanBridge.emitEvent(type: "otaProgress", data: ["progress": progress, "message": message])
            }
            state.reloadOTAResources()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                OTABundleManager.shared.reloadRuntime()
            }
            return info

        case "rollbackOTA":
            let info = OTABundleManager.shared.rollbackToBuiltin()
            state.reloadOTAResources()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                OTABundleManager.shared.reloadRuntime()
            }
            return info

        case "setPreference":
            let key = params["key"] as? String ?? ""
            let d = UserDefaults.standard
            if let v = params["value"] as? Bool {
                d.set(v, forKey: key)
                if key == "reader.pageMode" { d.set(v, forKey: "reader.paged") }
            } else if let v = params["value"] as? Int {
                d.set(v, forKey: key)
            } else if let v = params["value"] as? Double {
                d.set(v, forKey: key)
            } else if let v = params["value"] as? String {
                d.set(v, forKey: key)
                if key == "reader.pageMode" { d.set(v != "scroll", forKey: "reader.paged") }
                if key == "comic.reader.mode" { d.set(v == "scroll", forKey: "comic.reader.vertical") }
                if key == "ota.customMirror" { OTABundleManager.shared.customMirror = v }
            }
            if ["eink.enabled", "eink.panel", "eink.lcdDark"].contains(key) {
                EinkBrightnessController.shared.sync(
                    enabled: d.bool(forKey: "eink.enabled"),
                    panel: d.string(forKey: "eink.panel") ?? "oled"
                )
            }
            return readPreferencesPayload(state: state, runtime: runtime)

        case "triggerHaptic":
            hapticGenerator.selectionChanged()
            hapticGenerator.prepare()
            return true

        case "setInReader":
            let active = params["active"] as? Bool ?? false
            state.activeReaderCount = active ? 1 : 0
            return ["isInReader": state.isInReader]

        case "refreshNetwork":
            state.refreshNetworkStatus()
            try? await Task.sleep(nanoseconds: 350_000_000)
            return ["isOnline": state.isOnline]

        case "searchNovels":
            let keyword = (params["keyword"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            state.searchText = keyword
            state.searchRemote()
            let observer = state.$sourceDiagnostics.sink { diags in
                ShijuanBridge.emitEvent(type: "searchProgress", data: [
                    "keyword": keyword,
                    "diagnostics": diags.map {
                        ["id": $0.id, "name": $0.name, "status": $0.status, "elapsedMs": $0.elapsedMs as Any]
                    },
                    "results": state.remoteResults.map { self.serializeBook($0, includeChapters: false) },
                ])
            }
            defer { observer.cancel() }
            await state.waitForSearchCompletion()
            return [
                "keyword": state.searched,
                "results": state.remoteResults.map { serializeBook($0, includeChapters: false) },
                "diagnostics": state.sourceDiagnostics.map {
                    ["id": $0.id, "name": $0.name, "status": $0.status, "elapsedMs": $0.elapsedMs as Any]
                },
                "searchError": state.searchError as Any,
                "fanqieSearchError": state.fanqieSearchError as Any,
            ] as [String: Any]

        case "fillSearchAuthor":
            if let idStr = params["bookID"] as? String, let uuid = UUID(uuidString: idStr),
               let book = state.remoteResults.first(where: { $0.id == uuid }) {
                await state.fillSearchAuthor(book)
                if let updated = state.remoteResults.first(where: { $0.id == uuid }) {
                    return serializeBook(updated, includeChapters: false)
                }
            }
            return NSNull()

        case "openSearchResult":
            guard let idStr = params["bookID"] as? String, let uuid = UUID(uuidString: idStr) else {
                throw NSError(domain: "Shijuan", code: 400, userInfo: [NSLocalizedDescriptionKey: "无效书籍 ID"])
            }
            let target = state.remoteResults.first(where: { $0.id == uuid }) ?? state.books.first(where: { $0.id == uuid })
            guard let target else {
                throw NSError(domain: "Shijuan", code: 404, userInfo: [NSLocalizedDescriptionKey: "未找到书籍"])
            }
            let openedID = state.openResult(target)
            guard let book = state.books.first(where: { $0.id == openedID }) else {
                throw NSError(domain: "Shijuan", code: 404, userInfo: [NSLocalizedDescriptionKey: "书籍打开失败"])
            }
            return serializeBook(book, includeChapters: true)

        case "getBookDetail":
            guard let idStr = params["bookID"] as? String, let uuid = UUID(uuidString: idStr),
                  let book = state.books.first(where: { $0.id == uuid }) else {
                throw NSError(domain: "Shijuan", code: 404, userInfo: [NSLocalizedDescriptionKey: "书籍不存在"])
            }
            return serializeBook(book, includeChapters: true)

        case "loadBookDetail":
            guard let idStr = params["bookID"] as? String, let uuid = UUID(uuidString: idStr) else {
                throw NSError(domain: "Shijuan", code: 400, userInfo: [NSLocalizedDescriptionKey: "无效书籍 ID"])
            }
            let force = params["forceRefresh"] as? Bool ?? false
            try await state.loadDetailForBook(bookID: uuid, forceRefresh: force)
            guard let book = state.books.first(where: { $0.id == uuid }) else {
                throw NSError(domain: "Shijuan", code: 404, userInfo: [NSLocalizedDescriptionKey: "书籍不存在"])
            }
            return serializeBook(book, includeChapters: true)

        case "setBookShelved":
            guard let idStr = params["bookID"] as? String, let uuid = UUID(uuidString: idStr),
                  var book = state.books.first(where: { $0.id == uuid }) else {
                throw NSError(domain: "Shijuan", code: 404, userInfo: [NSLocalizedDescriptionKey: "书籍不存在"])
            }
            let shelved = params["shelved"] as? Bool ?? !book.onShelf
            book.isShelved = shelved
            state.updateBook(book)
            if shelved && book.chapters.isEmpty && !book.isImported && book.sourceURL != nil {
                try? await state.loadDetailForBook(bookID: uuid, forceRefresh: false)
            }
            let latest = state.books.first(where: { $0.id == uuid }) ?? book
            return serializeBook(latest, includeChapters: true)

        case "deleteBook":
            guard let idStr = params["bookID"] as? String, let uuid = UUID(uuidString: idStr),
                  let book = state.books.first(where: { $0.id == uuid }) else {
                return ["books": state.books.map { serializeBook($0, includeChapters: true) }]
            }
            state.deleteBook(book)
            return ["books": state.books.map { serializeBook($0, includeChapters: true) }]

        case "pickImportBook":
            return try await presentDocumentImporter(state: state)

        case "exportBookTxt":
            guard let idStr = params["bookID"] as? String, let uuid = UUID(uuidString: idStr),
                  let book = state.books.first(where: { $0.id == uuid }) else {
                throw NSError(domain: "Shijuan", code: 404, userInfo: [NSLocalizedDescriptionKey: "书籍不存在"])
            }
            let text = book.chapters.map { chapter in
                let body = state.chapterContent(bookID: book.id, chapterID: chapter.id)
                return "\(chapter.title)\n\(body)"
            }.joined(separator: "\n\n")
            let safeTitle = book.title.replacingOccurrences(of: "/", with: "_")
            let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeTitle).txt")
            try text.write(to: tempURL, atomically: true, encoding: .utf8)
            presentShareSheet(items: [tempURL])
            return true

        case "getChapterContent":
            guard let idStr = params["bookID"] as? String, let uuid = UUID(uuidString: idStr),
                  let chapterID = params["chapterID"] as? Int else {
                throw NSError(domain: "Shijuan", code: 400, userInfo: [NSLocalizedDescriptionKey: "参数无效"])
            }
            var content = state.chapterContent(bookID: uuid, chapterID: chapterID)
            var errorMessage: String?
            if content.isEmpty,
               let book = state.books.first(where: { $0.id == uuid }),
               let chapter = book.chapters.first(where: { $0.id == chapterID }),
               chapter.url != nil {
                do {
                    try await state.loadChapterWithCloudflareRetry(bookID: uuid, chapterID: chapterID)
                    content = state.chapterContent(bookID: uuid, chapterID: chapterID)
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
            let book = state.books.first(where: { $0.id == uuid })
            let chapter = book?.chapters.first(where: { $0.id == chapterID })
            let websiteURL: String? = {
                guard let url = chapter?.url, book?.sourceName == FanqieCatalog.name || book?.sourceName == "QQ阅读" else {
                    return nil
                }
                return url.absoluteString
            }()
            if !content.isEmpty, let book, let index = book.chapters.firstIndex(where: { $0.id == chapterID }), !book.chapters.isEmpty {
                var updated = book
                updated.progress = Double(index + 1) / Double(book.chapters.count)
                updated.currentChapterID = chapterID
                updated.lastReadAt = Date()
                state.updateBook(updated)
            }
            let segments: [[String: Any]] = NovelText.segments(from: content).map { seg in
                switch seg {
                case let .text(str): return ["kind": "text", "text": str]
                case let .image(url): return ["kind": "image", "uri": url.absoluteString]
                }
            }
            let savedRatio = NovelPagePosition(bookID: uuid, chapterID: chapterID).savedRatio()
            return [
                "content": content,
                "segments": segments,
                "error": errorMessage as Any,
                "websiteURL": websiteURL as Any,
                "savedRatio": savedRatio as Any,
                "book": book.map { serializeBook($0, includeChapters: true) } as Any,
            ] as [String: Any]

        case "paginateChapter":
            guard let idStr = params["bookID"] as? String, let uuid = UUID(uuidString: idStr),
                  let chapterID = params["chapterID"] as? Int else {
                throw NSError(domain: "Shijuan", code: 400, userInfo: [NSLocalizedDescriptionKey: "参数无效"])
            }
            let chapterTitle = params["chapterTitle"] as? String ?? ""
            let bodyText = params["bodyText"] as? String ?? state.chapterContent(bookID: uuid, chapterID: chapterID)
            let width = params["width"] as? Double ?? Double(UIScreen.main.bounds.width)
            let height = params["height"] as? Double ?? Double(UIScreen.main.bounds.height - 120)
            let fontSize = params["fontSize"] as? Double ?? 19
            let lineHeight = params["lineHeight"] as? Double ?? 1.75
            let spacing = max(0, fontSize * lineHeight - UIFont.systemFont(ofSize: fontSize).lineHeight)
            let keepAnchor = params["keepOffset"] as? Int

            let outcome = await Task.detached(priority: .userInitiated) {
                Self.paginateText(
                    chapterTitle: chapterTitle,
                    bodyText: bodyText,
                    size: CGSize(width: width, height: height),
                    font: fontSize,
                    spacing: spacing
                )
            }.value
            let position = NovelPagePosition(bookID: uuid, chapterID: chapterID)
            let ranges = outcome.slices.map { NSRange(location: $0.location, length: $0.length) }
            let restored = position.resolve(in: ranges, keeping: keepAnchor) ?? (page: 0, offset: 0)
            position.save(page: restored.page, offset: restored.offset, totalLength: outcome.totalLength)
            return [
                "slices": outcome.slices.map { s -> [String: Any] in
                    var dict: [String: Any] = ["kind": s.kind, "location": s.location, "length": s.length]
                    if let t = s.text { dict["text"] = t }
                    if let u = s.uri { dict["uri"] = u }
                    return dict
                },
                "lineSpacing": spacing,
                "totalLength": outcome.totalLength,
                "initialPage": restored.page,
                "initialOffset": restored.offset,
            ] as [String: Any]

        case "saveNovelPosition":
            guard let idStr = params["bookID"] as? String, let uuid = UUID(uuidString: idStr),
                  let chapterID = params["chapterID"] as? Int else {
                return false
            }
            let position = NovelPagePosition(bookID: uuid, chapterID: chapterID)
            if let scrollRatio = params["scrollRatio"] as? Double {
                position.saveScrollRatio(scrollRatio)
            } else {
                let page = params["page"] as? Int ?? 0
                let offset = params["offset"] as? Int ?? 0
                let totalLength = params["totalLength"] as? Int
                position.save(page: page, offset: offset, totalLength: totalLength)
            }
            return true

        case "cacheNovelChapters":
            guard let idStr = params["bookID"] as? String, let uuid = UUID(uuidString: idStr) else {
                throw NSError(domain: "Shijuan", code: 400, userInfo: [NSLocalizedDescriptionKey: "无效书籍 ID"])
            }
            let ids = Set((params["chapterIDs"] as? [Int]) ?? [])
            let targetIDs: Set<Int>
            if ids.isEmpty, let book = state.books.first(where: { $0.id == uuid }) {
                targetIDs = Set(book.chapters.filter(\.needsCache).map(\.id))
            } else {
                targetIDs = ids
            }
            let err = await state.cacheChapters(bookID: uuid, chapterIDs: targetIDs) { done, total in
                ShijuanBridge.emitEvent(type: "novelCacheProgress", data: [
                    "bookID": idStr,
                    "done": done,
                    "total": total,
                ])
            }
            let updated = state.books.first(where: { $0.id == uuid })
            return [
                "error": err as Any,
                "isPaused": state.isCachingPaused,
                "book": updated.map { serializeBook($0, includeChapters: true) } as Any,
            ] as [String: Any]

        case "updateAndCacheBook":
            guard let idStr = params["bookID"] as? String, let uuid = UUID(uuidString: idStr) else {
                throw NSError(domain: "Shijuan", code: 400, userInfo: [NSLocalizedDescriptionKey: "无效书籍 ID"])
            }
            let err = await state.updateAndCacheBook(bookID: uuid) { done, total in
                ShijuanBridge.emitEvent(type: "novelCacheProgress", data: [
                    "bookID": idStr,
                    "done": done,
                    "total": total,
                ])
            }
            let updated = state.books.first(where: { $0.id == uuid })
            return [
                "error": err as Any,
                "book": updated.map { serializeBook($0, includeChapters: true) } as Any,
            ] as [String: Any]

        case "removeCachedNovelChapters":
            guard let idStr = params["bookID"] as? String, let uuid = UUID(uuidString: idStr) else { return NSNull() }
            let ids = Set((params["chapterIDs"] as? [Int]) ?? [])
            state.removeCachedChapters(bookID: uuid, chapterIDs: ids)
            return state.books.first(where: { $0.id == uuid }).map { serializeBook($0, includeChapters: true) } as Any

        case "pauseNovelCache":
            state.pauseCaching()
            return ["isPaused": state.isCachingPaused]

        case "resumeNovelCache":
            state.resumeCaching()
            return ["isPaused": state.isCachingPaused]

        case "listComics":
            let keyword = (params["keyword"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let jmOnly = params["jmOnly"] as? Bool ?? false
            let sourceID = params["sourceId"] as? String
            let sources: [ComicSourceEntry]
            if jmOnly {
                sources = [.jm]
            } else if let sourceID, let picked = state.comicSources.first(where: { $0.id == sourceID }) {
                sources = [picked]
            } else {
                sources = state.comicSources
            }
            var batches: [[ComicItem]] = []
            var failures: [String: String] = [:]
            await withTaskGroup(of: (String, [ComicItem], String?).self) { group in
                for src in sources {
                    group.addTask {
                        do {
                            return (src.id, try await ComicCatalog.list(src, keyword: keyword), nil)
                        } catch {
                            return (src.id, [], error.localizedDescription)
                        }
                    }
                }
                for await (id, items, err) in group {
                    if !items.isEmpty { batches.append(items) }
                    if let err { failures[id] = err }
                }
            }
            let merged = ComicCatalog.merge(batches, keyword: keyword)
            return [
                "items": merged.map { serializeComic($0) },
                "failures": failures,
                "sources": state.comicSources.map { ["id": $0.id, "name": $0.name] },
            ] as [String: Any]

        case "getComicDetail":
            guard let comicDict = params["comic"] as? [String: Any],
                  let comic = resolveComicItem(comicDict, state: state) else {
                throw NSError(domain: "Shijuan", code: 400, userInfo: [NSLocalizedDescriptionKey: "无效漫画参数"])
            }
            let key = "comic.chapter." + comic.url.absoluteString
            let lastChapter = UserDefaults.standard.string(forKey: key)
            do {
                let fetched = try await ComicCatalog.detail(comic)
                state.syncComicMetadata(fetched.comic)
                if state.comicShelf.contains(where: { $0.id == fetched.comic.id }) {
                    ComicCacheStore.shared.saveDirectory(comic: fetched.comic, chapters: fetched.chapters)
                }
                let cachedSet = ComicCacheStore.shared.cachedEpisodeURLs(for: fetched.comic.url, among: fetched.chapters)
                return [
                    "comic": serializeComic(fetched.comic),
                    "chapters": fetched.chapters.map { ["title": $0.title, "url": $0.url.absoluteString, "isCached": cachedSet.contains($0.url)] },
                    "lastChapterUrl": lastChapter as Any,
                    "isOffline": false,
                ] as [String: Any]
            } catch {
                if let cached = ComicCacheStore.shared.loadDirectory(for: comic.url) {
                    let cachedSet = ComicCacheStore.shared.cachedEpisodeURLs(for: cached.comic.url, among: cached.chapters)
                    return [
                        "comic": serializeComic(cached.comic),
                        "chapters": cached.chapters.map { ["title": $0.title, "url": $0.url.absoluteString, "isCached": cachedSet.contains($0.url)] },
                        "lastChapterUrl": lastChapter as Any,
                        "isOffline": true,
                        "offlineNote": "离线模式 · 使用本地缓存目录",
                    ] as [String: Any]
                }
                throw error
            }

        case "getComicPages":
            guard let comicDict = params["comic"] as? [String: Any],
                  let comic = resolveComicItem(comicDict, state: state),
                  let epTitle = params["episodeTitle"] as? String,
                  let epUrlStr = params["episodeUrl"] as? String,
                  let epURL = URL(string: epUrlStr) else {
                throw NSError(domain: "Shijuan", code: 400, userInfo: [NSLocalizedDescriptionKey: "无效漫画章节参数"])
            }
            let episode = ComicEpisode(title: epTitle, url: epURL)
            let pageList: ComicPageList
            let isCachedLocal: Bool
            if let local = ComicCacheStore.shared.localPageList(comic: comic, episode: episode) {
                pageList = local
                isCachedLocal = true
            } else {
                pageList = try await ComicCatalog.pages(episode, comic: comic)
                isCachedLocal = false
            }
            let pageKey = "comic.page." + epURL.absoluteString
            let savedPage = UserDefaults.standard.integer(forKey: pageKey)
            UserDefaults.standard.set(epURL.absoluteString, forKey: "comic.chapter." + comic.url.absoluteString)
            ComicHistory.record(comic)
            return [
                "images": pageList.images.map(\.absoluteString),
                "referer": pageList.referer.absoluteString,
                "isCached": isCachedLocal,
                "savedPage": min(max(0, savedPage), max(0, pageList.images.count - 1)),
                "isJM": comic.source == .jm,
            ] as [String: Any]

        case "saveComicProgress":
            if let epURL = params["episodeUrl"] as? String {
                if let page = params["page"] as? Int {
                    UserDefaults.standard.set(page, forKey: "comic.page." + epURL)
                }
                if let comicURL = params["comicUrl"] as? String {
                    UserDefaults.standard.set(epURL, forKey: "comic.chapter." + comicURL)
                }
            }
            return true

        case "setComicShelved":
            guard let comicDict = params["comic"] as? [String: Any],
                  let comic = resolveComicItem(comicDict, state: state) else {
                throw NSError(domain: "Shijuan", code: 400, userInfo: [NSLocalizedDescriptionKey: "无效漫画参数"])
            }
            let shelved = params["shelved"] as? Bool ?? !state.comicShelf.contains { $0.id == comic.id }
            if shelved {
                if !state.comicShelf.contains(where: { $0.id == comic.id }) {
                    state.comicShelf.insert(comic, at: 0)
                }
                if let eps = params["chapters"] as? [[String: Any]] {
                    let parsed = eps.compactMap { row -> ComicEpisode? in
                        guard let t = row["title"] as? String, let uStr = row["url"] as? String, let u = URL(string: uStr) else { return nil }
                        return ComicEpisode(title: t, url: u)
                    }
                    if !parsed.isEmpty {
                        ComicCacheStore.shared.saveDirectory(comic: comic, chapters: parsed)
                    }
                }
            } else {
                state.comicShelf.removeAll { $0.id == comic.id }
            }
            return [
                "comicShelf": state.comicShelf.map { serializeComic($0) },
                "isShelved": state.comicShelf.contains { $0.id == comic.id },
            ]

        case "cacheComicEpisodes":
            guard let comicDict = params["comic"] as? [String: Any],
                  let comic = resolveComicItem(comicDict, state: state) else {
                throw NSError(domain: "Shijuan", code: 400, userInfo: [NSLocalizedDescriptionKey: "无效漫画参数"])
            }
            let allList = ((params["allChapters"] as? [[String: Any]]) ?? []).compactMap { row -> ComicEpisode? in
                guard let t = row["title"] as? String, let uStr = row["url"] as? String, let u = URL(string: uStr) else { return nil }
                return ComicEpisode(title: t, url: u)
            }
            let targetList = ((params["episodes"] as? [[String: Any]]) ?? []).compactMap { row -> ComicEpisode? in
                guard let t = row["title"] as? String, let uStr = row["url"] as? String, let u = URL(string: uStr) else { return nil }
                return ComicEpisode(title: t, url: u)
            }
            if !allList.isEmpty {
                ComicCacheStore.shared.saveDirectory(comic: comic, chapters: allList)
            }
            let err = await ComicCacheStore.shared.downloadEpisodes(comic: comic, episodes: targetList) { done, total in
                ShijuanBridge.emitEvent(type: "comicCacheProgress", data: [
                    "comicUrl": comic.url.absoluteString,
                    "done": done,
                    "total": total,
                ])
            }
            let cachedURLs = Array(ComicCacheStore.shared.cachedEpisodeURLs(for: comic.url, among: allList.isEmpty ? targetList : allList).map(\.absoluteString))
            return ["error": err as Any, "cachedUrls": cachedURLs] as [String: Any]

        case "removeCachedComicEpisodes":
            guard let comicURLStr = params["comicUrl"] as? String, let comicURL = URL(string: comicURLStr) else {
                return ["cachedUrls": []]
            }
            let epURLs = Set(((params["episodeUrls"] as? [String]) ?? []).compactMap(URL.init(string:)))
            ComicCacheStore.shared.removeEpisodes(comicURL: comicURL, episodeURLs: epURLs)
            let remaining = Array(ComicCacheStore.shared.cachedEpisodeURLs(for: comicURL).map(\.absoluteString))
            return ["cachedUrls": remaining]

        case "resolveImage":
            let kind = params["kind"] as? String ?? "cover"
            let rawStr = (params["url"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawStr.isEmpty else { return ["uri": ""] }
            guard let url = URL(string: rawStr) else { return ["uri": ""] }
            if url.isFileURL { return ["uri": url.absoluteString] }

            if kind == "comicPage" {
                let refStr = params["referer"] as? String ?? ""
                let refURL = URL(string: refStr) ?? url
                let isJM = params["isJM"] as? Bool ?? false
                let fileURL = try await ComicArtwork.cachedFile(url, referer: refURL, jm: isJM)
                return ["uri": fileURL.absoluteString]
            }

            if let existing = CoverDiskCache.existingFileURL(for: url) {
                return ["uri": existing.absoluteString]
            }
            var referer = params["referer"] as? String ?? ""
            if referer.isEmpty { referer = NovelText.imageReferer(for: url) }
            let isJM = params["isJM"] as? Bool ?? false
            let headers = isJM ? ["X-JM": "1"] : [:]
            if let fileURL = await CoverDiskCache.fetchAndCacheFile(url: url, referer: referer, headers: headers) {
                return ["uri": fileURL.absoluteString]
            }
            return ["uri": ""]

        case "resolveMissingComicCover":
            guard let comicDict = params["comic"] as? [String: Any],
                  let comic = resolveComicItem(comicDict, state: state) else { return ["uri": ""] }
            if let existing = comic.coverURL, let file = CoverDiskCache.existingFileURL(for: existing) {
                return ["uri": file.absoluteString, "coverUrl": existing.absoluteString]
            }
            let coverURL: URL?
            if let u = comic.coverURL {
                coverURL = u
            } else {
                coverURL = try? await ComicCatalog.missingCover(comic)
            }
            guard let coverURL else { return ["uri": ""] }
            if let file = await CoverDiskCache.fetchAndCacheFile(
                url: coverURL,
                referer: comic.source.base.absoluteString,
                headers: comic.source == .jm ? ["X-JM": "1"] : [:]
            ) {
                return ["uri": file.absoluteString, "coverUrl": coverURL.absoluteString]
            }
            return ["uri": ""]

        case "getSourcesConfig":
            return [
                "zlibEnabled": state.zlibEnabled,
                "fanqieEnabled": state.fanqieEnabled,
                "customSources": state.sources.map { ["id": $0.id.uuidString, "name": $0.name, "baseURL": $0.baseURL.absoluteString, "enabled": $0.enabled] },
                "ruleSources": state.ruleSources.map { ["id": $0.id, "name": $0.name, "baseURL": $0.baseURL, "enabled": $0.enabled, "isComic": $0.content?.images != nil] },
            ]

        case "setBuiltinSourceEnabled":
            let id = params["id"] as? String ?? ""
            let enabled = params["enabled"] as? Bool ?? true
            if id == "zlib" { state.zlibEnabled = enabled }
            else if id == "fanqie" { state.fanqieEnabled = enabled }
            return true

        case "addCustomSource":
            try state.addSource(name: params["name"] as? String ?? "", baseURL: params["baseURL"] as? String ?? "")
            return state.sources.map { ["id": $0.id.uuidString, "name": $0.name, "baseURL": $0.baseURL.absoluteString, "enabled": $0.enabled] }

        case "removeCustomSource":
            if let id = params["id"] as? String, let uuid = UUID(uuidString: id),
               let src = state.sources.first(where: { $0.id == uuid }) {
                state.removeSource(src)
            }
            return state.sources.map { ["id": $0.id.uuidString, "name": $0.name, "baseURL": $0.baseURL.absoluteString, "enabled": $0.enabled] }

        case "setCustomSourceEnabled":
            if let id = params["id"] as? String, let uuid = UUID(uuidString: id) {
                state.setSourceEnabled(uuid, enabled: params["enabled"] as? Bool ?? true)
            }
            return true

        case "importRuleJSON":
            let json = params["json"] as? String ?? ""
            let comicsOnly = params["comicsOnly"] as? Bool ?? false
            try state.addRuleSourceJSON(json, comicsOnly: comicsOnly)
            return state.ruleSources.map { ["id": $0.id, "name": $0.name, "baseURL": $0.baseURL, "enabled": $0.enabled, "isComic": $0.content?.images != nil] }

        case "removeRuleSource":
            if let id = params["id"] as? String, let src = state.ruleSources.first(where: { $0.id == id }) {
                state.removeRuleSource(src)
            }
            return state.ruleSources.map { ["id": $0.id, "name": $0.name, "baseURL": $0.baseURL, "enabled": $0.enabled, "isComic": $0.content?.images != nil] }

        case "setRuleSourceEnabled":
            if let id = params["id"] as? String {
                state.setRuleSourceEnabled(id, enabled: params["enabled"] as? Bool ?? true)
            }
            return true

        case "probeSource":
            let id = params["id"] as? String ?? ""
            let start = Date()
            if id == "fanqie" {
                do {
                    let books = try await FanqieCatalog().search(keyword: "剑来")
                    let ms = Int(Date().timeIntervalSince(start) * 1000)
                    let msg = books.isEmpty ? "失败：无搜索结果" : "可用 · \(ms)ms（\(books.count)本）"
                    DevLog.log("Probe", "番茄小说 -> \(msg)")
                    return ["id": id, "status": msg]
                } catch {
                    let msg = "失败：\(error.localizedDescription)"
                    DevLog.log("Probe", "番茄小说 -> \(msg)")
                    return ["id": id, "status": msg]
                }
            } else if id == "wenku8" {
                let msg = await Self.probeWenku8(start: start)
                DevLog.log("Probe", "轻小说文库 -> \(msg)")
                return ["id": id, "status": msg]
            } else if let rule = state.ruleSources.first(where: { $0.id == id }) {
                do {
                    let books = try await RuleEngine(source: rule, timeout: 15, proxy: state.proxy).search(keyword: Self.probeKeyword(for: id))
                    let ms = Int(Date().timeIntervalSince(start) * 1000)
                    let msg = books.isEmpty ? "失败：无搜索结果" : "可用 · \(ms)ms（\(books.count)本）"
                    DevLog.log("Probe", "\(rule.name) -> \(msg)")
                    return ["id": id, "status": msg]
                } catch {
                    let msg = "失败：\(error.localizedDescription)"
                    DevLog.log("Probe", "\(rule.name) -> \(msg)")
                    return ["id": id, "status": msg]
                }
            }
            return ["id": id, "status": "未找到该书源"]

        case "probeAllSources":
            let rules = state.ruleSources
            let customs = state.sources
            let proxy = state.proxy
            let total = 1 + rules.count + customs.count
            enum Target: Sendable {
                case fanqie
                case rule(RuleSource, String)
                case custom(SourceDescriptor)
            }
            var queue: [Target] = [.fanqie]
            queue += rules.map { .rule($0, Self.probeKeyword(for: $0.id)) }
            queue += customs.map { .custom($0) }
            var completed = 0
            var results: [String: String] = [:]

            await withTaskGroup(of: (String, String, String).self) { group in
                var iterator = queue.makeIterator()
                func enqueue(_ item: Target) {
                    group.addTask {
                        let start = Date()
                        switch item {
                        case .fanqie:
                            do {
                                let books = try await FanqieCatalog().search(keyword: "剑来")
                                let ms = Int(Date().timeIntervalSince(start) * 1000)
                                return ("fanqie", FanqieCatalog.name, books.isEmpty ? "失败：无搜索结果" : "可用 · \(ms)ms（\(books.count)本）")
                            } catch {
                                return ("fanqie", FanqieCatalog.name, "失败：\(error.localizedDescription)")
                            }
                        case let .rule(source, kw):
                            if source.id == "wenku8" {
                                return (source.id, source.name, await Self.probeWenku8(start: start))
                            }
                            do {
                                let books = try await RuleEngine(source: source, timeout: 15, proxy: proxy).search(keyword: kw)
                                let ms = Int(Date().timeIntervalSince(start) * 1000)
                                return (source.id, source.name, books.isEmpty ? "失败：无搜索结果" : "可用 · \(ms)ms（\(books.count)本）")
                            } catch {
                                return (source.id, source.name, "失败：\(error.localizedDescription)")
                            }
                        case let .custom(source):
                            do {
                                let books = try await RemoteCatalog(proxyBaseURL: source.baseURL).search(keyword: "凡人修仙传", sourceName: source.name)
                                let ms = Int(Date().timeIntervalSince(start) * 1000)
                                return (source.id.uuidString, source.name, books.isEmpty ? "失败：无搜索结果" : "可用 · \(ms)ms（\(books.count)本）")
                            } catch {
                                return (source.id.uuidString, source.name, "失败：\(error.localizedDescription)")
                            }
                        }
                    }
                }
                for _ in 0..<6 {
                    guard let next = iterator.next() else { break }
                    enqueue(next)
                }
                for await (id, name, msg) in group {
                    completed += 1
                    results[id] = msg
                    DevLog.log("Probe", "\(name) -> \(msg)")
                    ShijuanBridge.emitEvent(type: "probeProgress", data: [
                        "id": id,
                        "status": msg,
                        "completed": completed,
                        "total": total,
                    ])
                    if let next = iterator.next() { enqueue(next) }
                }
            }
            return ["results": results]

        case "getNetworkConfig":
            let local = state.proxy.local ?? LocalProxy()
            return [
                "customBaseURL": state.proxy.customBaseURL,
                "local": [
                    "enabled": local.enabled,
                    "socks": local.socks,
                    "host": local.host,
                    "port": local.port,
                    "username": local.username,
                    "password": ProxyPassword.read(),
                ],
            ]

        case "saveNetworkConfig":
            var config = state.proxy
            config.customBaseURL = (params["customBaseURL"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard config.customBaseURL.isEmpty || config.isValidCustomURL else {
                throw NSError(domain: "Shijuan", code: 400, userInfo: [NSLocalizedDescriptionKey: "自定义书源 API 地址无效"])
            }
            var local = LocalProxy()
            local.enabled = params["enabled"] as? Bool ?? false
            local.socks = params["socks"] as? Bool ?? false
            local.host = (params["host"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            local.port = (params["port"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            local.username = params["username"] as? String ?? ""
            let password = params["password"] as? String ?? ""
            guard !local.enabled || local.valid else {
                throw NSError(domain: "Shijuan", code: 400, userInfo: [NSLocalizedDescriptionKey: "请输入有效的代理主机和端口（1–65535）"])
            }
            if password != ProxyPassword.read() { try ProxyPassword.save(password) }
            config.local = local
            state.proxy = config
            ReaderNetwork.configure(config, password: password)
            return true

        case "detectClashNode":
            let hostRaw = (params["host"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let host = hostRaw.isEmpty ? "127.0.0.1" : hostRaw
            for port in [9090, 9097, 8188, 5678, 10191, 9091] {
                var target = URLComponents()
                target.scheme = "http"; target.host = host; target.port = port; target.path = "/proxies"
                guard let url = target.url else { break }
                var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 1.5)
                req.setValue("application/json", forHTTPHeaderField: "Accept")
                guard let (data, resp) = try? await URLSession.shared.data(for: req),
                      (resp as? HTTPURLResponse)?.statusCode == 200,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let groups = json["proxies"] as? [String: [String: Any]] else { continue }
                for key in ["PROXY", "Proxy", "GLOBAL", "节点选择", "🚀 节点选择"] + groups.keys.sorted() {
                    if let current = groups[key]?["now"] as? String, !current.isEmpty, !["DIRECT", "REJECT"].contains(current) {
                        return ["node": "\(key)：\(current)"]
                    }
                }
            }
            return ["node": "未识别到节点，请确认 Clash 已启用外部控制器。"]

        case "runConnectivityChecks":
            let config = state.proxy
            let special = UserDefaults.standard.bool(forKey: "comic.jm.enabled")
            let sites = SiteProxy.allCases.filter { $0 != .jm || special }
            var requests = sites.map { site in
                (site.name, site == .zlib
                    ? ZLibraryCatalog.request(base: config.base(site), keyword: "ping", limit: 1)
                    : URLRequest(url: config.routed(site.standard, site: site)))
            }
            for source in state.ruleSources where source.enabled && SiteProxy(rawValue: source.id) == nil {
                if let url = URL(string: source.baseURL), url.host != nil {
                    requests.append((source.name, URLRequest(url: url)))
                }
            }
            requests.append(("漫画图片线路", URLRequest(url: URL(string: "https://s1.bzcdn.net/scomic/yirenzhixia-dongmantang/0/0-a1k5/1.jpg")!)))
            var checks: [String: String] = [:]
            await withTaskGroup(of: (String, String).self) { group in
                for (name, orig) in requests {
                    group.addTask {
                        var req = orig; req.timeoutInterval = 8; req.cachePolicy = .reloadIgnoringLocalCacheData
                        let start = Date()
                        do {
                            let (_, resp) = try await ReaderNetwork.session.data(for: req)
                            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                            return (name, "HTTP \(code) · \(Int(Date().timeIntervalSince(start) * 1000)) ms")
                        } catch {
                            return (name, error.localizedDescription)
                        }
                    }
                }
                for await (name, status) in group { checks[name] = status }
            }
            return ["checks": checks]

        case "getCacheSummary":
            let cachedBooks = state.books.filter { !$0.isImported && $0.sourceURL != nil && $0.chapters.contains(where: \.isCached) }
            let cachedComics = ComicCacheStore.shared.cachedComicsSummary()
            return [
                "books": cachedBooks.map { ["id": $0.id.uuidString, "title": $0.title, "cachedCount": $0.chapters.filter(\.isCached).count] },
                "comics": cachedComics.map {
                    [
                        "title": $0.comic.title,
                        "url": $0.comic.url.absoluteString,
                        "episodeCount": $0.episodeCount,
                        "sizeText": ByteCountFormatter.string(fromByteCount: $0.bytes, countStyle: .file),
                    ]
                },
                "diskBytes": URLCache.shared.currentDiskUsage,
                "diskText": ByteCountFormatter.string(fromByteCount: Int64(URLCache.shared.currentDiskUsage), countStyle: .file),
            ]

        case "clearCache":
            let bookIDStr = params["bookID"] as? String
            let comicURLStr = params["comicUrl"] as? String
            if let comicURLStr, let comicURL = URL(string: comicURLStr) {
                ComicCacheStore.shared.removeComic(comicURL: comicURL)
            } else if let bookIDStr, let uuid = UUID(uuidString: bookIDStr) {
                state.clearRemoteCache(bookID: uuid)
            } else {
                state.clearRemoteCache(bookID: nil)
                ComicArtwork.clearPageCache()
            }
            return true

        case "clearSearchHistory":
            for key in ["novel.search.history", "comic.search.history", "comic.special.search.history"] {
                UserDefaults.standard.removeObject(forKey: key)
            }
            return true

        case "pickNovelBackground":
            return try await presentPhotoPicker(runtime: runtime)

        case "removeNovelBackground":
            try runtime.background.remove()
            return ["backgroundUri": ""]

        case "ttsStart":
            let text = params["text"] as? String ?? ""
            runtime.speech.start(text: text) {
                ShijuanBridge.emitEvent(type: "ttsChapterFinished", data: [:])
            }
            return runtime.speech.statePayload

        case "ttsTogglePause":
            runtime.speech.togglePause()
            return runtime.speech.statePayload

        case "ttsCycleRate":
            runtime.speech.cycleRate()
            return runtime.speech.statePayload

        case "ttsStop":
            runtime.speech.stop()
            return runtime.speech.statePayload

        case "getDevLogs":
            return ["entries": DevLog.shared.entries, "text": DevLog.shared.exportText()]

        case "clearDevLogs":
            DevLog.shared.clear()
            return true

        default:
            throw NSError(domain: "Shijuan", code: 404, userInfo: [NSLocalizedDescriptionKey: "未知原生动作: \(action)"])
        }
    }

    // MARK: - Helpers

    private nonisolated static func probeKeyword(for id: String) -> String {
        switch id {
        case "qqreading": return "三体"
        case "lnovel", "sfacg", "esjzone": return "异世界"
        default: return "凡人修仙传"
        }
    }

    private nonisolated static func probeWenku8(start: Date) async -> String {
        let localBooks = Wenku8Catalog.search(keyword: "刀剑")
        let dir = await Wenku8Catalog.webDirectory(bookID: 2140)
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        if let dir, !dir.isEmpty {
            return "可用 · \(ms)ms（索引\(localBooks.count)本+直连目录）"
        }
        return "可用 · \(ms)ms（本地索引\(localBooks.count)本）"
    }

    private struct PaginatedSlice {
        let kind: String
        let location: Int
        let length: Int
        let text: String?
        let uri: String?
    }

    private nonisolated static func paginateText(
        chapterTitle: String,
        bodyText: String,
        size: CGSize,
        font: Double,
        spacing: Double
    ) -> (slices: [PaginatedSlice], totalLength: Int) {
        let available = CGSize(width: max(40, size.width - 44), height: max(font * 2.5, size.height - 24))
        let segments = NovelText.segments(from: bodyText)
        var slices: [PaginatedSlice] = []
        var cursor = 0
        var titleInserted = false

        if segments.isEmpty && !chapterTitle.isEmpty {
            let ns = chapterTitle as NSString
            slices.append(PaginatedSlice(kind: "text", location: 0, length: ns.length, text: chapterTitle, uri: nil))
            return (slices, max(1, ns.length))
        }

        for seg in segments {
            switch seg {
            case let .text(chunk):
                let textToPaginate: String
                if !titleInserted && !chapterTitle.isEmpty {
                    textToPaginate = chapterTitle + "\n\n" + chunk
                    titleInserted = true
                } else {
                    textToPaginate = chunk
                }
                let style = NSMutableParagraphStyle()
                style.lineSpacing = spacing
                let attr = NSAttributedString(
                    string: textToPaginate,
                    attributes: [.font: UIFont.systemFont(ofSize: font), .paragraphStyle: style]
                )
                let storage = NSTextStorage(attributedString: attr)
                let layout = NSLayoutManager()
                storage.addLayoutManager(layout)
                let source = textToPaginate as NSString
                var end = 0
                while end < storage.length {
                    let box = NSTextContainer(size: available)
                    box.lineFragmentPadding = 0
                    layout.addTextContainer(box)
                    let range = layout.characterRange(forGlyphRange: layout.glyphRange(for: box), actualGlyphRange: nil)
                    guard NSMaxRange(range) > end else { break }
                    let pageStr = source.substring(with: range)
                    slices.append(PaginatedSlice(
                        kind: "text",
                        location: cursor + range.location,
                        length: range.length,
                        text: pageStr,
                        uri: nil
                    ))
                    end = NSMaxRange(range)
                }
                cursor += source.length
            case let .image(url):
                if !titleInserted && !chapterTitle.isEmpty {
                    titleInserted = true
                    let nsTitle = chapterTitle as NSString
                    slices.append(PaginatedSlice(kind: "text", location: cursor, length: max(1, nsTitle.length), text: chapterTitle, uri: nil))
                    cursor += max(1, nsTitle.length)
                }
                slices.append(PaginatedSlice(kind: "image", location: cursor, length: 1, text: nil, uri: url.absoluteString))
                cursor += 1
            }
        }
        return (slices, max(1, cursor))
    }

    @MainActor
    private func readPreferencesPayload(state: AppState, runtime: ShijuanRuntime) -> [String: Any] {
        let d = UserDefaults.standard
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let bgFile = support.appendingPathComponent("NovelBackground.jpg")
        let bgUri = runtime.background.image != nil && FileManager.default.fileExists(atPath: bgFile.path)
            ? bgFile.absoluteString + "?v=\(Int(Date().timeIntervalSince1970))"
            : ""
        return [
            "reader.fontSize": d.object(forKey: "reader.fontSize") as? Double ?? 19.0,
            "reader.lineHeight": d.object(forKey: "reader.lineHeight") as? Double ?? 1.75,
            "reader.pageMode": d.string(forKey: "reader.pageMode") ?? "slide",
            "reader.theme": d.integer(forKey: "reader.theme"),
            "reader.showProgress": d.bool(forKey: "reader.showProgress"),
            "comic.jm.enabled": d.bool(forKey: "comic.jm.enabled"),
            "comic.reader.mode": d.string(forKey: "comic.reader.mode") ?? "scroll",
            "comic.reader.zoom": d.object(forKey: "comic.reader.zoom") as? Bool ?? true,
            "eink.enabled": d.bool(forKey: "eink.enabled"),
            "eink.panel": d.string(forKey: "eink.panel") ?? "oled",
            "eink.lcdDark": d.bool(forKey: "eink.lcdDark"),
            "dev.enabled": d.bool(forKey: "dev.enabled"),
            "ota.customMirror": OTABundleManager.shared.customMirror,
            "ota.autoCheck": d.object(forKey: "ota.autoCheck") as? Bool ?? true,
            "ota.ignoredVersion": d.string(forKey: "ota.ignoredVersion") ?? "",
            "novelBackgroundUri": bgUri,
        ]
    }

    private func serializeBook(_ book: Book, includeChapters: Bool) -> [String: Any] {
        var dict: [String: Any] = [
            "id": book.id.uuidString,
            "title": book.title,
            "author": book.author,
            "progress": book.progress,
            "isDownloaded": book.isDownloaded,
            "sourceURL": book.sourceURL?.absoluteString as Any,
            "sourceName": book.sourceName,
            "coverURL": book.coverURL?.absoluteString as Any,
            "intro": book.intro,
            "isImported": book.isImported,
            "currentChapterID": book.currentChapterID as Any,
            "onShelf": book.onShelf,
            "lastReadAt": book.lastReadAt.map { $0.timeIntervalSince1970 * 1000 } as Any,
            "chapterCount": book.chapters.count,
            "cachedCount": book.chapters.filter(\.isCached).count,
        ]
        if includeChapters {
            dict["chapters"] = book.chapters.map { ch in
                [
                    "id": ch.id,
                    "title": ch.title,
                    "url": ch.url?.absoluteString as Any,
                    "isCached": ch.isCached,
                    "isLocked": ch.isLocked as Any,
                    "volume": ch.volume as Any,
                ] as [String: Any]
            }
        }
        return dict
    }

    private func serializeComic(_ item: ComicItem) -> [String: Any] {
        [
            "id": item.url.absoluteString,
            "title": item.title,
            "url": item.url.absoluteString,
            "sourceId": item.source.id,
            "sourceName": item.source.name,
            "coverURL": item.coverURL?.absoluteString as Any,
            "author": item.author as Any,
            "summary": item.summary as Any,
            "latest": item.latest as Any,
            "isJM": item.source == .jm,
        ]
    }

    @MainActor
    private func resolveComicItem(_ dict: [String: Any], state: AppState) -> ComicItem? {
        guard let urlStr = dict["url"] as? String, let url = URL(string: urlStr),
              let title = dict["title"] as? String else { return nil }
        let sourceID = dict["sourceId"] as? String ?? ""
        let isJM = dict["isJM"] as? Bool ?? (sourceID == ComicSourceEntry.jm.id)
        let source: ComicSourceEntry
        if isJM {
            source = .jm
        } else if let matched = state.comicSources.first(where: { $0.id == sourceID }) {
            source = matched
        } else if let first = ComicSourceEntry.builtins.first(where: { $0.base.host == url.host }) {
            source = first
        } else {
            source = .manhuagui
        }
        let coverURL = (dict["coverURL"] as? String).flatMap(URL.init(string:))
        return ComicItem(
            title: title,
            url: url,
            source: source,
            coverURL: coverURL,
            author: dict["author"] as? String,
            summary: dict["summary"] as? String,
            latest: dict["latest"] as? String
        )
    }

    @MainActor
    private func topViewController() -> UIViewController? {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        var current = windows.first(where: \.isKeyWindow)?.rootViewController ?? windows.first?.rootViewController
        while let presented = current?.presentedViewController {
            current = presented
        }
        return current
    }

    @MainActor
    private func presentShareSheet(items: [Any]) {
        guard let presenter = topViewController() else { return }
        let activity = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let popover = activity.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
        }
        presenter.present(activity, animated: true)
    }

    @MainActor
    private func presentDocumentImporter(state: AppState) async throws -> [String: Any] {
        guard let presenter = topViewController() else {
            throw NSError(domain: "Shijuan", code: 500, userInfo: [NSLocalizedDescriptionKey: "无法打开文件选择器"])
        }
        let types: [UTType] = [.plainText, .pdf, UTType(filenameExtension: "epub") ?? .data]
        return try await withCheckedThrowingContinuation { continuation in
            let delegate = DocumentPickerCoordinator { [weak self] urls in
                self?.docPickerDelegate = nil
                guard let url = urls.first else {
                    continuation.resume(returning: ["cancelled": true])
                    return
                }
                do {
                    try state.addImportedBook(from: url)
                    continuation.resume(returning: [
                        "cancelled": false,
                        "books": state.books.map { self?.serializeBook($0, includeChapters: true) ?? [:] },
                    ])
                } catch {
                    continuation.resume(throwing: error)
                }
            }
            self.docPickerDelegate = delegate
            let picker = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: false)
            picker.allowsMultipleSelection = false
            picker.delegate = delegate
            presenter.present(picker, animated: true)
        }
    }

    @MainActor
    private func presentPhotoPicker(runtime: ShijuanRuntime) async throws -> [String: Any] {
        guard let presenter = topViewController() else {
            throw NSError(domain: "Shijuan", code: 500, userInfo: [NSLocalizedDescriptionKey: "无法打开相册"])
        }
        return try await withCheckedThrowingContinuation { continuation in
            var config = PHPickerConfiguration(photoLibrary: .shared())
            config.filter = .images
            config.selectionLimit = 1
            let delegate = PhotoPickerCoordinator { [weak self] data in
                self?.photoPickerDelegate = nil
                guard let data else {
                    continuation.resume(returning: ["cancelled": true])
                    return
                }
                Task.detached(priority: .userInitiated) {
                    do {
                        let prepared = try NovelBackground.prepare(data)
                        await MainActor.run {
                            do {
                                try ShijuanRuntime.shared.background.replace(with: prepared)
                                let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                                let bgFile = support.appendingPathComponent("NovelBackground.jpg")
                                continuation.resume(returning: [
                                    "cancelled": false,
                                    "backgroundUri": bgFile.absoluteString + "?v=\(Int(Date().timeIntervalSince1970))",
                                ])
                            } catch {
                                continuation.resume(throwing: error)
                            }
                        }
                    } catch {
                        await MainActor.run {
                            continuation.resume(throwing: error)
                        }
                    }
                }
            }
            self.photoPickerDelegate = delegate
            let picker = PHPickerViewController(configuration: config)
            picker.delegate = delegate
            presenter.present(picker, animated: true)
        }
    }
}

private final class DocumentPickerCoordinator: NSObject, UIDocumentPickerDelegate {
    private let completion: ([URL]) -> Void
    private var finished = false

    init(_ completion: @escaping ([URL]) -> Void) { self.completion = completion }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard !finished else { return }
        finished = true
        completion(urls)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        guard !finished else { return }
        finished = true
        completion([])
    }
}

private final class PhotoPickerCoordinator: NSObject, PHPickerViewControllerDelegate {
    private let completion: (Data?) -> Void
    private var finished = false

    init(_ completion: @escaping (Data?) -> Void) { self.completion = completion }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard !finished else { return }
        finished = true
        guard let provider = results.first?.itemProvider else {
            completion(nil)
            return
        }
        provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
            DispatchQueue.main.async {
                self.completion(data)
            }
        }
    }
}
