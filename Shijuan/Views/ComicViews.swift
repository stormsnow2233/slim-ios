import SwiftUI
import UIKit
import WebKit

struct ComicRuleImportView: View {
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var json = ""
    @State private var error: String?

    var body: some View {
        Form {
            Section("粘贴拾卷规则 JSON（单个或数组）") {
                TextEditor(text: $json).frame(minHeight: 180).autocorrectionDisabled().textInputAutocapitalization(.never)
                if json.isEmpty {
                    Button("填入格式示例") {
                        json = """
                        {
                          "name": "我的漫画站", "base": "https://example.org",
                          "search": {"url":"/search?q={key}", "list":".result a", "fields":{"title":"@text", "url":"@href"}},
                          "toc": {"list":".chapters a"},
                          "content": {"images":".reader img@data-src"}
                        }
                        """
                    }
                }
                Text("按源站填写搜索、目录和图片规则。导入后可在设置的「规则书源」中启停或删除。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let error { Text(error).foregroundStyle(.red) }
            Button("导入") {
                do { try state.addRuleSourceJSON(json, comicsOnly: true); dismiss() }
                catch { self.error = error.localizedDescription }
            }.disabled(json.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }.navigationTitle("导入漫画源")
    }
}

struct ComicDirectory: View {
    let comic: ComicItem
    @EnvironmentObject private var state: AppState
    @State private var detail: ComicDetail?
    @State private var attempt = 0
    @State private var error: String?
    @State private var offlineNote: String?
    @State private var selected: ReaderStart?
    @State private var descending = false
    @State private var preview: ComicPageList?
    @State private var previewError: String?
    @State private var previewAttempt = 0
    @State private var lastChapter: String?
    @State private var cachedURLs: Set<URL> = []
    @State private var isCaching = false
    @State private var cacheDone = 0
    @State private var cacheTotal = 0
    @State private var cacheError: String?
    @State private var selectiveCache = false

    private var key: String { "comic.chapter." + comic.url.absoluteString }
    private var full: ComicItem { detail?.comic ?? comic }
    private var chapters: [ComicEpisode] { detail?.chapters ?? [] }
    private var resume: ComicEpisode? { chapters.first { $0.url.absoluteString == lastChapter } }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 16) {
                    ComicCover(comic: full).frame(width: 108)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(full.title).font(.title3.bold())
                        Text([full.source.name, full.author].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(.secondary)
                        if let latest = full.latest, !latest.isEmpty { Text("最新：" + latest).font(.caption) }
                        Button {
                            if let ch = resume ?? chapters.first { selected = ReaderStart(chapter: ch) }
                        } label: { Label(resume.map { "继续看 · " + $0.title } ?? "开始阅读", systemImage: "book.fill").lineLimit(2) }
                        .buttonStyle(.borderedProminent).disabled(chapters.isEmpty)
                    }
                    Spacer(minLength: 0)
                }.padding(14).background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                if comic.source != .jm {
                    let saved = state.comicShelf.contains { $0.id == full.id }
                    Button {
                        if saved {
                            state.comicShelf.removeAll { $0.id == full.id }
                        } else {
                            state.comicShelf.insert(full, at: 0)
                            if !chapters.isEmpty {
                                ComicCacheStore.shared.saveDirectory(comic: full, chapters: chapters)
                            }
                        }
                    } label: { Label(saved ? "已在书架" : "加入书架", systemImage: saved ? "bookmark.fill" : "bookmark") }
                }
                if !chapters.isEmpty {
                    comicCacheBar
                    if let cacheError {
                        Text(cacheError).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if let offlineNote {
                    Text(offlineNote).font(.caption).foregroundStyle(.secondary)
                }
                if let summary = full.summary, !summary.isEmpty {
                    Text("简介").font(.headline)
                    Text(summary).font(.subheadline).foregroundStyle(.secondary)
                }
                if let error { Text(error); Button("重新加载目录") { detail = nil; attempt += 1 } }
                else if chapters.isEmpty { ProgressView("正在加载目录…") }
                if let first = chapters.first {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("试读预览 · " + first.title).font(.headline)
                        if let preview {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(0..<min(6, preview.images.count), id: \.self) { index in
                                        Button { selected = ReaderStart(chapter: first, page: index) } label: {
                                            PageThumbnail(pages: preview, index: index, jm: full.source == .jm).frame(width: 82)
                                        }.buttonStyle(.plain)
                                    }
                                }
                            }
                        } else if let previewError {
                            Text(previewError).font(.caption); Button("重试预览") { previewAttempt += 1 }
                        } else { ProgressView("正在加载预览…") }
                    }.task(id: "\(previewAttempt)-\(first.url.absoluteString)") {
                        guard preview == nil else { return }
                        previewError = nil
                        if let local = ComicCacheStore.shared.localPageList(comic: full, episode: first) {
                            preview = local
                            return
                        }
                        do {
                            let pages = try await ComicCatalog.pages(first, comic: full)
                            try Task.checkCancellation(); preview = pages
                        } catch { if !Task.isCancelled { previewError = error.localizedDescription } }
                    }
                    HStack {
                        Text("话数 · \(chapters.count)").font(.headline); Spacer()
                        Button { descending.toggle() } label: { Label(descending ? "倒序" : "正序", systemImage: "arrow.up.arrow.down") }
                    }
                    ForEach(descending ? Array(chapters.reversed()) : chapters) { chapter in
                        Button { selected = ReaderStart(chapter: chapter) } label: {
                            HStack(spacing: 8) {
                                Text(chapter.title).foregroundStyle(.primary); Spacer()
                                if resume == chapter {
                                    Text("看到这")
                                        .font(.caption2.weight(.medium))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                                        .foregroundStyle(Color.accentColor)
                                }
                                if cachedURLs.contains(chapter.url) {
                                    Text("已缓存")
                                        .font(.caption2.weight(.medium))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.green.opacity(0.16), in: Capsule())
                                        .foregroundStyle(.green)
                                }
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                            }.contentShape(Rectangle())
                        }
                        Divider()
                    }
                }
            }.padding(16)
        }
        .navigationTitle("漫画详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    detail = nil
                    offlineNote = nil
                    attempt += 1
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("刷新目录")
            }
        }
        .sheet(isPresented: $selectiveCache) {
            ComicEpisodeCacheSheet(
                episodes: chapters,
                cachedURLs: cachedURLs
            ) { toDownload, toRemove in
                if !toRemove.isEmpty {
                    ComicCacheStore.shared.removeEpisodes(comicURL: full.url, episodeURLs: toRemove)
                    refreshCachedStatus()
                }
                if !toDownload.isEmpty {
                    let targetList = chapters.filter { toDownload.contains($0.url) }
                    startDownload(episodes: targetList)
                }
            }
        }
        .task(id: attempt) {
            error = nil
            offlineNote = nil
            lastChapter = UserDefaults.standard.string(forKey: key)
            guard detail == nil else {
                refreshCachedStatus()
                return
            }
            do {
                let fetched = try await ComicCatalog.detail(comic)
                try Task.checkCancellation()
                detail = fetched
                state.syncComicMetadata(fetched.comic)
                if state.comicShelf.contains(where: { $0.id == fetched.comic.id }) {
                    ComicCacheStore.shared.saveDirectory(comic: fetched.comic, chapters: fetched.chapters)
                }
                refreshCachedStatus()
            } catch {
                guard !Task.isCancelled else { return }
                if let cached = ComicCacheStore.shared.loadDirectory(for: comic.url) {
                    detail = cached
                    offlineNote = "离线模式 · 使用本地缓存目录"
                    refreshCachedStatus()
                } else {
                    self.error = error.localizedDescription
                }
            }
        }
        .fullScreenCover(item: $selected, onDismiss: {
            lastChapter = UserDefaults.standard.string(forKey: key)
            refreshCachedStatus()
        }) { start in
            ComicReader(comic: full, chapters: chapters, start: start, preview: start.chapter == chapters.first ? preview : nil)
        }
    }

    private var comicCacheBar: some View {
        let missing = chapters.filter { !cachedURLs.contains($0.url) }
        return HStack {
            Image(systemName: "arrow.down.circle")
            VStack(alignment: .leading, spacing: 2) {
                if isCaching && cacheTotal > 0 {
                    Text("正在缓存 · \(cacheDone) / \(cacheTotal) 话")
                } else {
                    Text("已缓存 \(cachedURLs.count) / \(chapters.count) 话")
                }
            }
            Spacer()
            if !isCaching {
                Menu("缓存") {
                    if !missing.isEmpty {
                        Button("全话下载") { startDownload(episodes: missing) }
                    }
                    Button("分话下载 / 管理") { selectiveCache = true }
                    Button("更新下载") { updateAndDownloadMissing() }
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .font(.subheadline)
        .padding(12)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
    }

    private func refreshCachedStatus() {
        cachedURLs = ComicCacheStore.shared.cachedEpisodeURLs(for: full.url, among: chapters)
    }

    private func startDownload(episodes: [ComicEpisode]) {
        guard !isCaching, !episodes.isEmpty else { return }
        ComicCacheStore.shared.saveDirectory(comic: full, chapters: chapters)
        isCaching = true
        cacheDone = 0
        cacheTotal = episodes.count
        cacheError = nil
        Task {
            let err = await ComicCacheStore.shared.downloadEpisodes(comic: full, episodes: episodes) { done, total in
                cacheDone = done
                cacheTotal = total
                refreshCachedStatus()
            }
            cacheError = err
            refreshCachedStatus()
            isCaching = false
        }
    }

    private func updateAndDownloadMissing() {
        guard !isCaching else { return }
        isCaching = true
        cacheDone = 0
        cacheTotal = 0
        cacheError = nil
        Task {
            do {
                let latest = try await ComicCatalog.detail(full)
                detail = latest
                state.syncComicMetadata(latest.comic)
                ComicCacheStore.shared.saveDirectory(comic: latest.comic, chapters: latest.chapters)
                refreshCachedStatus()
                let missing = latest.chapters.filter { !cachedURLs.contains($0.url) }
                if !missing.isEmpty {
                    cacheTotal = missing.count
                    cacheError = await ComicCacheStore.shared.downloadEpisodes(comic: latest.comic, episodes: missing) { done, total in
                        cacheDone = done
                        cacheTotal = total
                        refreshCachedStatus()
                    }
                }
            } catch {
                let missing = chapters.filter { !cachedURLs.contains($0.url) }
                if !missing.isEmpty {
                    cacheTotal = missing.count
                    cacheError = await ComicCacheStore.shared.downloadEpisodes(comic: full, episodes: missing) { done, total in
                        cacheDone = done
                        cacheTotal = total
                        refreshCachedStatus()
                    }
                } else {
                    cacheError = error.localizedDescription
                }
            }
            refreshCachedStatus()
            isCaching = false
        }
    }
}

private struct ComicEpisodeCacheSheet: View {
    let episodes: [ComicEpisode]
    let cachedURLs: Set<URL>
    let onApply: (_ download: Set<URL>, _ remove: Set<URL>) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<URL>
    @State private var filter = ""

    init(episodes: [ComicEpisode], cachedURLs: Set<URL>, onApply: @escaping (_ download: Set<URL>, _ remove: Set<URL>) -> Void) {
        self.episodes = episodes
        self.cachedURLs = cachedURLs
        self.onApply = onApply
        _selected = State(initialValue: cachedURLs)
    }

    private var filtered: [ComicEpisode] {
        let q = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return episodes }
        return episodes.filter { $0.title.localizedCaseInsensitiveContains(q) }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(filtered) { ep in
                    let isChecked = selected.contains(ep.url)
                    Button {
                        if isChecked { selected.remove(ep.url) }
                        else { selected.insert(ep.url) }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isChecked ? Color.accentColor : .secondary)
                            Text(ep.title).foregroundStyle(.primary)
                            Spacer()
                            if cachedURLs.contains(ep.url) {
                                Text("已缓存").font(.caption2).foregroundStyle(.green)
                            }
                        }
                    }
                }
            }
            .searchable(text: $filter, prompt: "筛选话数")
            .navigationTitle("分话缓存 (\(selected.count)/\(episodes.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("全选") { selected = Set(episodes.map(\.url)) }
                    Button("反选") {
                        selected = Set(episodes.map(\.url)).subtracting(selected)
                    }
                    Spacer()
                    Button("清空已选") { selected.removeAll() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") {
                        let toDownload = selected.subtracting(cachedURLs)
                        let toRemove = cachedURLs.subtracting(selected)
                        dismiss()
                        onApply(toDownload, toRemove)
                    }
                }
            }
        }
    }
}

private struct ReaderStart: Identifiable {
    let chapter: ComicEpisode
    var page: Int?
    var id: URL { chapter.url }
}

private struct PageThumbnail: View {
    let pages: ComicPageList
    let index: Int
    let jm: Bool
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        RoundedRectangle(cornerRadius: 8).fill(Color(uiColor: .secondarySystemBackground))
            .aspectRatio(0.72, contentMode: .fit)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
                else if failed { Image(systemName: "photo").foregroundStyle(.secondary) }
                else { ProgressView() }
            }.clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .bottomTrailing) {
                Text("\(index + 1)").font(.caption2.bold()).foregroundStyle(.white).padding(4)
                    .background(.black.opacity(0.65), in: Capsule()).padding(3)
            }
            .accessibilityLabel("第 \(index + 1) 页")
            .task(id: pages.images[index]) {
                image = nil; failed = false
                do {
                    let loaded = try await ComicArtwork.load(pages.images[index], referer: pages.referer, jm: jm, thumbnail: true)
                    try Task.checkCancellation(); image = loaded
                } catch { if !Task.isCancelled { failed = true } }
            }.onDisappear { image = nil }
    }
}

private struct ComicReader: View {
    let comic: ComicItem
    let chapters: [ComicEpisode]
    @EnvironmentObject private var state: AppState
    @Environment(\.dismiss) private var dismiss
    @AppStorage("comic.reader.mode") private var modeRaw = PageTurnMode.scroll.rawValue
    @AppStorage("eink.enabled") private var einkEnabled = false
    @AppStorage("eink.panel") private var einkPanel = "oled"
    @AppStorage("eink.lcdDark") private var einkLcdDark = false
    @State private var controls = true
    @State private var overview = false
    let start: ReaderStart
    let preview: ComicPageList?
    @State private var chapterIndex: Int
    @State private var page = 0
    @State private var requestedPage: Int?
    @State private var attempt = 0
    @State private var pages: ComicPageList?
    @State private var error: String?
    @State private var didRegisterReader = false

    private var chapter: ComicEpisode { chapters[chapterIndex] }
    private var pageKey: String { "comic.page." + chapter.url.absoluteString }
    private var mode: PageTurnMode { PageTurnMode(rawValue: modeRaw) ?? .scroll }
    private var effectiveMode: PageTurnMode { (mode == .curl && einkEnabled) ? .slide : mode }
    private var einkConfig: EinkConfig { EinkConfig(enabled: einkEnabled, panel: einkPanel, lcdDark: einkLcdDark) }

    init(comic: ComicItem, chapters: [ComicEpisode], start: ReaderStart, preview: ComicPageList?) {
        self.comic = comic; self.chapters = chapters
        self.start = start; self.preview = preview
        _chapterIndex = State(initialValue: chapters.firstIndex(of: start.chapter) ?? 0)
        _requestedPage = State(initialValue: start.page)
    }

    private var modeIcon: String {
        switch mode {
        case .scroll: return "arrow.up.and.down"
        case .slide: return "arrow.left.and.right"
        case .manga: return "arrow.right.to.line"
        case .curl: return "book.pages"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if controls {
                HStack {
                    Button { dismiss() } label: { Label("返回详情", systemImage: "chevron.left").labelStyle(.iconOnly) }
                    Text(chapter.title).font(.headline).lineLimit(1); Spacer()
                    Menu {
                        Picker("阅读方式", selection: $modeRaw) {
                            ForEach(PageTurnMode.allCases) { item in
                                Text(item.title).tag(item.rawValue)
                            }
                        }
                    } label: { Label(mode.title, systemImage: modeIcon).font(.subheadline) }
                }.padding(.horizontal).frame(minHeight: 44)
            }
            if let pages, pages.images.indices.contains(page) {
                Group {
                    switch effectiveMode {
                    case .scroll:
                        ComicScrollPages(pages: pages, jm: comic.source == .jm, page: $page, toggleControls: { controls.toggle() })
                            .id(chapter.url)
                    case .slide, .manga:
                        let isManga = effectiveMode == .manga
                        ComicPagedReader(pages: pages, jm: comic.source == .jm, isManga: isManga, page: $page) { fraction in
                            let normalized = isManga ? (1.0 - fraction) : fraction
                            if normalized < 0.30 { turn(-1, count: pages.images.count) }
                            else if normalized > 0.70 { turn(1, count: pages.images.count) }
                            else { controls.toggle() }
                        }.id("\(chapter.url.absoluteString)-\(effectiveMode.rawValue)")
                    case .curl:
                        ComicCurlReader(
                            pages: pages,
                            jm: comic.source == .jm,
                            page: $page,
                            paperUIColor: einkEnabled ? einkConfig.uiBackgroundColor : .black,
                            textUIColor: einkEnabled ? einkConfig.uiForegroundColor : .white,
                            hasNextChapter: chapterIndex + 1 < chapters.count,
                            onBoundary: { delta in
                                open(chapterIndex + delta, at: delta < 0 ? Int.max : 0)
                            },
                            onCenterTap: { controls.toggle() }
                        ).id(chapter.url)
                    }
                }.overlay(alignment: .bottomTrailing) {
                    if !controls {
                        Text("\(page + 1) / \(pages.images.count)")
                            .font(.caption.monospacedDigit())
                            .padding(5)
                            .background(.regularMaterial, in: Capsule())
                            .padding(8)
                            .allowsHitTesting(false)
                    }
                }
                if controls {
                    VStack(spacing: 8) {
                        if pages.images.count > 1 {
                            StepHapticSlider(
                                currentPage: page,
                                totalPages: pages.images.count,
                                einkEnabled: einkEnabled,
                                onJump: { target in
                                    page = target
                                }
                            )
                        }
                        HStack {
                            Button(effectiveMode == .scroll || page == 0 ? "上一话" : "上一页") {
                                if effectiveMode == .scroll { open(chapterIndex - 1) } else { turn(-1, count: pages.images.count) }
                            }.disabled((effectiveMode == .scroll || page == 0) && chapterIndex == 0)
                            Spacer(); Button { overview = true } label: {
                                Label("\(page + 1) / \(pages.images.count)", systemImage: "square.grid.3x3").monospacedDigit()
                            }.accessibilityLabel("页面预览，第 \(page + 1) 页，共 \(pages.images.count) 页")
                            Spacer(); Button(effectiveMode == .scroll || page + 1 == pages.images.count ? "下一话" : "下一页") {
                                if effectiveMode == .scroll { open(chapterIndex + 1) } else { turn(1, count: pages.images.count) }
                            }.disabled((effectiveMode == .scroll || page + 1 == pages.images.count) && chapterIndex + 1 == chapters.count)
                            Menu {
                                ForEach(chapters.indices, id: \.self) { i in Button(chapters[i].title) { open(i) } }
                            } label: { Label("章节目录", systemImage: "list.bullet").labelStyle(.iconOnly) }
                        }
                    }.padding(.horizontal).padding(.vertical, 6)
                }
            } else if let error {
                Spacer(); Text(error); Button("重试") { attempt += 1 }; Spacer()
            } else { Spacer(); ProgressView("正在加载本话…"); Spacer() }
        }
        .onAppear {
            if !didRegisterReader {
                didRegisterReader = true
                state.activeReaderCount += 1
            }
        }
        .onDisappear {
            if didRegisterReader {
                didRegisterReader = false
                state.activeReaderCount = max(0, state.activeReaderCount - 1)
            }
        }
        .sheet(isPresented: $overview) {
            if let pages {
                NavigationStack {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 80, maximum: 120))], spacing: 10) {
                                ForEach(pages.images.indices, id: \.self) { i in
                                    Button { page = i; overview = false } label: {
                                        PageThumbnail(pages: pages, index: i, jm: comic.source == .jm)
                                            .overlay { if i == page { RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor, lineWidth: 3) } }
                                    }.buttonStyle(.plain).id(i)
                                }
                            }.padding()
                        }.onAppear { proxy.scrollTo(page, anchor: .center) }
                    }.navigationTitle("页面预览").navigationBarTitleDisplayMode(.inline)
                        .toolbar { Button("完成") { overview = false } }
                }
            }
        }
        .onChange(of: modeRaw) { raw in
            UserDefaults.standard.set(raw == PageTurnMode.scroll.rawValue, forKey: "comic.reader.vertical")
        }
        .onChange(of: page) { value in
            if let pages, pages.images.indices.contains(value) { UserDefaults.standard.set(value, forKey: pageKey) }
        }
        .task(id: "\(chapterIndex):\(attempt)") {
            pages = nil; error = nil
            do {
                let result: ComicPageList
                if let local = ComicCacheStore.shared.localPageList(comic: comic, episode: chapter) {
                    result = local
                } else if chapter == start.chapter, let preview {
                    result = preview
                } else {
                    result = try await ComicCatalog.pages(chapter, comic: comic)
                }
                try Task.checkCancellation()
                guard !result.images.isEmpty else { throw ComicFailure("本话没有图片") }
                let defaults = UserDefaults.standard
                let savedPage = requestedPage ?? defaults.integer(forKey: pageKey)
                page = min(max(0, savedPage), result.images.count - 1)
                requestedPage = nil
                defaults.set(page, forKey: pageKey)
                pages = result
                defaults.set(chapter.url.absoluteString, forKey: "comic.chapter." + comic.url.absoluteString)
                ComicHistory.record(comic)
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }

    private func open(_ index: Int, at start: Int? = nil) {
        guard chapters.indices.contains(index), index != chapterIndex else { return }
        pages = nil; requestedPage = start; chapterIndex = index
    }

    private func turn(_ delta: Int, count: Int) {
        let target = page + delta
        if (0..<count).contains(target) { page = target }
        else if chapters.indices.contains(chapterIndex + delta) { open(chapterIndex + delta, at: delta < 0 ? Int.max : 0) }
        else { controls.toggle() }
    }
}

private struct ComicPagedReader: View {
    let pages: ComicPageList
    let jm: Bool
    let isManga: Bool
    @Binding var page: Int
    let tap: (CGFloat) -> Void
    @StateObject private var window = PageWindow()

    var body: some View {
        GeometryReader { bounds in
            TabView(selection: $page) {
                ForEach(pages.images.indices, id: \.self) { index in
                    ZStack {
                        if let error = window.errors[index] {
                            VStack { Text(error); Button("重新加载本页") { window.load(index, pages: pages, jm: jm) } }
                        } else {
                            Group {
                                if let image = window.images[index] {
                                    ZoomPage(image: image, tap: tap)
                                } else { ProgressView() }
                            }.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                                .simultaneousGesture(SpatialTapGesture().onEnded { event in
                                    if index == page && window.images[index] == nil { tap(event.location.x / max(1, bounds.size.width)) }
                                })
                        }
                    }
                    .environment(\.layoutDirection, .leftToRight)
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .environment(\.layoutDirection, isManga ? .rightToLeft : .leftToRight)
        }
        .onAppear { window.move(to: page, pages: pages, jm: jm) }
        .onChange(of: page) { target in window.move(to: target, pages: pages, jm: jm) }
        .onDisappear { window.clear() }
    }
}

private struct ComicCurlReader: View {
    let pages: ComicPageList
    let jm: Bool
    @Binding var page: Int
    let paperUIColor: UIColor
    let textUIColor: UIColor
    let hasNextChapter: Bool
    let onBoundary: (Int) -> Void
    let onCenterTap: () -> Void
    @StateObject private var window = PageWindow()

    var body: some View {
        CurlPageViewController(
            pageCount: pages.images.count,
            hasNextBoundary: hasNextChapter,
            nextBoundaryTitle: "下一话",
            currentPage: $page,
            paperUIColor: paperUIColor,
            textUIColor: textUIColor,
            renderKey: pages.images.first?.absoluteString ?? "\(pages.images.count)",
            pageBuilder: { idx in
                AnyView(ComicCurlPageContent(window: window, pages: pages, index: idx, jm: jm, textColor: Color(textUIColor)))
            },
            onBoundary: onBoundary,
            onCenterTap: onCenterTap
        )
        .onAppear { window.move(to: page, pages: pages, jm: jm) }
        .onChange(of: page) { target in window.move(to: target, pages: pages, jm: jm) }
        .onDisappear { window.clear() }
    }
}

private struct ComicCurlPageContent: View {
    @ObservedObject var window: PageWindow
    let pages: ComicPageList
    let index: Int
    let jm: Bool
    let textColor: Color

    var body: some View {
        ZStack {
            if let error = window.errors[index] {
                VStack(spacing: 10) {
                    Text(error).foregroundStyle(textColor)
                    Button("重新加载本页") { window.load(index, pages: pages, jm: jm) }
                        .buttonStyle(.borderedProminent)
                }
            } else if let image = window.images[index] {
                ZoomPage(image: image, tap: nil)
            } else {
                ProgressView("第 \(index + 1) 页 加载中…")
                    .tint(textColor)
                    .foregroundStyle(textColor)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ZoomPage: UIViewRepresentable {
    let image: UIImage
    let tap: ((CGFloat) -> Void)?
    @AppStorage("comic.reader.zoom") private var zoom = true
    init(image: UIImage, tap: ((CGFloat) -> Void)?) { self.image = image; self.tap = tap }
    final class Coordinator: NSObject {
        var tap: ((CGFloat) -> Void)?
        init(_ tap: ((CGFloat) -> Void)?) { self.tap = tap }
        @objc func tapped(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view as? UIScrollView else { return }
            tap?((gesture.location(in: view).x - view.bounds.minX) / max(1, view.bounds.width))
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(tap) }
    func makeUIView(context: Context) -> ComicZoomImage {
        let view = ComicZoomImage(); view.fillWidth = true
        if tap != nil {
            let single = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
            for case let double as UITapGestureRecognizer in view.gestureRecognizers ?? [] where double.numberOfTapsRequired == 2 { single.require(toFail: double) }
            view.addGestureRecognizer(single)
        }
        return view
    }
    func updateUIView(_ view: ComicZoomImage, context: Context) { context.coordinator.tap = tap; view.image = image; view.zoomEnabled = zoom }
}

@MainActor private final class PageWindow: ObservableObject {
    @Published private(set) var images: [Int: UIImage] = [:]
    @Published private(set) var errors: [Int: String] = [:]
    private var tasks: [Int: Task<Void, Never>] = [:]

    func move(to page: Int, pages: ComicPageList, jm: Bool) {
        let nearby = [page, page + 1, page + 2, page - 1].filter(pages.images.indices.contains)
        for index in Array(tasks.keys) where !nearby.contains(index) { tasks.removeValue(forKey: index)?.cancel() }
        images = images.filter { nearby.contains($0.key) }
        errors = errors.filter { nearby.contains($0.key) }
        for index in nearby where images[index] == nil && errors[index] == nil && tasks[index] == nil { load(index, pages: pages, jm: jm) }
    }

    func load(_ index: Int, pages: ComicPageList, jm: Bool) {
        errors[index] = nil
        tasks[index] = Task {
            do {
                let image = try await ComicArtwork.preparedPage(pages.images[index], referer: pages.referer, jm: jm)
                try Task.checkCancellation()
                images[index] = image
            } catch { if !Task.isCancelled { errors[index] = error.localizedDescription } }
            if !Task.isCancelled { tasks[index] = nil }
        }
    }

    func clear() {
        for task in tasks.values { task.cancel() }
        tasks.removeAll(); images.removeAll(); errors.removeAll()
    }
}

struct ComicBrowserView: View {
    let source: ComicSourceEntry
    @State private var reloadID = UUID()

    var body: some View {
        ComicWebView(url: source.base).id(reloadID)
        .navigationTitle(source.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    reloadID = UUID()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("重新加载")
            }
        }
    }
}

private struct ComicWebView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView()
        webView.allowsBackForwardNavigationGestures = true
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
