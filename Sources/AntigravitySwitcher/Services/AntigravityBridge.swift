import AppKit
import Foundation
import SystemConfiguration

/// 负责 AntiGravity 客户端进程协调与模式 A 认证状态快照的保存/恢复
enum AntigravityBridge {
    static let antigravityAppURL = URL(fileURLWithPath: "/Applications/Antigravity.app")

    static var antigravitySupportURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Antigravity", isDirectory: true)
    }

    static var switcherSupportURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/AntigravitySwitcher", isDirectory: true)
    }

    static var snapshotsRootURL: URL {
        switcherSupportURL.appendingPathComponent("Snapshots", isDirectory: true)
    }

    /// 认证与会话相关的最小文件集合（排除大体积缓存）
    private static let authItemNames: [String] = [
        "app_storage.json",
        "credential-user-scope",
        "Cookies",
        "Cookies-journal",
        "Local Storage",
        "Session Storage",
        "Network Persistent State",
        "DIPS",
        "DIPS-wal"
    ]

    private static let lockItemNames: [String] = [
        "SingletonLock",
        "SingletonCookie",
        "SingletonSocket"
    ]

    private static let keychainFileName = "keychain_gemini_antigravity.bin"

    // MARK: - 代理环境注入
    //
    // AntiGravity 的 language_server 是 Go 二进制，由 Electron 主进程用 NSWorkspace 拉起。
    // Go 的 net/http.ProxyFromEnvironment 只读 HTTPS_PROXY / HTTP_PROXY 等环境变量，
    // 完全不读 macOS 的 SystemConfiguration 系统代理。浏览器走系统代理能打开 Google
    // 登录页，但 language_server 直连 oauth2.googleapis.com 必然超时，表现为
    // `context deadline exceeded` / `Sign-in failed while exchanging authorization code`。
    // 因此在拉起客户端时把系统代理转写成环境变量注入，让 Go 侧也走同一条链路。

    /// 只写大写变量名：Go 认大写，Chromium 主要认小写，避免影响 Electron 自身走系统代理。
    static func proxyEnvironmentVariables() -> [String: String] {
        guard let raw = SCDynamicStoreCopyProxies(nil) as? [String: Any] else { return [:] }

        var env: [String: String] = [:]

        let httpEnabled = (raw[kSCPropNetProxiesHTTPEnable as String] as? NSNumber)?.boolValue ?? false
        let httpsEnabled = (raw[kSCPropNetProxiesHTTPSEnable as String] as? NSNumber)?.boolValue ?? false
        let socksEnabled = (raw[kSCPropNetProxiesSOCKSEnable as String] as? NSNumber)?.boolValue ?? false

        if httpsEnabled,
           let url = makeProxyURL(
               host: raw[kSCPropNetProxiesHTTPSProxy as String],
               port: raw[kSCPropNetProxiesHTTPSPort as String],
               scheme: "http"
           ) {
            env["HTTPS_PROXY"] = url
        }

        if httpEnabled,
           let url = makeProxyURL(
               host: raw[kSCPropNetProxiesHTTPProxy as String],
               port: raw[kSCPropNetProxiesHTTPPort as String],
               scheme: "http"
           ) {
            env["HTTP_PROXY"] = url
        }

        if socksEnabled,
           let url = makeProxyURL(
               host: raw[kSCPropNetProxiesSOCKSProxy as String],
               port: raw[kSCPropNetProxiesSOCKSPort as String],
               scheme: "socks5"
           ) {
            env["ALL_PROXY"] = url
        }

        if !env.isEmpty {
            env["NO_PROXY"] = "localhost,127.0.0.1,::1,*.local"
        }
        return env
    }

    private static func makeProxyURL(host: Any?, port: Any?, scheme: String) -> String? {
        guard let host = host as? String, !host.isEmpty else { return nil }
        let portValue: Int
        if let value = port as? Int {
            portValue = value
        } else if let value = port as? NSNumber {
            portValue = value.intValue
        } else {
            return nil
        }
        guard portValue > 0 else { return nil }
        return "\(scheme)://\(host):\(portValue)"
    }

    /// 在现有进程环境基础上叠加代理变量，避免替换掉 Electron 依赖的 PATH 等
    static func childProcessEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        for (key, value) in proxyEnvironmentVariables() {
            env[key] = value
        }
        return env
    }

    /// 当前系统代理是否已能被 language_server 识别（供界面提示）
    static var hasProxyConfigured: Bool {
        !proxyEnvironmentVariables().isEmpty
    }

    static func readLastLoginUsernameFromStorage() -> String? {
        let storageURL = antigravitySupportURL.appendingPathComponent("app_storage.json")
        guard let data = try? Data(contentsOf: storageURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let username = json["agy.onboarding.lastLoginUsername"] as? String,
              !username.isEmpty else {
            return nil
        }
        return username
    }

    static func isAntigravityRunning() -> Bool {
        !runningAntigravityApps().isEmpty
    }

    private static func runningAntigravityApps() -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { app in
            if app.bundleURL == antigravityAppURL {
                return true
            }
            if let name = app.localizedName, name == "Antigravity" {
                return true
            }
            return false
        }
    }

    static func terminateAntigravityIfRunning() async {
        let apps = runningAntigravityApps()
        guard !apps.isEmpty else { return }

        for app in apps {
            app.terminate()
        }

        // 最多等待 5 秒优雅退出
        for _ in 0..<25 {
            if runningAntigravityApps().isEmpty {
                break
            }
            try? await Task.sleep(for: .milliseconds(200))
        }

        for app in runningAntigravityApps() {
            app.forceTerminate()
        }
        try? await Task.sleep(for: .milliseconds(300))

        // 清理残留的 Singleton 锁文件，避免拉起失败
        let fm = FileManager.default
        for lockName in lockItemNames {
            let lockURL = antigravitySupportURL.appendingPathComponent(lockName)
            try? fm.removeItem(at: lockURL)
        }
    }

    static func launchAntigravity() async throws {
        guard FileManager.default.fileExists(atPath: antigravityAppURL.path) else {
            throw NSError(
                domain: "AntigravityBridge",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: "未在 /Applications/Antigravity.app 找到客户端"]
            )
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        // 把系统代理转成环境变量传给 Electron 主进程，language_server 作为子进程继承
        if hasProxyConfigured {
            config.environment = childProcessEnvironment()
        }
        _ = try await NSWorkspace.shared.openApplication(at: antigravityAppURL, configuration: config)
    }

    // MARK: - 快照

    /// 快照缺少钥匙串凭证时抛出，用于阻止「未登录状态覆盖可用备份」
    static func missingCredentialError(_ detail: String) -> NSError {
        NSError(
            domain: "AntigravityBridge",
            code: 422,
            userInfo: [NSLocalizedDescriptionKey: detail]
        )
    }

    /// 将当前活跃客户端的认证状态保存至指定快照目录
    ///
    /// - Parameters:
    ///   - expectedEmail: 若传入，会校验现场账号邮箱是否一致；不一致时转存隔离目录并拒绝覆盖原快照
    ///   - allowMissingCredential: 允许在钥匙串无凭证时仍然落盘（回滚暂存等自用场景）
    /// - Returns: 本次采到的快照是否含有效凭证
    @discardableResult
    static func captureCurrentSnapshot(
        to folderName: String,
        expectedEmail: String? = nil,
        allowMissingCredential: Bool = false
    ) throws -> Bool {
        let fm = FileManager.default
        let targetDir = snapshotsRootURL.appendingPathComponent(folderName, isDirectory: true)
        let stagingDir = snapshotsRootURL.appendingPathComponent(".\(folderName)_staging_\(UUID().uuidString)", isDirectory: true)

        try fm.createDirectory(at: snapshotsRootURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        defer {
            try? fm.removeItem(at: stagingDir)
        }

        for itemName in authItemNames {
            let src = antigravitySupportURL.appendingPathComponent(itemName)
            if fm.fileExists(atPath: src.path) {
                let dst = stagingDir.appendingPathComponent(itemName)
                try fm.copyItem(at: src, to: dst)
            }
        }

        let kcData: Data?
        switch KeychainService.exportCredentialResult() {
        case .found(let data):
            kcData = data
        case .notFound:
            kcData = nil
        case .accessDenied(let status):
            if !allowMissingCredential {
                throw NSError(
                    domain: "AntigravityBridge",
                    code: Int(status),
                    userInfo: [NSLocalizedDescriptionKey: "钥匙串访问被拒绝（OSStatus \(status)），请在系统授权弹窗中点击“始终允许”后重试"]
                )
            }
            kcData = nil
        }

        let hasNewCredential = (kcData?.isEmpty == false)
        if let kcData, hasNewCredential {
            let kcFile = stagingDir.appendingPathComponent(keychainFileName)
            try kcData.write(to: kcFile, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: kcFile.path)
        }

        // 防跨号覆盖：现场账号与预期账号不一致时，隔离现场副本，绝不覆盖原账号快照
        if let expectedEmail,
           !expectedEmail.isEmpty,
           let liveEmail = readLastLoginUsernameFromStorage(),
           !liveEmail.isEmpty,
           liveEmail.caseInsensitiveCompare(expectedEmail) != .orderedSame {
            let stamp = Int(Date().timeIntervalSince1970)
            let quarantineDir = snapshotsRootURL.appendingPathComponent("_mismatch_\(folderName)_\(stamp)", isDirectory: true)
            try? fm.removeItem(at: quarantineDir)
            try? fm.moveItem(at: stagingDir, to: quarantineDir)
            throw NSError(
                domain: "AntigravityBridge",
                code: 409,
                userInfo: [NSLocalizedDescriptionKey: "检测到客户端已手动换号为 \(liveEmail)（与 \(expectedEmail) 不一致），已隔离保存至 \(quarantineDir.lastPathComponent)，原快照未被覆盖"]
            )
        }

        // 关键保护：目标快照本来带着可用凭证，而当前现场已经没登录了，
        // 这时覆盖等于把可用的恢复点永久抹掉，必须拒绝。
        let targetKeychain = targetDir.appendingPathComponent(keychainFileName)
        let targetHasCredential = fm.fileExists(atPath: targetKeychain.path)
        if targetHasCredential && !hasNewCredential && !allowMissingCredential {
            throw missingCredentialError(
                "当前客户端未登录，已阻止覆盖 \(folderName) 中保存的可用凭证"
            )
        }

        // 覆盖前按账号各自留一版退路，避免任何情况下的不可逆丢失
        if fm.fileExists(atPath: targetDir.path) {
            let stamp = Int(Date().timeIntervalSince1970)
            let prevDir = snapshotsRootURL.appendingPathComponent(".prev_\(folderName)_\(stamp)", isDirectory: true)
            try? fm.removeItem(at: prevDir)
            try? fm.moveItem(at: targetDir, to: prevDir)
            prunePreviousSnapshots(for: folderName, keeping: 1)
        }
        try fm.moveItem(at: stagingDir, to: targetDir)

        return hasNewCredential
    }

    /// 只保留指定快照目录最近的若干份 .prev_ 备份
    private static func prunePreviousSnapshots(for folderName: String, keeping limit: Int) {
        let fm = FileManager.default
        guard let listing = try? fm.contentsOfDirectory(
            at: snapshotsRootURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: []
        ) else { return }

        let prefix = ".prev_\(folderName)_"
        let prevDirs = listing.filter { $0.lastPathComponent.hasPrefix(prefix) }
        let sorted = prevDirs.sorted { lhs, rhs in
            let l = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let r = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return l > r
        }
        for url in sorted.dropFirst(limit) {
            try? fm.removeItem(at: url)
        }
    }

    // MARK: - 启动失败归因

    private static var languageServerLogURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/Antigravity/language_server.log")
    }

    /// 读取语言服务日志尾部，供启动失败时给出可执行的归因提示
    static func languageServerLogTail(lineCount: Int = 120) -> [String] {
        guard let handle = try? FileHandle(forReadingFrom: languageServerLogURL) else { return [] }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return [] }
        let window: UInt64 = 128 * 1024
        let offset = size > window ? size - window : 0
        try? handle.seek(toOffset: offset)
        guard let data = try? handle.readToEnd(), !data.isEmpty else { return [] }
        let text = String(decoding: data, as: UTF8.self)
        return Array(text.split(separator: "\n").suffix(lineCount).map(String.init))
    }

    /// 根据日志尾部分辨「网络不通」还是「未登录」，避免用户对着 no model selected 猜
    static func diagnoseModelReadinessFailure() -> String? {
        let lines = languageServerLogTail()
        guard !lines.isEmpty else { return nil }

        let networkMarkers = ["context deadline exceeded", "i/o timeout", "connection refused", "no such host"]
        let authMarkers = ["not logged into Antigravity", "has_auth_token has_token=false"]

        let hasNetwork = lines.contains { line in networkMarkers.contains { line.contains($0) } }
        let hasAuth = lines.contains { line in authMarkers.contains { line.contains($0) } }

        if hasAuth && hasNetwork {
            return "客户端未登录，且语言服务直连 Google 超时。请先重新登录该账号（登录时需保证代理可用）。"
        }
        if hasAuth {
            return "客户端未登录：钥匙串中没有 AntiGravity 凭证，请在该账号下重新登录。"
        }
        if hasNetwork {
            return "语言服务连不上 Google（context deadline exceeded）。它不读系统代理，只能通过切换器拉起客户端注入 HTTPS_PROXY。"
        }
        return nil
    }

    /// 校验快照是否具备可恢复的完整登录态（先验证，后破坏）
    static func validateSnapshotDirectory(_ dir: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir.path) else {
            throw NSError(
                domain: "AntigravityBridge",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: "找不到账号快照文件"]
            )
        }
        guard fm.fileExists(atPath: dir.appendingPathComponent("app_storage.json").path) else {
            throw NSError(
                domain: "AntigravityBridge",
                code: 422,
                userInfo: [NSLocalizedDescriptionKey: "快照缺少 app_storage.json，无法恢复账号状态"]
            )
        }
        let scopeURL = dir.appendingPathComponent("credential-user-scope")
        guard let scopeData = try? Data(contentsOf: scopeURL), !scopeData.isEmpty else {
            throw missingCredentialError(
                "快照缺少 credential-user-scope，与钥匙串可能不同源，已中止"
            )
        }
        let keychainURL = dir.appendingPathComponent(keychainFileName)
        guard let data = try? Data(contentsOf: keychainURL), !data.isEmpty else {
            throw missingCredentialError(
                "快照缺少钥匙串凭证，切过去只会得到未登录状态，已中止"
            )
        }
    }

    /// 原子恢复指定快照到当前客户端目录（失败时自动还原切换前现场）
    static func restoreSnapshot(from folderName: String) throws {
        let fm = FileManager.default
        let sourceDir = snapshotsRootURL.appendingPathComponent(folderName, isDirectory: true)

        // 先验证来源快照，坏快照一律不碰现场
        try validateSnapshotDirectory(sourceDir)

        let recoveryName = "_auto_recovery_\(UUID().uuidString)"
        let recoveryCaptured = (try? captureCurrentSnapshot(
            to: recoveryName,
            allowMissingCredential: true
        )) != nil
        let recoveryDir = snapshotsRootURL.appendingPathComponent(recoveryName, isDirectory: true)

        do {
            try applySnapshotDirectory(sourceDir, skipValidation: true)
            try? fm.removeItem(at: recoveryDir)
        } catch {
            // 回滚用的是切换前现场原样，跳过完整性校验
            if recoveryCaptured {
                try? applySnapshotDirectory(recoveryDir, skipValidation: true)
            }
            try? fm.removeItem(at: recoveryDir)
            throw error
        }
    }

    /// 清理当前客户端登录态，以便拉起干净的官方客户端登录界面（保留 app_storage.json 中的引导完成标记，避免弹出下载 IDE 向导）
    static func clearLiveAuthForDirectLogin() {
        let fm = FileManager.default
        for itemName in authItemNames where itemName != "app_storage.json" {
            let dst = antigravitySupportURL.appendingPathComponent(itemName)
            try? fm.removeItem(at: dst)
        }
        stripLoginKeysFromAppStorage()
        KeychainService.clearCredential()
    }

    private static func stripLoginKeysFromAppStorage() {
        let storageURL = antigravitySupportURL.appendingPathComponent("app_storage.json")
        guard let data = try? Data(contentsOf: storageURL),
              var json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }
        json.removeValue(forKey: "agy.onboarding.lastLoginUsername")
        json.removeValue(forKey: "agy.onboarding.lastLoginIsGcpTos")
        if let updated = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted]) {
            try? updated.write(to: storageURL, options: .atomic)
        }
    }

    private static func applySnapshotDirectory(_ sourceDir: URL, skipValidation: Bool = false) throws {
        if !skipValidation {
            try validateSnapshotDirectory(sourceDir)
        }

        let fm = FileManager.default
        let keychainURL = sourceDir.appendingPathComponent(keychainFileName)

        // 钥匙串先写，写不进去就直接失败，此时现场一个字节都还没动
        if fm.fileExists(atPath: keychainURL.path) {
            let kcData = try Data(contentsOf: keychainURL)
            guard !kcData.isEmpty else {
                throw missingCredentialError("快照钥匙串内容为空")
            }
            try KeychainService.restoreCredentialData(kcData)
        } else {
            // 快照没有凭证时绝不清空现场，宁可保留现状等用户重新登录
            throw missingCredentialError("快照缺少钥匙串凭证，已保留当前登录态不变")
        }

        try fm.createDirectory(at: antigravitySupportURL, withIntermediateDirectories: true)

        for itemName in authItemNames {
            let src = sourceDir.appendingPathComponent(itemName)
            // 快照里没有的项保留现场，不主动删除
            guard fm.fileExists(atPath: src.path) else { continue }

            let dst = antigravitySupportURL.appendingPathComponent(itemName)
            if fm.fileExists(atPath: dst.path) {
                try fm.removeItem(at: dst)
            }
            try fm.copyItem(at: src, to: dst)
        }
    }
}
