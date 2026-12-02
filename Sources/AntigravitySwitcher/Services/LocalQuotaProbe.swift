import Darwin
import Foundation

struct ProbedUserStatus: Sendable {
    let email: String
    let displayName: String
    let tier: String
    let quota: QuotaSnapshot
}

/// 通过本地 daemon hub_*.json 探测正在运行的 AntiGravity 语言服务状态
enum LocalQuotaProbe {
    private struct HubDiscovery: Decodable {
        let pid: Int32
        let httpPort: Int
        let csrfToken: String
    }

    private struct GetUserStatusResponse: Decodable {
        let userStatus: UserStatusPayload?
    }

    private struct UserStatusPayload: Decodable {
        let name: String?
        let email: String?
        let userTier: UserTierPayload?
        let planStatus: PlanStatusPayload?
        let cascadeModelConfigData: CascadeModelConfigData?
    }

    private struct UserTierPayload: Decodable {
        let id: String?
        let name: String?
    }

    private struct PlanStatusPayload: Decodable {
        let planInfo: PlanInfoPayload?
        let availablePromptCredits: Int?
    }

    private struct PlanInfoPayload: Decodable {
        let planName: String?
    }

    private struct CascadeModelConfigData: Decodable {
        let clientModelConfigs: [ClientModelConfig]?
    }

    private struct ClientModelConfig: Decodable {
        let label: String?
        let quotaInfo: RawQuotaInfo?
    }

    private struct RawQuotaInfo: Decodable {
        let remainingFraction: Double?
        let resetTime: String?
    }

    static func probeActiveAccount() async -> ProbedUserStatus? {
        let daemonDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini/antigravity/daemon", isDirectory: true)

        guard let files = try? FileManager.default.contentsOfDirectory(
            at: daemonDir,
            includingPropertiesForKeys: nil
        ) else {
            return nil
        }

        let hubFiles = files
            .filter { $0.lastPathComponent.hasPrefix("hub_") && $0.pathExtension == "json" }

        for fileURL in hubFiles {
            guard let data = try? Data(contentsOf: fileURL),
                  let hub = try? JSONDecoder().decode(HubDiscovery.self, from: data),
                  kill(hub.pid, 0) == 0 else {
                continue
            }

            if let probed = await fetchStatus(port: hub.httpPort, csrfToken: hub.csrfToken) {
                return probed
            }
        }
        return nil
    }

    private static func fetchStatus(port: Int, csrfToken: String) async -> ProbedUserStatus? {
        guard let url = URL(string: "http://127.0.0.1:\(port)/exa.language_server_pb.LanguageServerService/GetUserStatus") else {
            return nil
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 2.5
        request.httpBody = Data("{}".utf8)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        request.setValue(csrfToken, forHTTPHeaderField: "x-codeium-csrf-token")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse,
                  (200..<300).contains(httpResponse.statusCode) else {
                return nil
            }
            let decoded = try JSONDecoder().decode(GetUserStatusResponse.self, from: data)
            guard let status = decoded.userStatus,
                  let email = status.email, !email.isEmpty else {
                return nil
            }
            return buildProbedStatus(from: status, email: email)
        } catch {
            return nil
        }
    }

    private static func buildProbedStatus(from status: UserStatusPayload, email: String) -> ProbedUserStatus {
        let configs = status.cascadeModelConfigData?.clientModelConfigs ?? []
        var groupedPools: [String: (pct: Int, resetISO: String?)] = [:]

        for cfg in configs {
            guard let label = cfg.label, let qi = cfg.quotaInfo else {
                continue
            }
            if isHiddenPoolLabel(label) {
                continue
            }
            // proto3 JSON 会省略为 0 的数值字段；若存在 resetTime 但无 remainingFraction，表示已耗尽 (0%)
            let fraction: Double
            if let f = qi.remainingFraction {
                fraction = f
            } else if qi.resetTime != nil {
                fraction = 0.0
            } else {
                continue
            }
            let poolKey = poolGroupName(for: label)
            let pct = max(0, min(100, Int((fraction * 100.0).rounded())))
            if let existing = groupedPools[poolKey] {
                if pct < existing.pct {
                    groupedPools[poolKey] = (pct, qi.resetTime)
                }
            } else {
                groupedPools[poolKey] = (pct, qi.resetTime)
            }
        }

        // 固定展示顺序：Gemini / Orchestrator 池 在前
        let orderedKeys = groupedPools.keys.sorted { lhs, rhs in
            if lhs.contains("Gemini") != rhs.contains("Gemini") {
                return lhs.contains("Gemini")
            }
            return lhs < rhs
        }

        let sortedPools = orderedKeys.compactMap { key -> ModelPoolQuota? in
            guard let val = groupedPools[key] else { return nil }
            return ModelPoolQuota(
                label: key,
                remainingPercent: val.pct,
                resetText: formatResetTime(val.resetISO, remaining: val.pct),
                resetTimeISO: val.resetISO
            )
        }

        let tierShort = parseTierShortName(userTier: status.userTier, fallbackPlanName: status.planStatus?.planInfo?.planName)
        let tierFull = status.userTier?.name ?? tierShort
        let quota = QuotaSnapshot(
            tierDisplayName: tierFull,
            availablePromptCredits: status.planStatus?.availablePromptCredits,
            modelPools: sortedPools,
            syncedAt: Date()
        )

        return ProbedUserStatus(
            email: email,
            displayName: status.name ?? email,
            tier: tierShort,
            quota: quota
        )
    }

    private static func parseTierShortName(userTier: UserTierPayload?, fallbackPlanName: String?) -> String {
        let id = userTier?.id?.lowercased() ?? ""
        let name = userTier?.name?.lowercased() ?? ""
        if id.contains("ultra") || name.contains("ultra") {
            return "Ultra"
        }
        if id.contains("pro") || name.contains("pro") {
            return "Pro"
        }
        if id.contains("free") || name.contains("starter") || name.contains("plus") {
            return "Free/Plus"
        }
        return fallbackPlanName ?? "Free"
    }

    private static func isHiddenPoolLabel(_ label: String) -> Bool {
        label.localizedCaseInsensitiveContains("claude")
            || label.localizedCaseInsensitiveContains("gpt")
    }

    private static func poolGroupName(for label: String) -> String {
        if label.localizedCaseInsensitiveContains("gemini")
            || label.localizedCaseInsensitiveContains("orchestrator") {
            return "Gemini / Orchestrator 池"
        }
        return label.components(separatedBy: " (").first ?? label
    }

    private static func formatResetTime(_ isoString: String?, remaining: Int) -> String {
        if remaining >= 100 {
            return "满额可用"
        }
        guard let isoString else {
            return "等待刷新"
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var targetDate = formatter.date(from: isoString)
        if targetDate == nil {
            formatter.formatOptions = [.withInternetDateTime]
            targetDate = formatter.date(from: isoString)
        }
        guard let resetDate = targetDate else {
            return "等待刷新"
        }
        let interval = resetDate.timeIntervalSinceNow
        if interval <= 0 {
            return "即将重置"
        }
        let isWeeklyConstrained = interval > (5 * 3600 + 300)
        let windowPrefix = isWeeklyConstrained ? "周额度 · " : "5小时窗口 · "

        let totalMinutes = Int(interval / 60)
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours >= 24 {
            let days = hours / 24
            let remHours = hours % 24
            if remHours > 0 {
                return "\(windowPrefix)\(days)天\(remHours)h 后重置"
            }
            return "\(windowPrefix)\(days)天后重置"
        }
        if hours > 0 {
            return "\(windowPrefix)\(hours)h \(minutes)m 后重置"
        }
        return "\(windowPrefix)\(max(1, minutes))m 后重置"
    }
}
