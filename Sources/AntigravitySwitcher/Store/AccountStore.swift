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

        // 自动收录当前正在使用的账号（新快照目录不会覆盖任何既有备份，允许无凭证收录）
        let folderName = "snap_\(UUID().uuidString.prefix(8))"
        do {
            try AntigravityBridge.captureCurrentSnapshot(to: folderName, allowMissingCredential: true)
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
        let phaseTitle = "正在切换至 \(target.email)"
        statusMessage = nil
        var notice: String?

        do {
            switchPhase = .busy(title: phaseTitle, stepText: "正在退出 AntiGravity...", currentStep: 1, totalSteps: 5)
            await AntigravityBridge.terminateAntigravityIfRunning()

            if let current = activeAccount {
                switchPhase = .busy(title: phaseTitle, stepText: "正在保存当前账号状态...", currentStep: 2, totalSteps: 5)
                do {
                    try AntigravityBridge.captureCurrentSnapshot(
                        to: current.snapshotFolderName,
                        expectedEmail: current.email
                    )
                } catch {
                    // 当前账号已掉登录或现场已手动换号时跳过覆盖原快照，不阻断切走
                    notice = "原账号快照未覆盖：\(error.localizedDescription)"
                }
            }

            switchPhase = .busy(title: phaseTitle, stepText: "正在写入目标账号快照与凭据...", currentStep: 3, totalSteps: 5)
            try AntigravityBridge.restoreSnapshot(from: target.snapshotFolderName)

            activeAccountID = target.id
            selectedAccountID = target.id
            saveToDisk()

            switchPhase = .busy(title: phaseTitle, stepText: "正在启动 AntiGravity...", currentStep: 4, totalSteps: 5)
            try await AntigravityBridge.launchAntigravity()

            switchPhase = .busy(title: phaseTitle, stepText: "正在等待模型与额度服务就绪...", currentStep: 5, totalSteps: 5)
            let readyProbed = await waitForModelReadiness(expectedEmail: target.email)
            if let readyProbed {
                applyProbedStatus(readyProbed, toAccountID: target.id)
                statusMessage = notice
            } else {
                let reason = AntigravityBridge.diagnoseModelReadinessFailure()
                statusMessage = reason ?? "AntiGravity 已启动，若模型列表未加载可点击「重启客户端」"
                if let notice {
                    statusMessage = "\(notice)\n\(statusMessage ?? "")"
                }
            }

            switchPhase = .idle
        } catch {
            switchPhase = .idle
            statusMessage = "切换失败，已自动保留原账号：\(error.localizedDescription)"
            // 失败时现场已被回滚成原账号，把客户端拉回来，避免留下关着的客户端
            try? await AntigravityBridge.launchAntigravity()
        }
    }

    /// 启动官方客户端直接登录新账号
    func beginDirectLogin() async {
        guard switchPhase == .idle else { return }
        let phaseTitle = "正在准备官方登录"
        statusMessage = nil
        var notice: String?

        do {
            switchPhase = .busy(title: phaseTitle, stepText: "正在退出当前 AntiGravity...", currentStep: 1, totalSteps: 4)
            await AntigravityBridge.terminateAntigravityIfRunning()

            if let current = activeAccount {
                switchPhase = .busy(title: phaseTitle, stepText: "正在保存当前账号快照...", currentStep: 2, totalSteps: 4)
                do {
                    try AntigravityBridge.captureCurrentSnapshot(
                        to: current.snapshotFolderName,
                        expectedEmail: current.email
                    )
                } catch {
                    // 本来就要重登，保存不了也继续，只是提醒用户原快照没有被覆盖
                    notice = "原快照保持不变：\(error.localizedDescription)"
                }
            }

            switchPhase = .busy(title: phaseTitle, stepText: "正在清理本地登录态...", currentStep: 3, totalSteps: 4)
            AntigravityBridge.clearLiveAuthForDirectLogin()

            switchPhase = .busy(title: phaseTitle, stepText: "正在拉起干净的官方客户端...", currentStep: 4, totalSteps: 4)
            try await AntigravityBridge.launchAntigravity()

            statusMessage = notice
            switchPhase = .waitingForOfficialLogin
            startWatchingForNewLogin()
        } catch {
            switchPhase = .idle
            statusMessage = "启动官方登录失败：\(error.localizedDescription)"
            try? await AntigravityBridge.launchAntigravity()
        }
    }

    func cancelDirectLogin() async {
        loginWatchTask?.cancel()
        loginWatchTask = nil

        if let current = activeAccount {
            let phaseTitle = "正在恢复原账号"
            switchPhase = .busy(title: phaseTitle, stepText: "正在退出官方客户端...", currentStep: 1, totalSteps: 3)
            await AntigravityBridge.terminateAntigravityIfRunning()

            switchPhase = .busy(title: phaseTitle, stepText: "正在恢复 \(current.email)...", currentStep: 2, totalSteps: 3)
            try? AntigravityBridge.restoreSnapshot(from: current.snapshotFolderName)

            switchPhase = .busy(title: phaseTitle, stepText: "正在启动 AntiGravity...", currentStep: 3, totalSteps: 3)
            try? await AntigravityBridge.launchAntigravity()
        }
        switchPhase = .idle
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

    /// 一键重启 AntiGravity 客户端，用于恢复语言服务未加载 Token 或卡死状态
    func restartAntigravity() async {
        guard switchPhase == .idle else { return }
        let phaseTitle = "正在重启 AntiGravity"
        statusMessage = nil

        do {
            switchPhase = .busy(title: phaseTitle, stepText: "正在退出 AntiGravity...", currentStep: 1, totalSteps: 3)
            await AntigravityBridge.terminateAntigravityIfRunning()

            switchPhase = .busy(title: phaseTitle, stepText: "正在重新启动 AntiGravity...", currentStep: 2, totalSteps: 3)
            try await AntigravityBridge.launchAntigravity()

            switchPhase = .busy(title: phaseTitle, stepText: "正在等待模型与额度服务就绪...", currentStep: 3, totalSteps: 3)
            if let readyProbed = await waitForModelReadiness(expectedEmail: activeAccount?.email) {
                if let activeID = activeAccountID {
                    applyProbedStatus(readyProbed, toAccountID: activeID)
                }
            } else if let reason = AntigravityBridge.diagnoseModelReadinessFailure() {
                statusMessage = reason
            }
            switchPhase = .idle
        } catch {
            switchPhase = .idle
            statusMessage = "重启 AntiGravity 失败：\(error.localizedDescription)"
        }
    }

    private func startWatchingForNewLogin() {
        loginWatchTask?.cancel()
        loginWatchTask = Task {
            // 清理现场并重启客户端后，先确认过未登录状态，再捕获任意有效登录（支持同邮箱重登）
            var sawUnauthenticated = false
            while !Task.isCancelled && switchPhase == .waitingForOfficialLogin {
                try? await Task.sleep(for: .seconds(2))
                if let probed = await LocalQuotaProbe.probeActiveAccount() {
                    if sawUnauthenticated {
                        await finalizeNewLogin(email: probed.email, probed: probed)
                        break
                    }
                } else {
                    sawUnauthenticated = true
                }
            }
        }
    }

    private func finalizeNewLogin(email: String, probed: ProbedUserStatus?) async {
        loginWatchTask?.cancel()
        loginWatchTask = nil

        let phaseTitle = "正在校准新账号 \(email)"
        switchPhase = .busy(title: phaseTitle, stepText: "正在登记账号并重启客户端以加载模型...", currentStep: 1, totalSteps: 4)

        let accountID: UUID
        let folderName: String
        if let existingIdx = accounts.firstIndex(where: { $0.email.caseInsensitiveCompare(email) == .orderedSame }) {
            accountID = accounts[existingIdx].id
            folderName = accounts[existingIdx].snapshotFolderName
            accounts[existingIdx].tier = probed?.tier ?? accounts[existingIdx].tier
            accounts[existingIdx].quota = probed?.quota ?? accounts[existingIdx].quota
            activeAccountID = accountID
            selectedAccountID = accountID
        } else {
            folderName = "snap_\(UUID().uuidString.prefix(8))"
            let newProfile = AccountProfile(
                id: UUID(),
                email: email,
                alias: email.components(separatedBy: "@").first ?? email,
                tier: probed?.tier ?? "Pro",
                snapshotFolderName: folderName,
                quota: probed?.quota,
                createdAt: Date()
            )
            accountID = newProfile.id
            accounts.append(newProfile)
            activeAccountID = accountID
            selectedAccountID = accountID
        }

        // 先优雅退出客户端再抓快照并重启，治本解决刚登录完 Language Server 报未登录、模型选不了的问题
        switchPhase = .busy(title: phaseTitle, stepText: "正在退出客户端确保凭据完整落盘...", currentStep: 2, totalSteps: 4)
        await AntigravityBridge.terminateAntigravityIfRunning()
        do {
            try AntigravityBridge.captureCurrentSnapshot(to: folderName)
        } catch {
            statusMessage = "新账号快照未保存：\(error.localizedDescription)"
        }
        saveToDisk()

        switchPhase = .busy(title: phaseTitle, stepText: "正在重启 AntiGravity 以初始化模型...", currentStep: 3, totalSteps: 4)
        do {
            try await AntigravityBridge.launchAntigravity()
            switchPhase = .busy(title: phaseTitle, stepText: "正在等待模型列表与额度就绪...", currentStep: 4, totalSteps: 4)
            if let readyProbed = await waitForModelReadiness(expectedEmail: email) {
                applyProbedStatus(readyProbed, toAccountID: accountID)
            } else if let reason = AntigravityBridge.diagnoseModelReadinessFailure() {
                statusMessage = reason
            }
        } catch {
            statusMessage = "账号已保存，但重启客户端失败：\(error.localizedDescription)"
        }

        switchPhase = .idle
    }

    private func waitForModelReadiness(expectedEmail: String?) async -> ProbedUserStatus? {
        for _ in 0..<10 {
            try? await Task.sleep(for: .seconds(1.5))
            if let probed = await LocalQuotaProbe.probeActiveAccount() {
                if let expectedEmail,
                   probed.email.caseInsensitiveCompare(expectedEmail) != .orderedSame {
                    continue
                }
                if !probed.quota.modelPools.isEmpty {
                    return probed
                }
            }
        }
        return await LocalQuotaProbe.probeActiveAccount()
    }

    private func applyProbedStatus(_ probed: ProbedUserStatus, toAccountID id: UUID) {
        if let idx = accounts.firstIndex(where: { $0.id == id }) {
            accounts[idx].tier = probed.tier
            accounts[idx].quota = probed.quota
            saveToDisk()
        }
    }

    func updateAlias(for id: UUID, alias: String) {
        guard let idx = accounts.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        accounts[idx].alias = trimmed.isEmpty ? accounts[idx].email : trimmed
        saveToDisk()
    }

    func updateMemo(for id: UUID, memo: String) {
        guard let idx = accounts.firstIndex(where: { $0.id == id }) else { return }
        if memo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            accounts[idx].memo = nil
        } else {
            accounts[idx].memo = memo
        }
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
