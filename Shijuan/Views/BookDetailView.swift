import SwiftUI

struct BookDetailView: View {
    @EnvironmentObject private var state: AppState
    let bookID: UUID
    @State private var isCaching = false
    @State private var cacheDone = 0
    @State private var cacheTotal = 0
    @State private var cacheError: String?
    @State private var isLoadingDetail = false
    @State private var detailError: String?
    @State private var expanded = false
    @State private var descending = false
    @State private var directory = false
    @State private var selectiveCache = false
    @State private var chapterFilter = ""
    @State private var selectedChapter = 0
    @State private var reading = false

    private var book: Book? { state.books.first(where: { $0.id == bookID }) }

    var body: some View {
        Group {
            if let book {
                let orderedChapters = descending ? Array(book.chapters.reversed()) : book.chapters
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        HStack(alignment: .top, spacing: 16) {
                            NovelCover(book: book).frame(width: 108)
                            VStack(alignment: .leading, spacing: 8) {
                                Text(book.title).font(.title3.bold())
                                Text("作者：\(Book.knownAuthor(book.author) ?? "书源未提供")").foregroundStyle(.secondary)
                                if !book.sourceName.isEmpty { Text(book.sourceName).font(.caption).foregroundStyle(Color.accentColor) }
                                let active = book.chapters.first { $0.id == book.currentChapterID }
                                if book.sourceName == SiteProxy.zlib.name, let url = book.sourceURL {
                                    Link("打开书籍页面", destination: state.proxy.canonical(url, site: .zlib)).buttonStyle(.borderedProminent)
                                } else { Button { if let chapter = active ?? book.chapters.first { read(chapter) } } label: {
                                    Label(active.map { "继续阅读 · " + $0.title } ?? (isLoadingDetail ? "加载中…" : "开始阅读"), systemImage: "book.fill").lineLimit(2)
                                }
                                .buttonStyle(.borderedProminent).disabled(book.chapters.isEmpty) }
                            }
                        }
                        if !book.intro.isEmpty {
                            Text(book.intro).lineLimit(expanded ? nil : 3).font(.subheadline).foregroundStyle(.secondary)
                            Button(expanded ? "收起" : "展开简介") { expanded.toggle() }.font(.caption)
                        }
                        HStack {
                            if !book.isImported && book.sourceURL != nil {
                                Button {
                                    var updated = book
                                    updated.isShelved = !book.onShelf
                                    state.updateBook(updated)
                                    if updated.onShelf && updated.chapters.isEmpty {
                                        Task { await loadDetail() }
                                    }
                                } label: {
                                    Label(book.onShelf ? "已在书架" : "加入书架", systemImage: book.onShelf ? "bookmark.fill" : "bookmark")
                                }
                            }
                            if book.sourceName != SiteProxy.zlib.name {
                                Button("目录") { directory = true }.disabled(book.chapters.isEmpty)
                                Button(descending ? "倒序" : "正序") { descending.toggle() }
                            }
                            if let url = FanqieCatalog.bookURL(for: book) {
                                Link("官网", destination: url)
                            }
                            Spacer(); if let last = book.chapters.last { Button("看最新") { read(last) } }
                        }.font(.subheadline)
                        if book.sourceURL != nil && !book.chapters.isEmpty {
                            cacheStatus(book)
                            if let cacheError { Text(cacheError).font(.footnote).foregroundStyle(.secondary) }
                        }
                        if book.sourceName != SiteProxy.zlib.name { Text("目录 · \(book.chapters.count) 章").font(.headline) }
                        if isLoadingDetail { ProgressView("正在加载目录…") }
                        else if book.chapters.isEmpty, book.sourceURL != nil, book.sourceName != SiteProxy.zlib.name {
                            Text(detailError ?? "书源没有返回章节").font(.subheadline).foregroundStyle(.secondary)
                            Button("重新加载目录") { Task { await loadDetail() } }
                        } else if let detailError {
                            Text(detailError).font(.subheadline).foregroundStyle(.secondary)
                        }
                        let previewList = Array(orderedChapters.prefix(12))
                        ForEach(previewList.indices, id: \.self) { idx in
                            let chapter = previewList[idx]
                            let prevVol = idx > 0 ? previewList[idx - 1].volume : nil
                            if let vol = chapter.volume, !vol.isEmpty, vol != prevVol {
                                Text(vol)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.accentColor)
                                    .padding(.top, idx == 0 ? 0 : 4)
                            }
                            chapterRow(chapter, current: book.currentChapterID)
                        }
                        if book.chapters.count > 12 { Button("查看全部 \(book.chapters.count) 章") { directory = true } }
                    }.padding(16)
                }
                .sheet(isPresented: $directory) {
                    NavigationStack {
                        let filtered = orderedChapters.filter { chapterFilter.isEmpty || $0.title.localizedCaseInsensitiveContains(chapterFilter) || ($0.volume?.localizedCaseInsensitiveContains(chapterFilter) ?? false) }
                        List {
                            ForEach(filtered.indices, id: \.self) { idx in
                                let chapter = filtered[idx]
                                let prevVol = idx > 0 ? filtered[idx - 1].volume : nil
                                if let vol = chapter.volume, !vol.isEmpty, vol != prevVol {
                                    Text(vol)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Color.accentColor)
                                }
                                chapterRow(chapter, current: book.currentChapterID)
                            }
                        }
                        .searchable(text: $chapterFilter, prompt: "搜索章节或卷名").navigationTitle("目录").navigationBarTitleDisplayMode(.inline)
                        .toolbar { Button("完成") { directory = false } }
                    }
                }
                .sheet(isPresented: $selectiveCache) {
                    NovelChapterCacheSheet(book: book) { targetIDs, removeIDs in
                        if !removeIDs.isEmpty {
                            state.removeCachedChapters(bookID: book.id, chapterIDs: removeIDs)
                        }
                        if !targetIDs.isEmpty {
                            runCacheTask {
                                await state.cacheChapters(bookID: book.id, chapterIDs: targetIDs) { done, total in
                                    cacheDone = done
                                    cacheTotal = total
                                }
                            }
                        }
                    }
                }
                .navigationDestination(isPresented: $reading) { ReaderView(bookID: book.id, chapterID: selectedChapter) }
                .navigationTitle("详情")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if !book.isImported && book.sourceURL != nil && !book.chapters.isEmpty && book.sourceName != SiteProxy.zlib.name {
                        ToolbarItem(placement: .navigationBarTrailing) {
                            Button("刷新目录") { Task { await loadDetail(force: true) } }.disabled(isLoadingDetail)
                        }
                    }
                }
                .task(id: book.id) {
                    if book.sourceName != SiteProxy.zlib.name && book.sourceURL != nil && (book.chapters.isEmpty || book.title == "未命名") { await loadDetail() }
                }
            } else {
                Text("书籍不存在").foregroundStyle(.secondary)
            }
        }
    }

    private func loadDetail(force: Bool = false) async {
        guard !isLoadingDetail else { return }
        isLoadingDetail = true; detailError = nil
        defer { isLoadingDetail = false }
        do { try await state.loadDetailForBook(bookID: bookID, forceRefresh: force) }
        catch { if !Task.isCancelled { detailError = error.localizedDescription } }
    }

    private func chapterRow(_ chapter: Chapter, current: Int?) -> some View {
        Button { read(chapter) } label: {
            HStack(spacing: 8) {
                Text(chapter.title).lineLimit(1)
                Spacer()
                if chapter.id == current {
                    Text("上次读到")
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                }
                if chapter.isCached {
                    Text("已缓存")
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.green.opacity(0.16), in: Capsule())
                        .foregroundStyle(.green)
                } else if chapter.isLocked == true {
                    Image(systemName: "lock").accessibilityLabel("未开放正文")
                }
            }.padding(.vertical, 4).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func cacheStatus(_ book: Book) -> some View {
        let cached = book.chapters.filter(\.isCached).count
        let locked = book.chapters.filter { $0.isLocked == true && !$0.isCached }.count
        return HStack {
            Image(systemName: "arrow.down.circle")
            VStack(alignment: .leading, spacing: 2) {
                if isCaching && cacheTotal > 0 {
                    Text("正在缓存 · \(cacheDone) / \(cacheTotal) 章")
                } else {
                    Text("已缓存 \(cached) / \(max(0, book.chapters.count - locked)) 章")
                }
                if locked > 0 { Text("\(locked) 章未开放正文").font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            if isCaching {
                Button("暂停") { state.pauseCaching() }
            } else if state.isCachingPaused {
                Button("恢复") {
                    cacheError = nil
                    state.resumeCaching()
                }
            } else {
                Menu("缓存") {
                    if book.chapters.contains(where: \.needsCache) {
                        Button("全卷下载") { cacheRemaining() }
                    }
                    Button("分卷下载 / 管理") { selectiveCache = true }
                    Button("更新下载") { updateAndCache() }
                }
            }
        }.font(.subheadline).padding(12).background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
    }

    private func read(_ chapter: Chapter) {
        selectedChapter = chapter.id; directory = false; reading = true
    }

    private func runCacheTask(_ work: @escaping @MainActor () async -> String?) {
        guard !isCaching else { return }
        isCaching = true
        cacheDone = 0
        cacheTotal = 0
        cacheError = nil
        Task {
            let failure = await work()
            if let current = book, FanqieCatalog.bookURL(for: current) != nil {
                cacheError = failure
            } else if let failure, cacheError == nil {
                cacheError = failure
            }
            isCaching = false
        }
    }

    private func cacheRemaining() {
        guard let current = book else { return }
        let targetIDs = Set(current.chapters.filter(\.needsCache).map(\.id))
        runCacheTask {
            await state.cacheChapters(bookID: current.id, chapterIDs: targetIDs) { done, total in
                cacheDone = done
                cacheTotal = total
            }
        }
    }

    private func updateAndCache() {
        guard let current = book else { return }
        runCacheTask {
            await state.updateAndCacheBook(bookID: current.id) { done, total in
                cacheDone = done
                cacheTotal = total
            }
        }
    }
}

private struct NovelChapterCacheSheet: View {
    let book: Book
    let onApply: (_ downloadIDs: Set<Int>, _ removeIDs: Set<Int>) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<Int>
    @State private var filter = ""

    private let originallyCached: Set<Int>

    init(book: Book, onApply: @escaping (_ downloadIDs: Set<Int>, _ removeIDs: Set<Int>) -> Void) {
        self.book = book
        self.onApply = onApply
        let cachedSet = Set(book.chapters.filter(\.isCached).map(\.id))
        self.originallyCached = cachedSet
        _selected = State(initialValue: cachedSet)
    }

    private var readableIDs: Set<Int> {
        Set(book.chapters.filter { $0.url != nil && $0.isLocked != true }.map(\.id))
    }

    private var filteredChapters: [Chapter] {
        if filter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return book.chapters }
        return book.chapters.filter {
            $0.title.localizedCaseInsensitiveContains(filter)
                || ($0.volume?.localizedCaseInsensitiveContains(filter) ?? false)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(filteredChapters) { chapter in
                    let isReadable = chapter.url != nil && chapter.isLocked != true
                    let isChecked = selected.contains(chapter.id)
                    Button {
                        guard isReadable else { return }
                        if isChecked { selected.remove(chapter.id) }
                        else { selected.insert(chapter.id) }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(isReadable ? (isChecked ? Color.accentColor : .secondary) : .quaternary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(chapter.title).foregroundStyle(isReadable ? .primary : .secondary)
                                if let vol = chapter.volume, !vol.isEmpty {
                                    Text(vol).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if originallyCached.contains(chapter.id) {
                                Text("已缓存").font(.caption2).foregroundStyle(.green)
                            }
                        }
                    }
                    .disabled(!isReadable)
                }
            }
            .searchable(text: $filter, prompt: "筛选章节或分卷")
            .navigationTitle("分卷缓存 (\(selected.count)/\(book.chapters.count))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("全选可读") { selected = readableIDs }
                    Button("反选") {
                        selected = readableIDs.subtracting(selected)
                    }
                    Spacer()
                    Button("清空已选") { selected.removeAll() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("应用") {
                        let toDownload = selected.subtracting(originallyCached)
                        let toRemove = originallyCached.subtracting(selected)
                        dismiss()
                        onApply(toDownload, toRemove)
                    }
                }
            }
        }
    }
}
