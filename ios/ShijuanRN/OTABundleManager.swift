import Foundation
import CryptoKit

final class OTABundleManager {
    static let shared = OTABundleManager()

    static let builtinBundleVersion = "5.00.0"
    static let builtinBundleNumber = 50000
    private static let mirrorKey = "ota.customMirror"
    private static let hermesMagic: [UInt8] = [0xc6, 0x1f, 0xbc, 0x03, 0xc1, 0x03, 0x19, 0x1f]

    private static let defaultMirrors = [
        "https://raw.githubusercontent.com/stormsnow2233/slim-ios/ota",
        "https://ghfast.top/https://raw.githubusercontent.com/stormsnow2233/slim-ios/ota",
        "https://gh-proxy.com/https://raw.githubusercontent.com/stormsnow2233/slim-ios/ota",
    ]

    struct InstalledState: Codable {
        var bundleVersion: String
        var bundleNumber: Int
        var sha256: String
        var bundleRelativePath: String
        var installedOnNativeBuild: Int
        var bootPendingCount: Int
        var installedAt: String
        var changelog: String
        var sourceBaseURL: String
    }

    struct ManifestFile: Decodable {
        var path: String
        var sha256: String
        var size: Int?
    }

    struct Manifest: Decodable {
        var bundleVersion: String
        var bundleNumber: Int
        var minNativeBuild: Int
        var commit: String?
        var updatedAt: String?
        var changelog: String?
        var bundle: ManifestFile
        var resources: [String: ManifestFile]?
    }

    private let fm = FileManager.default
    private let lock = NSLock()

    private init() {}

    private var otaRoot: URL {
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("OTA", isDirectory: true)
    }

    private var bundlesDir: URL {
        otaRoot.appendingPathComponent("bundles", isDirectory: true)
    }

    private var stateFile: URL {
        otaRoot.appendingPathComponent("state.json")
    }

    var nativeVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "5.00"
    }

    var nativeBuildNumber: Int {
        let raw = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return Int(raw) ?? 0
    }

    var customMirror: String {
        get { UserDefaults.standard.string(forKey: Self.mirrorKey) ?? "" }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Self.mirrorKey) }
    }

    private func loadState() -> InstalledState? {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: stateFile) else { return nil }
        return try? JSONDecoder().decode(InstalledState.self, from: data)
    }

    private func saveState(_ state: InstalledState) {
        lock.lock()
        defer { lock.unlock() }
        try? fm.createDirectory(at: otaRoot, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: stateFile, options: .atomic)
        }
    }

    private func purgeOTAContents() {
        lock.lock()
        defer { lock.unlock() }
        try? fm.removeItem(at: bundlesDir)
        try? fm.removeItem(at: OTAResourceResolver.resourcesDirectory)
        try? fm.removeItem(at: stateFile)
    }

    func activeBundleURL() -> URL? {
        if var state = loadState() {
            let bundleFile = otaRoot.appendingPathComponent(state.bundleRelativePath)
            let exists = fm.fileExists(atPath: bundleFile.path)
            if !exists {
                purgeOTAContents()
                return Bundle.main.url(forResource: "main", withExtension: "jsbundle")
            }
            let currentBuild = nativeBuildNumber
            if currentBuild > state.installedOnNativeBuild && state.bundleNumber <= Self.builtinBundleNumber {
                purgeOTAContents()
                return Bundle.main.url(forResource: "main", withExtension: "jsbundle")
            }
            if state.bootPendingCount >= 2 {
                DevLog.log("OTA", "连续启动失败 \(state.bootPendingCount) 次，已自动回退到内置初始 JSBundle")
                purgeOTAContents()
                return Bundle.main.url(forResource: "main", withExtension: "jsbundle")
            }
            state.bootPendingCount += 1
            saveState(state)
            return bundleFile
        }
        return Bundle.main.url(forResource: "main", withExtension: "jsbundle")
    }

    func confirmBoot() {
        guard var state = loadState(), state.bootPendingCount != 0 else { return }
        state.bootPendingCount = 0
        saveState(state)
    }

    func statusDictionary() -> [String: Any] {
        let state = loadState()
        let activeNumber = state?.bundleNumber ?? Self.builtinBundleNumber
        let activeVersion = state?.bundleVersion ?? Self.builtinBundleVersion
        return [
            "nativeVersion": nativeVersion,
            "nativeBuild": nativeBuildNumber,
            "builtinBundleVersion": Self.builtinBundleVersion,
            "builtinBundleNumber": Self.builtinBundleNumber,
            "activeBundleVersion": activeVersion,
            "activeBundleNumber": activeNumber,
            "isHotUpdated": state != nil,
            "activeSha256": state?.sha256 ?? "",
            "installedAt": state?.installedAt ?? "",
            "changelog": state?.changelog ?? "",
            "sourceBaseURL": state?.sourceBaseURL ?? "",
            "customMirror": customMirror,
        ]
    }

    private func candidateBases(customMirror overrideMirror: String?) -> [String] {
        var list: [String] = []
        let trimmed = (overrideMirror ?? customMirror).trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !trimmed.isEmpty, let u = URL(string: trimmed), ["http", "https"].contains(u.scheme?.lowercased() ?? "") {
            list.append(trimmed)
        }
        for base in Self.defaultMirrors where !list.contains(base) {
            list.append(base)
        }
        return list
    }

    private func fetchData(from url: URL, timeout: TimeInterval = 20) async throws -> Data {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.setValue("Shijuan-iOS/\(nativeVersion)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await ReaderNetwork.session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw NSError(domain: "ShijuanOTA", code: code, userInfo: [NSLocalizedDescriptionKey: "HTTP \(code)"])
        }
        return data
    }

    private func fetchManifest(customMirror overrideMirror: String?) async throws -> (manifest: Manifest, baseURL: String) {
        let bases = candidateBases(customMirror: overrideMirror)
        var lastError: Error = NSError(domain: "ShijuanOTA", code: -1, userInfo: [NSLocalizedDescriptionKey: "无法连接更新源"])
        for base in bases {
            guard let url = URL(string: "\(base)/ota-manifest.json?t=\(Int(Date().timeIntervalSince1970))") else { continue }
            do {
                let data = try await fetchData(from: url, timeout: 12)
                let manifest = try JSONDecoder().decode(Manifest.self, from: data)
                DevLog.log("OTA", "检查清单成功: \(base) -> v\(manifest.bundleVersion) (#\(manifest.bundleNumber))")
                return (manifest, base)
            } catch {
                DevLog.log("OTA", "检查源失败 \(base): \(error.localizedDescription)")
                lastError = error
            }
        }
        throw lastError
    }

    func checkUpdate(customMirror overrideMirror: String? = nil) async throws -> [String: Any] {
        if let overrideMirror { customMirror = overrideMirror }
        let (manifest, baseURL) = try await fetchManifest(customMirror: overrideMirror)
        let currentState = loadState()
        let activeNumber = currentState?.bundleNumber ?? Self.builtinBundleNumber
        let activeSha = currentState?.sha256 ?? ""
        let buildOK = nativeBuildNumber >= manifest.minNativeBuild
        let hasNewerNumber = manifest.bundleNumber > activeNumber
        let sameNumberDifferentHash = (manifest.bundleNumber == activeNumber && !activeSha.isEmpty && manifest.bundle.sha256 != activeSha)
        let isUpdateAvailable = buildOK && (hasNewerNumber || sameNumberDifferentHash)
        return [
            "hasUpdate": isUpdateAvailable,
            "requiresNativeUpgrade": !buildOK && manifest.bundleNumber > activeNumber,
            "minNativeBuild": manifest.minNativeBuild,
            "nativeBuild": nativeBuildNumber,
            "activeBundleNumber": activeNumber,
            "activeBundleVersion": currentState?.bundleVersion ?? Self.builtinBundleVersion,
            "remoteBundleNumber": manifest.bundleNumber,
            "remoteBundleVersion": manifest.bundleVersion,
            "commit": manifest.commit ?? "",
            "updatedAt": manifest.updatedAt ?? "",
            "changelog": manifest.changelog ?? "",
            "bundleSize": manifest.bundle.size ?? 0,
            "bundleSha256": manifest.bundle.sha256,
            "sourceBaseURL": baseURL,
        ]
    }

    private func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func isValidHermesOrJS(_ data: Data) -> Bool {
        guard data.count > 128 else { return false }
        if data.prefix(Self.hermesMagic.count).elementsEqual(Self.hermesMagic) {
            return true
        }
        // Reject accidental HTML error pages returned by proxies
        if let head = String(data: data.prefix(64), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           head.hasPrefix("<html") || head.hasPrefix("<!doctype") {
            return false
        }
        return true
    }

    func applyUpdate(
        customMirror overrideMirror: String? = nil,
        onProgress: @MainActor @Sendable (Double, String) -> Void
    ) async throws -> [String: Any] {
        if let overrideMirror { customMirror = overrideMirror }
        await onProgress(0.05, "正在检查更新清单…")
        let (manifest, matchedBase) = try await fetchManifest(customMirror: overrideMirror)
        guard nativeBuildNumber >= manifest.minNativeBuild else {
            throw NSError(
                domain: "ShijuanOTA",
                code: 426,
                userInfo: [NSLocalizedDescriptionKey: "此更新要求原生底座 Build \(manifest.minNativeBuild)+（当前 Build \(nativeBuildNumber)），请先更新 IPA。"]
            )
        }

        let orderedBases = [matchedBase] + candidateBases(customMirror: overrideMirror).filter { $0 != matchedBase }
        var usedBase = matchedBase
        var bundleData: Data?
        var lastError: Error?

        await onProgress(0.2, "正在下载最新主程序包…")
        for base in orderedBases {
            guard let url = URL(string: "\(base)/\(manifest.bundle.path)") else { continue }
            do {
                let candidate = try await fetchData(from: url, timeout: 45)
                let digest = sha256Hex(candidate)
                guard digest.caseInsensitiveCompare(manifest.bundle.sha256) == .orderedSame else {
                    throw NSError(domain: "ShijuanOTA", code: -2, userInfo: [NSLocalizedDescriptionKey: "JSBundle SHA-256 校验失败"])
                }
                guard isValidHermesOrJS(candidate) else {
                    throw NSError(domain: "ShijuanOTA", code: -3, userInfo: [NSLocalizedDescriptionKey: "下载内容不是有效的 Hermes 字节码"])
                }
                bundleData = candidate
                usedBase = base
                break
            } catch {
                DevLog.log("OTA", "下载 JSBundle 失败 \(base): \(error.localizedDescription)")
                lastError = error
            }
        }
        guard let verifiedBundle = bundleData else {
            throw lastError ?? NSError(domain: "ShijuanOTA", code: -4, userInfo: [NSLocalizedDescriptionKey: "下载主程序包失败"])
        }

        let resources = manifest.resources ?? [:]
        var downloadedResources: [String: Data] = [:]
        if !resources.isEmpty {
            let totalRes = Double(resources.count)
            var idx = 0.0
            for (fileName, entry) in resources.sorted(by: { $0.key < $1.key }) {
                idx += 1
                await onProgress(0.5 + 0.4 * (idx / totalRes), "正在更新资源 \(fileName)…")
                let basesToTry = [usedBase] + orderedBases.filter { $0 != usedBase }
                var fetchedRes: Data?
                var resError: Error?
                for base in basesToTry {
                    guard let resURL = URL(string: "\(base)/\(entry.path)") else { continue }
                    do {
                        let d = try await fetchData(from: resURL, timeout: 25)
                        guard sha256Hex(d).caseInsensitiveCompare(entry.sha256) == .orderedSame else {
                            throw NSError(domain: "ShijuanOTA", code: -5, userInfo: [NSLocalizedDescriptionKey: "\(fileName) 校验失败"])
                        }
                        fetchedRes = d
                        break
                    } catch {
                        resError = error
                    }
                }
                guard let verifiedRes = fetchedRes else {
                    throw resError ?? NSError(domain: "ShijuanOTA", code: -6, userInfo: [NSLocalizedDescriptionKey: "资源 \(fileName) 下载失败"])
                }
                downloadedResources[fileName] = verifiedRes
            }
        }

        await onProgress(0.95, "正在校验写入并切换版本…")
        let shortSha = String(manifest.bundle.sha256.prefix(8))
        let fileName = "b\(manifest.bundleNumber)_\(shortSha).jsbundle"
        let relPath = "bundles/\(fileName)"
        let targetBundleURL = bundlesDir.appendingPathComponent(fileName)

        lock.lock()
        do {
            try fm.createDirectory(at: bundlesDir, withIntermediateDirectories: true)
            try fm.createDirectory(at: OTAResourceResolver.resourcesDirectory, withIntermediateDirectories: true)
            try verifiedBundle.write(to: targetBundleURL, options: .atomic)
            for (name, data) in downloadedResources {
                let targetRes = OTAResourceResolver.resourcesDirectory.appendingPathComponent(name)
                try data.write(to: targetRes, options: .atomic)
            }
            // Prune older jsbundle files while keeping the newly active one.
            if let existing = try? fm.contentsOfDirectory(at: bundlesDir, includingPropertiesForKeys: nil) {
                for url in existing where url.lastPathComponent != fileName {
                    try? fm.removeItem(at: url)
                }
            }
            lock.unlock()
        } catch {
            lock.unlock()
            throw error
        }

        let iso = ISO8601DateFormatter().string(from: Date())
        let state = InstalledState(
            bundleVersion: manifest.bundleVersion,
            bundleNumber: manifest.bundleNumber,
            sha256: manifest.bundle.sha256,
            bundleRelativePath: relPath,
            installedOnNativeBuild: nativeBuildNumber,
            bootPendingCount: 0,
            installedAt: iso,
            changelog: manifest.changelog ?? "",
            sourceBaseURL: usedBase
        )
        saveState(state)
        DevLog.log("OTA", "热更新安装完成: v\(manifest.bundleVersion) (#\(manifest.bundleNumber)) via \(usedBase)")
        await onProgress(1.0, "更新完成，正在重载界面…")
        return statusDictionary()
    }

    func reloadRuntime() {
        ShijuanRegisterLegacyViewsAndReload(true)
    }

    func rollbackToBuiltin() -> [String: Any] {
        purgeOTAContents()
        DevLog.log("OTA", "已回退至内置 JSBundle")
        return statusDictionary()
    }
}
