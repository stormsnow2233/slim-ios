import SwiftUI
import UIKit

struct ReaderView: View {
    let bookID: UUID
    @State private var chapterID: Int
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var novelBackground: NovelBackground
    @AppStorage("reader.fontSize") private var fontSize: Double = 19
    @AppStorage("reader.lineHeight") private var lineHeight: Double = 1.75
    private var lineSpacing: Double { max(0, fontSize * lineHeight - UIFont.systemFont(ofSize: fontSize).lineHeight) }
    @AppStorage("reader.theme") private var readerTheme = 0
    @AppStorage("reader.showProgress") private var showProgress = false
    @AppStorage("reader.pageMode") private var pageModeRaw = PageTurnMode.slide.rawValue
    @AppStorage("eink.enabled") private var einkEnabled = false
    @AppStorage("eink.panel") private var einkPanel = "oled"
    @AppStorage("eink.lcdDark") private var einkLcdDark = false

    @StateObject private var speech = NovelSpeechPlayer()
    @State private var showSettings = false
    @State private var controls = true
    @State private var showDirectory = false
    @State private var loadedChapterID: Int?
    @State private var retry = 0
    @State private var bodyText = ""
    @State private var chapterError: Error?
    @State private var pageIndex = 0
    @State private var pageCount = 0
    @State private var previewImageURL: URL?
    @State private var didRegisterReader = false

    init(bookID: UUID, chapterID: Int) {
        self.bookID = bookID
        _chapterID = State(initialValue: chapterID)
    }

    private var pageMode: PageTurnMode {
        PageTurnMode(rawValue: pageModeRaw) ?? .slide
    }

    private var einkConfig: EinkConfig {
        EinkConfig(enabled: einkEnabled, panel: einkPanel, lcdDark: einkLcdDark)
    }

    private var readerBackground: Color {
        if einkConfig.enabled { return einkConfig.backgroundColor }
        switch readerTheme {
        case 1: return Color(red: 0.96, green: 0.91, blue: 0.78)
        case 2: return .black
        default: return Color(uiColor: .systemBackground)
        }
    }

    private var readerUIBackground: UIColor {
        if einkConfig.enabled { return einkConfig.uiBackgroundColor }
        switch readerTheme {
        case 1: return UIColor(red: 0.96, green: 0.91, blue: 0.78, alpha: 1)
        case 2: return .black
        default: return .systemBackground
        }
    }

    private var readerForeground: Color {
        if einkConfig.enabled { return einkConfig.foregroundColor }
        switch readerTheme {
        case 1: return .black
        case 2: return .white
        default: return Color(uiColor: .label)
        }
    }

    private var readerUIForeground: UIColor {
        if einkConfig.enabled { return einkConfig.uiForegroundColor }
        switch readerTheme {
        case 1: return .black
        case 2: return .white
        default: return .label
        }
    }

    private var background: some View {
        readerBackground.overlay {
            if !einkConfig.enabled, let image = novelBackground.image {
                GeometryReader { bounds in
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: bounds.size.width, height: bounds.size.height)
                        .clipped().opacity(0.34)
                }
            }
        }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }

    private var book: Book? { state.books.first(where: { $0.id == bookID }) }
    private var chapter: Chapter? { book?.chapters.first(where: { $0.id == chapterID }) }
    private var loading: Bool { loadedChapterID != chapterID }
    private var hasNextChapter: Bool {
        guard let book, let index = book.chapters.firstIndex(where: { $0.id == chapterID }) else { return false }
        return index + 1 < book.chapters.count
    }
    private var position: NovelPagePosition { NovelPagePosition(bookID: bookID, chapterID: chapterID) }

    var body: some View {
        GeometryReader { bounds in
            if pageMode.isPaged && !loading && !bodyText.isEmpty {
                NovelPageView(
                    position: position,
                    chapterTitle: chapter?.title ?? "",
                    bodyText: bodyText,
                    size: bounds.size,
                    font: fontSize,
                    spacing: lineSpacing,
                    color: readerForeground,
                    paperUIColor: readerUIBackground,
                    textUIColor: readerUIForeground,
                    mode: (pageMode == .curl && einkEnabled) ? .slide : pageMode,
                    einkEnabled: einkEnabled,
                    hasNextChapter: hasNextChapter,
                    page: $pageIndex,
                    pageCount: $pageCount,
                    toggle: { controls.toggle() },
                    boundary: switchChapter,
                    onPreviewImage: { previewImageURL = $0 }
                ).id(chapterID)
            } else if loading {
                ProgressView("正在加载正文…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding()
            } else if bodyText.isEmpty {
                ScrollView {
                    VStack(spacing: 14) {
                        Text(chapterError?.localizedDescription ?? "本章暂无正文。")
                            .foregroundStyle(readerForeground)
                        if let url = chapter?.url {
                            if (chapterError as? RuleEngineError) == .qqReadingSubscriptionRequired {
                                Link("前往 QQ 阅读", destination: url).buttonStyle(.borderedProminent)
                            } else if let failure = chapterError as? FanqieCatalog.Failure, failure.opensWebsite {
                                Link("前往番茄小说", destination: url).buttonStyle(.borderedProminent)
                            } else {
                                Button("重新加载正文") { retry += 1 }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding()
                }
            } else {
                NovelScrollReader(
                    chapterID: chapterID,
                    chapterTitle: chapter?.title ?? "",
                    bodyText: bodyText,
                    fontSize: fontSize,
                    lineSpacing: lineSpacing,
                    foreground: readerForeground,
                    position: position,
                    viewportHeight: bounds.size.height,
                    onCenterTap: { controls.toggle() },
                    onPreviewImage: { previewImageURL = $0 }
                ).id(chapterID)
            }
        }
        .background { background }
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
            speech.stop()
        }
        .task(id: "\(bookID.uuidString)-\(chapterID)-\(retry)") {
            guard !Task.isCancelled else { return }
            let requested = chapterID
            loadedChapterID = nil
            chapterError = nil
            pageIndex = 0
            pageCount = 0
            var content = state.chapterContent(bookID: bookID, chapterID: requested)
            if content.isEmpty, chapter?.url != nil {
                do {
                    try await state.loadChapterWithCloudflareRetry(bookID: bookID, chapterID: requested)
                } catch {
                    guard !Task.isCancelled, requested == chapterID else { return }
                    chapterError = error
                }
                guard !Task.isCancelled, requested == chapterID else { return }
                content = state.chapterContent(bookID: bookID, chapterID: requested)
            }
            bodyText = content
            loadedChapterID = requested
            if !bodyText.isEmpty {
                updateProgress()
                if speech.isPlaying {
                    speech.start(text: (chapter?.title ?? "") + "\n" + bodyText) {
                        if hasNextChapter { switchChapter(1) }
                    }
                }
            }
        }
        .navigationTitle(book?.title ?? "阅读").navigationBarTitleDisplayMode(.inline)
        .toolbar(controls ? .visible : .hidden, for: .navigationBar)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if speech.isPlaying {
                    HStack(spacing: 12) {
                        Button {
                            speech.togglePause()
                        } label: {
                            Image(systemName: speech.isPaused ? "play.fill" : "pause.fill")
                        }
                        Text("听书中 \(speech.progressText)")
                            .font(.caption.monospacedDigit())
                        Spacer()
                        Button(String(format: "%.2gx", speech.rateMultiplier)) {
                            speech.cycleRate()
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        Button {
                            speech.stop()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
                }
                if controls, let book, let index = book.chapters.firstIndex(where: { $0.id == chapterID }) {
                    VStack(spacing: 10) {
                        if pageMode.isPaged && pageCount > 1 {
                            StepHapticSlider(
                                currentPage: pageIndex,
                                totalPages: pageCount,
                                einkEnabled: einkEnabled,
                                onJump: { target in
                                    pageIndex = target
                                }
                            )
                        } else if showProgress {
                            Text("\(index + 1) / \(book.chapters.count)").font(.caption)
                        }
                        HStack {
                            Button("上一章") { switchChapter(-1) }.disabled(index == 0)
                            Spacer(); Button("目录") { showDirectory = true }
                            Spacer(); Button(speech.isPlaying ? "停止" : "听书") {
                                if speech.isPlaying {
                                    speech.stop()
                                } else if !bodyText.isEmpty {
                                    speech.start(text: (chapter?.title ?? "") + "\n" + bodyText) {
                                        if hasNextChapter { switchChapter(1) }
                                    }
                                }
                            }
                            Spacer(); Button("设置") { showSettings = true }
                            Spacer(); Button("下一章") { switchChapter(1) }.disabled(index + 1 >= book.chapters.count)
                        }
                    }
                }
            }
            .padding()
            .background {
                if controls || speech.isPlaying {
                    Color(uiColor: .systemBackground).opacity(einkEnabled ? 1 : 0.94).ignoresSafeArea()
                }
            }
        }
        .sheet(isPresented: $showDirectory) {
            NavigationStack {
                ScrollViewReader { proxy in
                    List(book?.chapters ?? []) { entry in
                        Button { chapterID = entry.id; showDirectory = false } label: {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    if let vol = entry.volume, !vol.isEmpty {
                                        Text(vol).font(.caption2).foregroundStyle(.secondary)
                                    }
                                    Text(entry.title).foregroundStyle(.primary)
                                }
                                Spacer()
                                if entry.id == chapterID { Text("上次读到").font(.caption).foregroundStyle(Color.accentColor) }
                                if entry.isCached {
                                    Text("已缓存")
                                        .font(.caption2)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.green.opacity(0.15), in: Capsule())
                                        .foregroundStyle(.green)
                                } else if entry.isLocked == true {
                                    Image(systemName: "lock").accessibilityLabel("未开放正文")
                                }
                            }
                        }.id(entry.id)
                    }.onAppear { proxy.scrollTo(chapterID, anchor: .center) }
                }.navigationTitle("目录").navigationBarTitleDisplayMode(.inline).toolbar { Button("完成") { showDirectory = false } }
            }
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                Form { NovelPreferences() }.navigationTitle("阅读设置")
                    .toolbar { Button("完成") { showSettings = false } }
            }
        }
        .fullScreenCover(item: Binding(
            get: { previewImageURL.map { IdentifiableURL(url: $0) } },
            set: { previewImageURL = $0?.url }
        )) { item in
            IllustrationPreviewView(url: item.url)
        }
    }

    private func switchChapter(_ delta: Int) {
        guard let book, let current = book.chapters.firstIndex(where: { $0.id == chapterID }),
              book.chapters.indices.contains(current + delta) else { controls = true; return }
        chapterID = book.chapters[current + delta].id
    }

    private func updateProgress() {
        guard let book, let index = book.chapters.firstIndex(where: { $0.id == chapterID }), !book.chapters.isEmpty else { return }
        var updated = book
        updated.progress = Double(index + 1) / Double(book.chapters.count)
        updated.currentChapterID = chapterID
        updated.lastReadAt = Date()
        state.updateBook(updated)
    }
}

private struct IdentifiableURL: Identifiable {
    let url: URL
    var id: URL { url }
}

private struct ScrollBlock: Identifiable {
    let id: Int
    enum Kind {
        case title(String)
        case text(String)
        case image(URL)
    }
    let kind: Kind
}

private struct ScrollTopOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct ScrollContentHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 1
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct NovelScrollReader: View {
    let chapterID: Int
    let chapterTitle: String
    let bodyText: String
    let fontSize: Double
    let lineSpacing: Double
    let foreground: Color
    let position: NovelPagePosition
    let viewportHeight: CGFloat
    let onCenterTap: () -> Void
    let onPreviewImage: (URL) -> Void

    @State private var contentHeight: CGFloat = 1
    @State private var canSaveRatio = false

    private var blocks: [ScrollBlock] {
        var out: [ScrollBlock] = []
        if !chapterTitle.isEmpty {
            out.append(ScrollBlock(id: out.count, kind: .title(chapterTitle)))
        }
        for seg in NovelText.segments(from: bodyText) {
            switch seg {
            case let .text(str):
                for line in str.components(separatedBy: .newlines) {
                    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        out.append(ScrollBlock(id: out.count, kind: .text(trimmed)))
                    }
                }
            case let .image(url):
                out.append(ScrollBlock(id: out.count, kind: .image(url)))
            }
        }
        return out
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    Color.clear
                        .frame(height: 0)
                        .background(GeometryReader { g in
                            Color.clear.preference(key: ScrollTopOffsetKey.self, value: g.frame(in: .named("novelScrollSpace")).minY)
                        })
                    ForEach(blocks) { block in
                        Group {
                            switch block.kind {
                            case let .title(t):
                                Text(t).font(.title2.bold())
                            case let .text(line):
                                Text(line)
                                    .font(.system(size: fontSize))
                                    .lineSpacing(lineSpacing)
                                    .textSelection(.enabled)
                            case let .image(url):
                                NovelIllustrationView(
                                    url: url,
                                    foreground: foreground,
                                    showExplicitPreviewButton: false,
                                    onPreview: { onPreviewImage(url) }
                                )
                                .frame(minHeight: 220, maxHeight: 460)
                            }
                        }
                        .id(block.id)
                    }
                }
                .foregroundStyle(foreground)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
                .background(GeometryReader { g in
                    Color.clear.preference(key: ScrollContentHeightKey.self, value: g.size.height)
                })
            }
            .coordinateSpace(name: "novelScrollSpace")
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .onTapGesture {
                onCenterTap()
            }
            .onPreferenceChange(ScrollContentHeightKey.self) { h in
                contentHeight = max(1, h)
            }
            .onPreferenceChange(ScrollTopOffsetKey.self) { minY in
                guard canSaveRatio else { return }
                let scrollable = max(1, contentHeight - viewportHeight)
                let ratio = Double(min(max(0, -minY), scrollable)) / Double(scrollable)
                position.saveScrollRatio(ratio)
            }
            .task(id: "\(chapterID)-\(bodyText.count)") {
                canSaveRatio = false
                let items = blocks
                if !items.isEmpty, let saved = position.savedRatio(), saved > 0.01 {
                    let targetID = min(max(0, Int((saved * Double(items.count - 1)).rounded())), items.count - 1)
                    try? await Task.sleep(nanoseconds: 80_000_000)
                    if !Task.isCancelled {
                        proxy.scrollTo(targetID, anchor: .top)
                    }
                }
                try? await Task.sleep(nanoseconds: 250_000_000)
                if !Task.isCancelled {
                    canSaveRatio = true
                }
            }
        }
    }
}

private enum NovelPageSlice: Sendable {
    case text(range: NSRange, text: String)
    case image(range: NSRange, url: URL)
}

private struct NovelPageView: View {
    let position: NovelPagePosition
    let chapterTitle: String
    let bodyText: String
    let size: CGSize
    let font: Double
    let spacing: Double
    let color: Color
    let paperUIColor: UIColor
    let textUIColor: UIColor
    let mode: PageTurnMode
    let einkEnabled: Bool
    let hasNextChapter: Bool
    @Binding var page: Int
    @Binding var pageCount: Int
    let toggle: () -> Void
    let boundary: (Int) -> Void
    let onPreviewImage: (URL) -> Void

    @State private var pages: [NovelPageSlice] = []
    @State private var anchor: Int?
    private static let nextChapterTag = -1

    private struct Layout: Equatable, Sendable {
        let size: CGSize
        let font: Double
        let spacing: Double
        let chapterTitle: String
        let bodyText: String

        nonisolated func paginate() -> (slices: [NovelPageSlice], totalLength: Int) {
            let available = CGSize(width: size.width - 44, height: size.height - 24)
            guard !Task.isCancelled, available.width > 0, available.height > font * 2 else { return ([], 0) }
            let segments = NovelText.segments(from: bodyText)
            var slices: [NovelPageSlice] = []
            var cursor = 0
            var titleInserted = false

            if segments.isEmpty && !chapterTitle.isEmpty {
                let ns = chapterTitle as NSString
                slices.append(.text(range: NSRange(location: 0, length: ns.length), text: chapterTitle))
                return (slices, max(1, ns.length))
            }

            for seg in segments {
                if Task.isCancelled { return ([], 0) }
                switch seg {
                case let .text(chunk):
                    let textToPaginate: String
                    if !titleInserted && !chapterTitle.isEmpty {
                        textToPaginate = chapterTitle + "\n\n" + chunk
                        titleInserted = true
                    } else {
                        textToPaginate = chunk
                    }
                    let storage = NSTextStorage(attributedString: PageText.attributed(textToPaginate, font, spacing))
                    let layout = NSLayoutManager()
                    storage.addLayoutManager(layout)
                    let source = textToPaginate as NSString
                    var end = 0
                    while end < storage.length, !Task.isCancelled {
                        let box = NSTextContainer(size: available)
                        box.lineFragmentPadding = 0
                        layout.addTextContainer(box)
                        let range = layout.characterRange(forGlyphRange: layout.glyphRange(for: box), actualGlyphRange: nil)
                        guard NSMaxRange(range) > end else { break }
                        let pageStr = source.substring(with: range)
                        let globalRange = NSRange(location: cursor + range.location, length: range.length)
                        slices.append(.text(range: globalRange, text: pageStr))
                        end = NSMaxRange(range)
                    }
                    cursor += source.length
                case let .image(url):
                    if !titleInserted && !chapterTitle.isEmpty {
                        titleInserted = true
                        let nsTitle = chapterTitle as NSString
                        slices.append(.text(range: NSRange(location: cursor, length: max(1, nsTitle.length)), text: chapterTitle))
                        cursor += max(1, nsTitle.length)
                    }
                    slices.append(.image(range: NSRange(location: cursor, length: 1), url: url))
                    cursor += 1
                }
            }
            return (slices, max(1, cursor))
        }
    }

    private func sliceRange(_ slice: NovelPageSlice) -> NSRange {
        switch slice {
        case let .text(range, _): return range
        case let .image(range, _): return range
        }
    }

    var body: some View {
        let layout = Layout(size: size, font: font, spacing: spacing, chapterTitle: chapterTitle, bodyText: bodyText)
        let isManga = mode == .manga
        Group {
            if mode == .curl {
                CurlPageViewController(
                    pageCount: pages.count,
                    hasNextBoundary: hasNextChapter,
                    nextBoundaryTitle: "下一章",
                    currentPage: Binding(get: { page }, set: { selectPage($0, totalLength: layoutTotalLength()) }),
                    paperUIColor: paperUIColor,
                    textUIColor: textUIColor,
                    renderKey: "\(pages.count)-\(Int(size.width))x\(Int(size.height))-\(font)-\(spacing)-\(chapterTitle)-\(bodyText.count)",
                    pageBuilder: { i in
                        if pages.indices.contains(i) {
                            return AnyView(sliceView(pages[i], isCurl: true))
                        }
                        return AnyView(Color.clear)
                    },
                    onBoundary: { delta in boundary(delta) },
                    onCenterTap: toggle
                )
            } else {
                TabView(selection: Binding(get: { page }, set: { selectPage($0, totalLength: layoutTotalLength()) })) {
                    ForEach(pages.indices, id: \.self) { i in
                        sliceView(pages[i], isCurl: false)
                            .environment(\.layoutDirection, .leftToRight)
                            .contentShape(Rectangle())
                            .simultaneousGesture(SpatialTapGesture().onEnded { event in
                                let rawX = event.location.x / max(1, size.width)
                                let x = isManga ? (1.0 - rawX) : rawX
                                if x >= 0.28 && x <= 0.72 { toggle(); return }
                                let delta = x < 0.28 ? -1 : 1
                                let target = page + delta
                                if pages.indices.contains(target) {
                                    selectPage(target, totalLength: layoutTotalLength())
                                } else {
                                    boundary(delta)
                                }
                            })
                            .tag(i)
                    }
                    // A real trailing page lets the native pager finish the swipe before changing chapters.
                    if hasNextChapter && !pages.isEmpty {
                        Text("下一章").foregroundStyle(color.opacity(0.65))
                            .environment(\.layoutDirection, .leftToRight)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .tag(Self.nextChapterTag)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .environment(\.layoutDirection, isManga ? .rightToLeft : .leftToRight)
            }
        }
        .overlay {
            if pages.isEmpty { ProgressView("正在排版…").foregroundStyle(color) }
        }
        .onChange(of: page) { target in
            guard pages.indices.contains(target) else { return }
            let offset = sliceRange(pages[target]).location
            anchor = offset
            position.save(page: target, offset: offset, totalLength: layoutTotalLength())
        }
        .task(id: layout) {
            guard !Task.isCancelled else { return }
            let work = Task.detached(priority: .userInitiated) { layout.paginate() }
            let outcome = await withTaskCancellationHandler {
                await work.value
            } onCancel: {
                work.cancel()
            }
            let chunks = outcome.slices
            guard !Task.isCancelled,
                  let restored = position.resolve(in: chunks.map(sliceRange), keeping: anchor) else { return }
            pages = chunks
            pageCount = chunks.count
            page = restored.page
            anchor = restored.offset
            position.save(page: restored.page, offset: restored.offset, totalLength: outcome.totalLength)
        }
    }

    @ViewBuilder
    private func sliceView(_ slice: NovelPageSlice, isCurl: Bool) -> some View {
        switch slice {
        case let .text(_, content):
            PageText(text: content, font: font, spacing: spacing, color: color)
                .equatable()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
        case let .image(_, url):
            NovelIllustrationView(
                url: url,
                foreground: color,
                showExplicitPreviewButton: isCurl,
                onPreview: { onPreviewImage(url) }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
        }
    }

    private func layoutTotalLength() -> Int {
        guard let last = pages.last else { return 1 }
        return max(1, NSMaxRange(sliceRange(last)))
    }

    private func selectPage(_ index: Int, totalLength: Int) {
        guard pages.indices.contains(page), index != page else { return }
        if index == Self.nextChapterTag, hasNextChapter, page == pages.count - 1 {
            page = index
            boundary(1)
            return
        }
        guard pages.indices.contains(index) else { return }
        page = index
        let offset = sliceRange(pages[index]).location
        anchor = offset
        position.save(page: index, offset: offset, totalLength: totalLength)
    }
}

private struct NovelIllustrationView: View {
    let url: URL
    let foreground: Color
    let showExplicitPreviewButton: Bool
    let onPreview: () -> Void

    @State private var image: UIImage?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onTapGesture {
                        if !showExplicitPreviewButton {
                            onPreview()
                        }
                    }
                if showExplicitPreviewButton {
                    Button {
                        onPreview()
                    } label: {
                        Label("查看大图", systemImage: "arrow.up.left.and.arrow.down.right")
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(.ultraThinMaterial, in: Capsule())
                    }
                    .padding(10)
                }
            } else if failed {
                VStack(spacing: 10) {
                    Image(systemName: "photo")
                        .font(.largeTitle)
                        .foregroundStyle(foreground.opacity(0.5))
                    Text("插图加载失败")
                        .font(.caption)
                        .foregroundStyle(foreground.opacity(0.7))
                    Button("点击重试") {
                        attempt += 1
                    }
                    .buttonStyle(.bordered)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView("插图加载中…")
                    .foregroundStyle(foreground)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: "\(url.absoluteString)-\(attempt)") {
            failed = false
            if let cached = CoverDiskCache.loadImage(for: url) {
                image = cached
                return
            }
            let loaded = await CoverDiskCache.fetchAndCache(url: url, referer: NovelText.imageReferer(for: url))
            guard !Task.isCancelled else { return }
            if let loaded {
                image = loaded
            } else {
                failed = true
            }
        }
    }
}

private struct IllustrationPreviewView: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let image {
                ZoomableIllustrationImage(image: image)
                    .ignoresSafeArea()
            } else if failed {
                VStack(spacing: 12) {
                    Text("图片加载失败").foregroundStyle(.white)
                    Button("重试") { attempt += 1 }.buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView("加载原图…")
                    .tint(.white)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.white, .black.opacity(0.6))
                    .padding(18)
            }
        }
        .task(id: "\(url.absoluteString)-\(attempt)") {
            failed = false
            if let cached = CoverDiskCache.loadImage(for: url) {
                image = cached
                return
            }
            let loaded = await CoverDiskCache.fetchAndCache(url: url, referer: NovelText.imageReferer(for: url))
            guard !Task.isCancelled else { return }
            if let loaded { image = loaded } else { failed = true }
        }
    }
}

private struct ZoomableIllustrationImage: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> ComicZoomImage {
        let view = ComicZoomImage()
        view.backgroundColor = .black
        view.zoomEnabled = true
        view.image = image
        return view
    }

    func updateUIView(_ view: ComicZoomImage, context: Context) {
        view.image = image
        view.zoomEnabled = true
    }
}

private struct PageText: UIViewRepresentable, Equatable {
    let text: String; let font: Double; let spacing: Double; let color: Color
    nonisolated static func attributed(_ text: String, _ font: Double, _ spacing: Double, color: UIColor? = nil) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = spacing
        var attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: font), .paragraphStyle: style]
        if let color { attributes[.foregroundColor] = color }
        return NSAttributedString(string: text, attributes: attributes)
    }
    func makeUIView(context: Context) -> UITextView {
        let view = UITextView(usingTextLayoutManager: false)
        view.isEditable = false
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.textContainer.maximumNumberOfLines = 0
        view.textContainer.lineBreakMode = .byWordWrapping
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return view
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let width = max(1, proposal.width ?? UIScreen.main.bounds.width - 44)
        if let height = proposal.height { return CGSize(width: width, height: height) }
        let fitted = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: fitted.height)
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let content = Self.attributed(text, font, spacing, color: UIColor(color))
        if view.attributedText != content { view.attributedText = content }
    }
}
