import Foundation
import Observation

@Observable
@MainActor
final class AccountStore {
    var accounts: [AccountProfile] = []
    var activeAccountID: UUID?
    var selectedAccountID: UUID?
    var switchPhase: SwitchPhase = .idle
    var statusMessage: String?
    var isRefreshingQuota = false

    private var refreshTask: Task<Void, Never>?
    private var loginWatchTask: Task<Void, Never>?

    private var storeFileURL: URL {
        AntigravityBridge.switcherSupportURL.appendingPathComponent("accounts.json")
    }

    init() {
        loadFromDisk()
        startPeriodicRefresh()
        Task {
            await bootstrapCurrentAccountIfNeeded()
        }
    }

    var activeAccount: AccountProfile? {
        accounts.first { $0.id == activeAccountID }
    }

    /// 首次启动或尚未收录当前客户端账号时，自动导入当前登录态
    func bootstrapCurrentAccountIfNeeded() async {
        let probed = await LocalQuotaProbe.probeActiveAccount()
        let detectedEmail = probed?.email ?? AntigravityBridge.readLastLoginUsernameFromStorage()

        guard let email = detectedEmail, !email.isEmpty else {
            return
        }

        if let existingIndex = accounts.firstIndex(where: { $0.email.caseInsensitiveCompare(email) == .orderedSame }) {
            activeAccountID = accounts[existingIndex].id
            if selectedAccountID == nil {
                selectedAccountID = accounts[existingIndex].id
            }
            if let probed {
                accounts[existingIndex].tier = probed.tier
                accounts[existingIndex].quota = probed.quota
            }
            saveToDisk()
            return
        }

        // 自动收录当前正在使用的账号
        let folderName = "snap_\(UUID().uuidString.prefix(8))"
        do {
            try AntigravityBridge.captureCurrentSnapshot(to: folderName)
            let newProfile = AccountProfile(
                id: UUID(),
                email: email,
                alias: email.components(separatedBy: "@").first ?? email,
                tier: probed?.tier ?? "Pro",
                snapshotFolderName: folderName,
                quota: probed?.quota,
                createdAt: Date()
            )
            accounts.append(newProfile)
            activeAccountID = newProfile.id
            selectedAccountID = newProfile.id
            saveToDisk()
        } catch {
            statusMessage = "初始化当前账号快照失败：\(error.localizedDescription)"
        }
    }

    /// 刷新当前激活账号的本地运行时额度
    func refreshActiveQuota() async {
        guard !isRefreshingQuota else { return }
        isRefreshingQuota = true
        defer { isRefreshingQuota = false }

        guard let probed = await LocalQuotaProbe.probeActiveAccount() else {
            return
        }

        if let idx = accounts.firstIndex(where: { $0.email.caseInsensitiveCompare(probed.email) == .orderedSame }) {
            accounts[idx].tier = probed.tier
            accounts[idx].quota = probed.quota
            activeAccountID = accounts[idx].id
            saveToDisk()
        }
    }

    /// 模式 A 一键切号（保持列表顺序绝对不变）
    func switchToAccount(_ targetID: UUID) async {
        guard switchPhase == .idle else { return }
        guard targetID != activeAccountID else { return }
        guard let targetIndex = accounts.firstIndex(where: { $0.id == targetID }) else { return }

        let target = accounts[targetIndex]
        statusMessage = nil

        do {
            switchPhase = .switching(targetEmail: target.email, stepText: "正在退出 AntiGravity...")
            await AntigravityBridge.terminateAntigravityIfRunning()

            if let current = activeAccount {
                switchPhase = .switching(targetEmail: target.email, stepText: "正在保存当前账号状态...")
                try AntigravityBridge.captureCurrentSnapshot(to: current.snapshotFolderName)
            }

            switchPhase = .switching(targetEmail: target.email, stepText: "正在切换目标账号...")
            try AntigravityBridge.restoreSnapshot(from: target.snapshotFolderName)

            activeAccountID = target.id
            selectedAccountID = target.id
            saveToDisk()

            switchPhase = .switching(targetEmail: target.email, stepText: "正在启动 AntiGravity...")
            try await AntigravityBridge.launchAntigravity()

            switchPhase = .idle

            // 等待语言服务就绪后自动刷新一次新账号额度
            Task {
                for _ in 0..<8 {
                    try? await Task.sleep(for: .seconds(1.5))
                    if let probed = await LocalQuotaProbe.probeActiveAccount(),
                       probed.email.caseInsensitiveCompare(target.email) == .orderedSame {
                        await refreshActiveQuota()
                        break
                    }
                }
            }
        } catch {
            switchPhase = .idle
            statusMessage = "切换失败，已自动保留原账号：\(error.localizedDescription)"
        }
    }

    /// 启动官方客户端直接登录新账号
    func beginDirectLogin() async {
        guard switchPhase == .idle else { return }
        statusMessage = nil

        do {
            if let current = activeAccount {
                try AntigravityBridge.captureCurrentSnapshot(to: current.snapshotFolderName)
            }
            await AntigravityBridge.terminateAntigravityIfRunning()
            AntigravityBridge.clearLiveAuthForDirectLogin()
            try await AntigravityBridge.launchAntigravity()

            switchPhase = .waitingForOfficialLogin
            startWatchingForNewLogin()
        } catch {
            switchPhase = .idle
            statusMessage = "启动官方登录失败：\(error.localizedDescription)"
        }
    }

    func cancelDirectLogin() async {
        loginWatchTask?.cancel()
        loginWatchTask = nil
        switchPhase = .idle

        // 恢复原激活账号
        if let current = activeAccount {
            await AntigravityBridge.terminateAntigravityIfRunning()
            try? AntigravityBridge.restoreSnapshot(from: current.snapshotFolderName)
            try? await AntigravityBridge.launchAntigravity()
        }
    }

    func completeDirectLoginManually() async {
        let probed = await LocalQuotaProbe.probeActiveAccount()
        let email = probed?.email ?? AntigravityBridge.readLastLoginUsernameFromStorage()

        guard let email, !email.isEmpty else {
            statusMessage = "暂未检测到新登录的账号，请先在 AntiGravity 中完成登录"
            return
        }

        await finalizeNewLogin(email: email, probed: probed)
    }

    private func startWatchingForNewLogin() {
        loginWatchTask?.cancel()
        loginWatchTask = Task {
            let previousEmail = activeAccount?.email.lowercased()
            while !Task.isCancelled && switchPhase == .waitingForOfficialLogin {
                try? await Task.sleep(for: .seconds(2))
                if let probed = await LocalQuotaProbe.probeActiveAccount() {
                    if probed.email.lowercased() != previousEmail {
                        await finalizeNewLogin(email: probed.email, probed: probed)
                        break
                    }
                }
            }
        }
    }

    private func finalizeNewLogin(email: String, probed: ProbedUserStatus?) async {
        loginWatchTask?.cancel()
        loginWatchTask = nil

        let folderName: String
        if let existingIdx = accounts.firstIndex(where: { $0.email.caseInsensitiveCompare(email) == .orderedSame }) {
            folderName = accounts[existingIdx].snapshotFolderName
            try? AntigravityBridge.captureCurrentSnapshot(to: folderName)
            accounts[existingIdx].tier = probed?.tier ?? accounts[existingIdx].tier
            accounts[existingIdx].quota = probed?.quota ?? accounts[existingIdx].quota
            activeAccountID = accounts[existingIdx].id
            selectedAccountID = accounts[existingIdx].id
        } else {
            folderName = "snap_\(UUID().uuidString.prefix(8))"
            try? AntigravityBridge.captureCurrentSnapshot(to: folderName)
            let newProfile = AccountProfile(
                id: UUID(),
                email: email,
                alias: email.components(separatedBy: "@").first ?? email,
                tier: probed?.tier ?? "Pro",
                snapshotFolderName: folderName,
                quota: probed?.quota,
                createdAt: Date()
            )
            accounts.append(newProfile)
            activeAccountID = newProfile.id
            selectedAccountID = newProfile.id
        }

        saveToDisk()
        switchPhase = .idle
    }

    func updateAlias(for id: UUID, alias: String) {
        guard let idx = accounts.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        accounts[idx].alias = trimmed.isEmpty ? accounts[idx].email : trimmed
        saveToDisk()
    }

    func removeAccount(_ id: UUID) {
        guard id != activeAccountID else { return }
        guard let idx = accounts.firstIndex(where: { $0.id == id }) else { return }
        let removed = accounts.remove(at: idx)
        let snapDir = AntigravityBridge.snapshotsRootURL.appendingPathComponent(removed.snapshotFolderName)
        try? FileManager.default.removeItem(at: snapDir)
        if selectedAccountID == id {
            selectedAccountID = activeAccountID ?? accounts.first?.id
        }
        saveToDisk()
    }

    private func startPeriodicRefresh() {
        refreshTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                if switchPhase == .idle {
                    await refreshActiveQuota()
                }
            }
        }
    }

    private struct PersistedStore: Codable {
        let accounts: [AccountProfile]
        let activeAccountID: UUID?
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: storeFileURL),
              let decoded = try? JSONDecoder().decode(PersistedStore.self, from: data) else {
            return
        }
        self.accounts = decoded.accounts
        self.activeAccountID = decoded.activeAccountID
        self.selectedAccountID = decoded.activeAccountID ?? decoded.accounts.first?.id
    }

    private func saveToDisk() {
        do {
            try FileManager.default.createDirectory(
                at: AntigravityBridge.switcherSupportURL,
                withIntermediateDirectories: true
            )
            let payload = PersistedStore(accounts: accounts, activeAccountID: activeAccountID)
            let data = try JSONEncoder().encode(payload)
            try data.write(to: storeFileURL, options: .atomic)
        } catch {
            statusMessage = "保存账号列表失败：\(error.localizedDescription)"
        }
    }
}
