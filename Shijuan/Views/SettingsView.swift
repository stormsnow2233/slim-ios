import SwiftUI
import PhotosUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject private var state: AppState
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
    private let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"
    @AppStorage("comic.jm.enabled") private var special = false
    @AppStorage("comic.reader.mode") private var comicModeRaw = PageTurnMode.scroll.rawValue
    @AppStorage("comic.reader.zoom") private var zoom = true
    @State private var taps = 0
    @State private var lastTap = Date.distantPast
    @State private var clearHistory = false
    @State private var historyCleared = false

    var body: some View {
        Form {
            Section("书源与内容") {
                NavigationLink("书源管理") { SourceManagementView() }
                if special { Toggle("JM源", isOn: $special) }
            }
            Section("小说阅读偏好") { NovelPreferences() }
            Section("漫画阅读偏好") {
                Picker("翻页方式", selection: $comicModeRaw) {
                    ForEach(PageTurnMode.allCases) { item in
                        Text(item.title).tag(item.rawValue)
                    }
                }
                Toggle("手势缩放", isOn: $zoom)
            }
            Section("实验性功能") {
                NavigationLink("实验性功能（电子书模式 · 开发者日志）") {
                    ExperimentalSettingsView()
                }
            }
            Section("网络与存储") {
                NavigationLink("网络设置") { NetworkSettings(config: state.proxy) }
                NavigationLink("缓存管理") { CacheSettings() }
                Button(historyCleared ? "搜索历史已清空" : "清空搜索历史") { clearHistory = true }
            }
            Section("关于") {
                Button(action: countTap) { LabeledContent("拾卷 Shijuan", value: "v\(version) (\(build))") }
                if taps >= 5 { Text("再点 \(10 - taps) 次开启漫画入口").font(.caption) }
                Link("在 GitHub 查看 iOS 构建", destination: URL(string: "https://github.com/stormsnow2233/slim-ios/actions/workflows/ios-build.yml")!)
                Text("更新时，请下载新版 IPA，再用原来的签名工具覆盖安装。").font(.footnote).foregroundStyle(.secondary)
                Link("查看 GitHub 开源仓库", destination: URL(string: "https://github.com/stormsnow2233/slim-ios")!)
                NavigationLink("关于") { AboutView(version: version) }
            }
        }
        .onChange(of: comicModeRaw) { raw in
            UserDefaults.standard.set(raw == PageTurnMode.scroll.rawValue, forKey: "comic.reader.vertical")
        }
        .confirmationDialog("清空小说和漫画的搜索词？", isPresented: $clearHistory) {
            Button("清空搜索历史", role: .destructive) {
                for key in ["novel.search.history", "comic.search.history", "comic.special.search.history"] { UserDefaults.standard.removeObject(forKey: key) }
                historyCleared = true
            }
        } message: { Text("书架和阅读进度会保留。") }
    }

    private func countTap() {
        guard !special else { return }
        let now = Date(); taps = now.timeIntervalSince(lastTap) < 1.8 ? taps + 1 : 1; lastTap = now
        if taps == 10 { special = true; taps = 0 }
    }
}

private struct AboutView: View {
    let version: String
    private let maintainers: [(name: String, role: String, url: String)] = [
        ("stormsnow2233", "仓库发起者与核心维护", "https://github.com/stormsnow2233"),
        ("StarWhiteIsBusy", "核心贡献者", "https://github.com/StarWhiteIsBusy"),
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color.accentColor.opacity(0.14))
                    .frame(width: 88, height: 88)
                    .overlay {
                        Image(systemName: "books.vertical.fill")
                            .font(.system(size: 38))
                            .foregroundStyle(Color.accentColor)
                    }
                    .padding(.top, 28)

                Text("拾卷")
                    .font(.title.bold())
                Text("v\(version)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Divider().padding(.vertical, 10)

                VStack(alignment: .leading, spacing: 10) {
                    Text("作者")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(maintainers, id: \.name) { item in
                        Link(destination: URL(string: item.url)!) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name).font(.body.weight(.medium)).foregroundStyle(.primary)
                                    Text(item.role).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "arrow.up.right")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(14)
                            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 32)
        }
        .navigationTitle("关于")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct NovelPreferences: View {
    @EnvironmentObject private var background: NovelBackground
    @AppStorage("reader.fontSize") private var size = 19.0
    @AppStorage("reader.lineHeight") private var lineHeight = 1.75
    @AppStorage("reader.pageMode") private var pageModeRaw = PageTurnMode.slide.rawValue
    @AppStorage("reader.theme") private var theme = 0
    @AppStorage("reader.showProgress") private var showProgress = false
    @State private var photo: PhotosPickerItem?
    @State private var errorMessage = ""
    @State private var showsError = false

    private var mode: PageTurnMode { PageTurnMode(rawValue: pageModeRaw) ?? .slide }

    var body: some View {
        Text("正文字号 · \(Int(size))"); Slider(value: $size, in: 14...30, step: 1)
        Text("正文行距 · \(lineHeight, specifier: "%.2f") 倍"); Slider(value: $lineHeight, in: 1.2...2.4, step: 0.05)
        Picker("翻页方式", selection: $pageModeRaw) {
            ForEach(PageTurnMode.allCases) { item in
                Text(item.title).tag(item.rawValue)
            }
        }
        .onChange(of: pageModeRaw) { raw in
            UserDefaults.standard.set(raw != PageTurnMode.scroll.rawValue, forKey: "reader.paged")
        }
        Text(modeDescription)
            .font(.footnote).foregroundStyle(.secondary)
        backgroundSettings
        Toggle("显示阅读进度", isOn: $showProgress)
        Button("恢复默认") { removeBackground(resetPreferences: true) }.disabled(photo != nil)
    }

    private var modeDescription: String {
        switch mode {
        case .scroll: return "上下连续滚动浏览；切换为翻页模式时会自动保留当前阅读位置。"
        case .slide: return "读到本章末页后，继续左滑进入下一章。"
        case .manga: return "日漫习惯从右向左（RTL）翻页，左右点击热区同步对调。"
        case .curl: return "原生仿真纸张卷页翻书动画，支持插图分页预览与逐页震动进度条。"
        }
    }

    @ViewBuilder private var backgroundSettings: some View {
        Picker("背景", selection: $theme) {
            Text("系统").tag(0)
            Text("护眼").tag(1)
            Text("夜间").tag(2)
        }
        PhotosPicker(selection: $photo, matching: .images) {
            if photo != nil {
                ProgressView("正在导入背景…")
            } else {
                Text(background.image == nil ? "自定义背景图片" : "更换背景图片")
            }
        }
        .disabled(photo != nil)
        .task(id: photo) {
            if let photo { await importBackground(photo) }
        }
        .alert("阅读背景", isPresented: $showsError) {
            Button("好", role: .cancel) {}
        } message: {
            Text(errorMessage)
        }
        if background.image != nil {
            Button("恢复纯色背景") { removeBackground() }.disabled(photo != nil)
        }
    }

    private func importBackground(_ item: PhotosPickerItem) async {
        defer { if photo == item { photo = nil } }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            try Task.checkCancellation()
            let prepared = try await Task.detached(priority: .userInitiated) {
                try NovelBackground.prepare(data)
            }.value
            try Task.checkCancellation()
            try background.replace(with: prepared)
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = "无法导入这张图片，原有背景已保留。"
            showsError = true
        }
    }

    private func removeBackground(resetPreferences: Bool = false) {
        do {
            try background.remove()
            if resetPreferences {
                size = 19
                lineHeight = 1.75
                pageModeRaw = PageTurnMode.slide.rawValue
                UserDefaults.standard.set(true, forKey: "reader.paged")
                theme = 0
            }
        } catch {
            errorMessage = "无法移除背景图片，请重试。"
            showsError = true
        }
    }
}

private struct NetworkSettings: View {
    @EnvironmentObject private var state: AppState
    @State private var local: LocalProxy
    @AppStorage("comic.jm.enabled") private var special = false
    private var sites: [SiteProxy] { SiteProxy.allCases.filter { $0 != .jm || special } }
    @State private var password: String
    @State private var legacy: String
    @State private var feedback = ""
    @State private var testing = false
    @State private var node = ""
    @State private var detecting = false
    @State private var checks: [String: String] = [:]
    init(config: ProxyConfiguration) {
        _local = State(initialValue: config.local ?? LocalProxy()); _password = State(initialValue: ProxyPassword.read()); _legacy = State(initialValue: config.customBaseURL)
    }
    var body: some View {
        Form {
            Section("自定义书源 API") { TextField("旧版通用目录地址（可选）", text: $legacy).keyboardType(.URL) }
            Section("自定义网络代理") {
                Toggle("启用本地代理", isOn: $local.enabled)
                if local.enabled {
                    Picker("协议", selection: $local.socks) { Text("HTTP").tag(false); Text("SOCKS5").tag(true) }
                    TextField("主机", text: $local.host); TextField("端口", text: $local.port).keyboardType(.numberPad)
                    if #available(iOS 17, *) { TextField("用户名（可选）", text: $local.username); SecureField("密码", text: $password) }
                    Button("填本机 Clash 端口") { local.host = "127.0.0.1"; local.port = "7890" }
                }
                Button("清空本地代理") { local = LocalProxy(); local.host = ""; local.port = ""; password = ""; node = "" }
                Button(detecting ? "正在识别…" : "识别当前 Clash 节点") { detecting = true }.disabled(detecting)
                if !node.isEmpty { Text(node).font(.caption) }
            }
            Section {
                Button("保存配置") { _ = save() }
                if !feedback.isEmpty { Text(feedback).font(.caption) }
            }
            Section("连通性体检") {
                Button(testing ? "正在检测…" : "保存并检测线路") { if save() { testing = true } }.disabled(testing)
                ForEach(checks.keys.sorted(), id: \.self) { name in LabeledContent(name, value: checks[name] ?? "") }
            }
        }.textInputAutocapitalization(.never).autocorrectionDisabled().navigationTitle("网络设置")
        .task(id: testing) { if testing { await test(); testing = false } }
        .task(id: detecting) { if detecting { await detectNode(); detecting = false } }
    }
    private func detectNode() async {
        let host = local.host.trimmingCharacters(in: .whitespacesAndNewlines)
        for port in [9090, 9097, 8188, 5678, 10191, 9091] {
            guard !Task.isCancelled else { return }
            var target = URLComponents(); target.scheme = "http"; target.host = host.isEmpty ? "127.0.0.1" : host; target.port = port; target.path = "/proxies"
            guard let url = target.url else { break }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 1.5)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            guard let (data, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let groups = json["proxies"] as? [String: [String: Any]] else { continue }
            for key in ["PROXY", "Proxy", "GLOBAL", "节点选择", "🚀 节点选择"] + groups.keys.sorted() {
                if let current = groups[key]?["now"] as? String, !current.isEmpty && !["DIRECT", "REJECT"].contains(current) { node = "\(key)：\(current)"; return }
            }
        }
        node = "未识别到节点，请确认 Clash 已启用外部控制器。"
    }
    private func save() -> Bool {
        var config = state.proxy
        config.customBaseURL = legacy.trimmingCharacters(in: .whitespacesAndNewlines)
        guard config.customBaseURL.isEmpty || config.isValidCustomURL else { feedback = "自定义书源 API 地址无效"; return false }
        guard !local.enabled || local.valid else { feedback = "请输入有效的代理主机和端口（1–65535）"; return false }
        do { if password != ProxyPassword.read() { try ProxyPassword.save(password) } } catch { feedback = "代理密码保存失败：\(error.localizedDescription)"; return false }
        config.local = local; state.proxy = config; ReaderNetwork.configure(config, password: password)
        feedback = "已保存，新请求立即生效"; return true
    }
    private func test() async {
        let config = state.proxy
        var requests = sites.map { site in (site.name, site == .zlib ? ZLibraryCatalog.request(base: config.base(site), keyword: "ping", limit: 1) : URLRequest(url: config.routed(site.standard, site: site))) }
        for source in state.ruleSources where source.enabled && SiteProxy(rawValue: source.id) == nil {
            if let url = URL(string: source.baseURL), url.host != nil { requests.append((source.name, URLRequest(url: url))) }
        }
        requests.append(("漫画图片线路", URLRequest(url: URL(string: "https://s1.bzcdn.net/scomic/yirenzhixia-dongmantang/0/0-a1k5/1.jpg")!)))
        checks = [:]
        await withTaskGroup(of: (String, String).self) { group in
            for (name, original) in requests { group.addTask {
                var req = original; req.timeoutInterval = 8; req.cachePolicy = .reloadIgnoringLocalCacheData
                let start = Date()
                do { let (_, response) = try await ReaderNetwork.session.data(for: req); let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                    return (name, "HTTP \(code) · \(Int(Date().timeIntervalSince(start) * 1000)) ms")
                } catch { return (name, error.localizedDescription) }
            } }
            for await (name, status) in group { if !Task.isCancelled { checks[name] = status } }
        }
    }
}

private struct CacheSettings: View {
    @EnvironmentObject private var state: AppState
    @State private var selectedBookID: UUID?
    @State private var selectedComicURL: URL?
    @State private var confirm = false
    @State private var bytes = 0
    @State private var cachedComics: [(comic: ComicItem, episodeCount: Int, bytes: Int64)] = []

    private var cached: [Book] { state.books.filter { !$0.isImported && $0.sourceURL != nil && $0.chapters.contains(where: \.isCached) } }

    var body: some View {
        Form {
            Section("已缓存的在线小说") {
                if cached.isEmpty { Text("暂无缓存章节").foregroundStyle(.secondary) }
                ForEach(cached) { book in
                    Button {
                        selectedBookID = book.id
                        selectedComicURL = nil
                        confirm = true
                    } label: {
                        LabeledContent(book.title, value: "\(book.chapters.filter(\.isCached).count) 章")
                    }
                }
            }
            Section("已缓存的离线漫画") {
                if cachedComics.isEmpty { Text("暂无离线漫画").foregroundStyle(.secondary) }
                ForEach(cachedComics, id: \.comic.url) { item in
                    Button {
                        selectedComicURL = item.comic.url
                        selectedBookID = nil
                        confirm = true
                    } label: {
                        LabeledContent(
                            item.comic.title,
                            value: "\(item.episodeCount) 话 · \(ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file))"
                        )
                    }
                }
            }
            Section("图片与网络缓存") { Text(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)) }
            Button("清理全部在线缓存", role: .destructive) {
                selectedBookID = nil
                selectedComicURL = nil
                confirm = true
            }
        }
        .navigationTitle("缓存管理")
        .onAppear { reloadSummary() }
        .confirmationDialog(
            selectedBookID != nil ? "清理这本书的小说缓存？" :
                selectedComicURL != nil ? "清理这部漫画的离线缓存？" : "清理全部在线与离线缓存？",
            isPresented: $confirm
        ) {
            Button("清理", role: .destructive) {
                if let comicURL = selectedComicURL {
                    ComicCacheStore.shared.removeComic(comicURL: comicURL)
                } else {
                    state.clearRemoteCache(bookID: selectedBookID)
                }
                reloadSummary()
            }
        } message: { Text("保留本地导入的书、书架、目录和阅读进度。在线内容可再次下载。") }
    }

    private func reloadSummary() {
        bytes = URLCache.shared.currentDiskUsage
        cachedComics = ComicCacheStore.shared.cachedComicsSummary()
    }
}

private struct ExperimentalSettingsView: View {
    @AppStorage("eink.enabled") private var einkEnabled = false
    @AppStorage("eink.panel") private var einkPanel = "oled"
    @AppStorage("eink.lcdDark") private var einkLcdDark = false
    @AppStorage("dev.enabled") private var devEnabled = false
    @ObservedObject private var devLog = DevLog.shared

    var body: some View {
        Form {
            Section {
                Toggle("电子书模式（Kindle 墨水屏）", isOn: $einkEnabled)
                if einkEnabled {
                    Picker("屏幕材质", selection: $einkPanel) {
                        Text("OLED（纯黑省电）").tag("oled")
                        Text("LCD（纯白/纯黑可选）").tag("lcd")
                    }
                    if einkPanel == "lcd" {
                        Picker("LCD 阅读背景", selection: $einkLcdDark) {
                            Text("白色背景").tag(false)
                            Text("黑色背景").tag(true)
                        }
                    }
                }
            } header: {
                Text("Kindle 墨水屏模式")
            } footer: {
                Text("开启后完全关闭页面过渡、弹窗与翻页动画，自动降低屏幕亮度，并将阅读底色切换为极致省电样式（切回后台或关闭后自动恢复亮度）。")
            }

            Section {
                Toggle("开发者模式", isOn: $devEnabled)
                NavigationLink("调试日志（\(devLog.entries.count) 条）") {
                    DevLogView()
                }
            } header: {
                Text("开发者工具")
            } footer: {
                Text("开启后将在多源搜索框下方实时展示各书源耗时、结果数与失败原因，并可在调试日志中一键复制链路记录。")
            }
        }
        .navigationTitle("实验性功能")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct DevLogView: View {
    @ObservedObject private var devLog = DevLog.shared
    @State private var copied = false

    var body: some View {
        Group {
            if devLog.entries.isEmpty {
                VStack(spacing: 10) {
                    Text("暂无调试日志")
                        .foregroundStyle(.secondary)
                    Text("在搜书、测源或缓存章节时会自动记录运行链路。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    Text(devLog.exportText())
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                }
            }
        }
        .navigationTitle("调试日志")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                if !devLog.entries.isEmpty {
                    Button(copied ? "已复制" : "复制") {
                        UIPasteboard.general.string = devLog.exportText()
                        copied = true
                    }
                    Button("清空", role: .destructive) {
                        devLog.clear()
                    }
                }
            }
        }
    }
}
