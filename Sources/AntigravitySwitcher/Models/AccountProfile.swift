import Foundation

/// 单个模型池的实时配额信息
struct ModelPoolQuota: Codable, Hashable, Sendable, Identifiable {
    var id: String { label }
    let label: String
    let remainingPercent: Int
    let resetText: String
    let resetTimeISO: String?
}

/// 账号的最近一次配额快照（直接映射 AntiGravity 本地接口真实返回的各模型池与 Credits）
struct QuotaSnapshot: Codable, Hashable, Sendable {
    var tierDisplayName: String
    var availablePromptCredits: Int?
    var modelPools: [ModelPoolQuota]
    var syncedAt: Date

    var visibleModelPools: [ModelPoolQuota] {
        modelPools.filter { pool in
            !pool.label.localizedCaseInsensitiveContains("claude")
                && !pool.label.localizedCaseInsensitiveContains("gpt")
        }
    }

    var primaryRemainingPercent: Int {
        visibleModelPools.first?.remainingPercent ?? 100
    }

    var isStale: Bool {
        Date().timeIntervalSince(syncedAt) > 300
    }
}

/// 本地保存的 AntiGravity 账号档案（顺序固定）
struct AccountProfile: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    var email: String
    var alias: String
    var tier: String
    var snapshotFolderName: String
    var quota: QuotaSnapshot?
    var createdAt: Date
    var memo: String? = nil

    var hasMemo: Bool {
        !(memo?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }
}

enum SwitchPhase: Equatable, Sendable {
    case idle
    case busy(title: String, stepText: String, currentStep: Int, totalSteps: Int)
    case waitingForOfficialLogin
}
