import AppKit
import Foundation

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
        _ = try await NSWorkspace.shared.openApplication(at: antigravityAppURL, configuration: config)
    }

    /// 将当前活跃客户端的认证状态保存至指定快照目录
    static func captureCurrentSnapshot(to folderName: String) throws {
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

        if let kcData = KeychainService.exportCredentialData() {
            let kcFile = stagingDir.appendingPathComponent(keychainFileName)
            try kcData.write(to: kcFile, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: kcFile.path)
        }

        if fm.fileExists(atPath: targetDir.path) {
            try fm.removeItem(at: targetDir)
        }
        try fm.moveItem(at: stagingDir, to: targetDir)
    }

    /// 原子恢复指定快照到当前客户端目录（失败时自动还原切换前现场）
    static func restoreSnapshot(from folderName: String) throws {
        let fm = FileManager.default
        let sourceDir = snapshotsRootURL.appendingPathComponent(folderName, isDirectory: true)
        guard fm.fileExists(atPath: sourceDir.path) else {
            throw NSError(
                domain: "AntigravityBridge",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: "找不到账号快照文件"]
            )
        }

        let recoveryName = "_auto_recovery_\(UUID().uuidString)"
        try? captureCurrentSnapshot(to: recoveryName)
        let recoveryDir = snapshotsRootURL.appendingPathComponent(recoveryName, isDirectory: true)

        do {
            try applySnapshotDirectory(sourceDir)
            try? fm.removeItem(at: recoveryDir)
        } catch {
            // 静默自动恢复原账号状态
            try? applySnapshotDirectory(recoveryDir)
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

    private static func applySnapshotDirectory(_ sourceDir: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: antigravitySupportURL, withIntermediateDirectories: true)

        for itemName in authItemNames {
            let dst = antigravitySupportURL.appendingPathComponent(itemName)
            if fm.fileExists(atPath: dst.path) {
                try fm.removeItem(at: dst)
            }
            let src = sourceDir.appendingPathComponent(itemName)
            if fm.fileExists(atPath: src.path) {
                try fm.copyItem(at: src, to: dst)
            }
        }

        let kcFile = sourceDir.appendingPathComponent(keychainFileName)
        if fm.fileExists(atPath: kcFile.path), let kcData = try? Data(contentsOf: kcFile) {
            try KeychainService.restoreCredentialData(kcData)
        } else {
            KeychainService.clearCredential()
        }
    }
}
