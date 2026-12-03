import AppKit
import SwiftUI

struct MainWindowView: View {
    @Bindable var store: AccountStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var editingAliasAccount: AccountProfile?
    @State private var aliasDraft = ""
    @State private var editingMemoAccount: AccountProfile?
    @State private var memoDraft = ""
    @State private var memoCopied = false

    var body: some View {
        ZStack {
            ZenPalette.surface(for: colorScheme)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                headerBar
                Divider().opacity(0.5)

                if let msg = store.statusMessage {
                    Text(msg)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.12))
                }

                if store.accounts.isEmpty {
                    emptyStateView
                } else {
                    ScrollView {
                        VStack(spacing: 12) {
                            ForEach(store.accounts) { account in
                                accountCard(account)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                    }
                }
            }

            if store.switchPhase != .idle {
                phaseOverlay
            }
        }
        .frame(minWidth: 460, minHeight: 420)
        .sheet(item: $editingAliasAccount) { account in
            VStack(alignment: .leading, spacing: 14) {
                Text("修改账号备注")
                    .font(.system(size: 14, weight: .semibold))
                Text(account.email)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                TextField("备注名称", text: $aliasDraft)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Spacer()
                    Button("取消") {
                        editingAliasAccount = nil
                    }
                    Button("保存") {
                        store.updateAlias(for: account.id, alias: aliasDraft)
                        editingAliasAccount = nil
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(20)
            .frame(width: 320)
        }
        .sheet(item: $editingMemoAccount) { account in
            memoSheet(for: account)
        }
    }

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("AntiGravity 账号列表")
                    .font(.system(size: 15, weight: .semibold))
                Text("每 60 秒自动探测当前账号 · 顺序固定")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 8) {
                Button {
                    Task { await store.restartAntigravity() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "power")
                            .font(.system(size: 10, weight: .medium))
                        Text("重启客户端")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.07), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("重启 AntiGravity 客户端（会带上系统代理环境变量，模型列表异常时点它）")

                Button {
                    Task { await store.refreshActiveQuota() }
                } label: {
                    HStack(spacing: 5) {
                        if store.isRefreshingQuota {
                            ProgressView()
                                .controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10, weight: .medium))
                        }
                        Text("刷新额度")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.07), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(store.isRefreshingQuota)
                .help("立即重新探测当前账号额度")

                Button {
                    Task { await store.beginDirectLogin() }
                } label: {
                    Text("+ 直接登录")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.primary, in: Capsule())
                        .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func accountCard(_ account: AccountProfile) -> some View {
        let isActive = account.id == store.activeAccountID

        return VStack(alignment: .leading, spacing: 12) {
            // 顶部：账号名、等级、邮箱 + 切换/更多操作
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(account.alias)
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                        tierBadge(account.tier)
                    }
                    Text(account.email)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer()

                if isActive {
                    Text("当前使用中")
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.green.opacity(0.15), in: Capsule())
                        .foregroundStyle(.green)
                } else {
                    Button {
                        Task { await store.switchToAccount(account.id) }
                    } label: {
                        Text("切换")
                            .font(.system(size: 11.5, weight: .semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(Color.indigo, in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    memoDraft = account.memo ?? ""
                    memoCopied = false
                    editingMemoAccount = account
                } label: {
                    Image(systemName: account.hasMemo ? "note.text" : "note.text.badge.plus")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(account.hasMemo ? Color.indigo : Color.secondary)
                        .frame(width: 26, height: 26)
                        .background(
                            (account.hasMemo ? Color.indigo.opacity(0.14) : Color.primary.opacity(0.06)),
                            in: Circle()
                        )
                }
                .buttonStyle(.plain)
                .help(account.hasMemo ? "查看或编辑备忘录（已有记录）" : "添加账号备忘录")

                Menu {
                    Button("备忘录") {
                        memoDraft = account.memo ?? ""
                        memoCopied = false
                        editingMemoAccount = account
                    }
                    Button("修改备注") {
                        aliasDraft = account.alias
                        editingAliasAccount = account
                    }
                    if !isActive {
                        Divider()
                        Button("移除账号", role: .destructive) {
                            store.removeAccount(account.id)
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }

            // 配额区块（无进度条，直接显著展示池子、窗口类型、剩余/已用、重置时间）
            if let quota = account.quota, !quota.visibleModelPools.isEmpty {
                VStack(spacing: 8) {
                    ForEach(quota.visibleModelPools) { pool in
                        poolSummaryRow(pool)
                    }
                }
            } else {
                Text("暂无缓存额度数据（切换并启动 AntiGravity 后自动同步）")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(ZenPalette.cardBackground(active: isActive, hovered: false, scheme: colorScheme))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(ZenPalette.cardBorder(active: isActive, hovered: false, scheme: colorScheme), lineWidth: 1)
        )
    }

    @ViewBuilder
    private func poolSummaryRow(_ pool: ModelPoolQuota) -> some View {
        let isWeekly = pool.resetText.hasPrefix("周额度")
        let isFiveHour = pool.resetText.hasPrefix("5小时窗口")
        let windowTag = isWeekly ? "周额度" : (isFiveHour ? "5小时窗口" : "满额可用")
        let tagColor: Color = pool.remainingPercent == 0 ? .red : (isWeekly ? .purple : (isFiveHour ? .indigo : .green))
        let remainColor: Color = pool.remainingPercent == 0 ? .red : (pool.remainingPercent <= 20 ? .orange : .primary)
        let resetDetail: String = {
            if let range = pool.resetText.range(of: " · ") {
                return String(pool.resetText[range.upperBound...])
            }
            return pool.resetText == "满额可用" ? "无需等待重置" : pool.resetText
        }()

        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Text(pool.label)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.primary)

                Text(windowTag)
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .background(tagColor.opacity(0.15), in: Capsule())
                    .foregroundStyle(tagColor)

                Spacer()
            }

            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("剩余 \(pool.remainingPercent)%")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(remainColor)
                    .monospacedDigit()

                Text("已用 \(100 - pool.remainingPercent)%")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()

                Spacer()

                HStack(spacing: 4) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 11, weight: .semibold))
                    Text(resetDetail)
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .foregroundStyle(pool.remainingPercent == 0 ? Color.red : Color.primary.opacity(0.85))
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(pool.remainingPercent == 0 ? Color.red.opacity(0.12) : Color.primary.opacity(0.06))
                )
                .monospacedDigit()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.035))
        )
    }

    @ViewBuilder
    private func tierBadge(_ tier: String) -> some View {
        let isPro = tier.localizedCaseInsensitiveContains("pro") || tier.localizedCaseInsensitiveContains("ultra")
        Text(tier)
            .font(.system(size: 10, weight: .bold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(isPro ? Color.primary : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .stroke(isPro ? Color.clear : Color.secondary.opacity(0.45), lineWidth: 1)
            )
            .foregroundStyle(isPro ? (colorScheme == .dark ? Color.black : Color.white) : .secondary)
    }

    private var emptyStateView: some View {
        VStack(spacing: 8) {
            Spacer()
            Text("暂无账号")
                .font(.system(size: 15, weight: .medium))
            Text("点击右上角「+ 直接登录」添加第一个 AntiGravity 账号")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var phaseOverlay: some View {
        ZStack {
            Color.black.opacity(0.35)
                .ignoresSafeArea()

            VStack(spacing: 12) {
                switch store.switchPhase {
                case .idle:
                    EmptyView()
                case .busy(let title, let stepText, let currentStep, let totalSteps):
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text(title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Text("步骤 \(currentStep)/\(totalSteps)")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    ProgressView(value: Double(currentStep), total: Double(max(1, totalSteps)))
                        .progressViewStyle(.linear)
                    Text(stepText)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                case .waitingForOfficialLogin:
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("请在官方客户端中登录")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    Text("已拉起干净的 AntiGravity 客户端。完成 Google 登录后会自动保存并重启客户端以加载模型。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    HStack(spacing: 10) {
                        Button("取消") {
                            Task { await store.cancelDirectLogin() }
                        }
                        .buttonStyle(.bordered)
                        Button("我已登录完成") {
                            Task { await store.completeDirectLoginManually() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 340)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private func memoSheet(for account: AccountProfile) -> some View {
        let isEmpty = memoDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Image(systemName: "note.text")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.indigo)
                    Text("账号备忘录")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Text(account.alias)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text(account.email)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            ZStack(alignment: .topLeading) {
                TextEditor(text: $memoDraft)
                    .font(.system(size: 12.5, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(8)

                if memoDraft.isEmpty {
                    Text("自由粘贴任意信息（支持换行、--- 分隔等，均原样保存）")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 10)
                        .allowsHitTesting(false)
                }
            }
            .frame(minHeight: 220, maxHeight: 320)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.primary.opacity(0.12), lineWidth: 1)
            )

            HStack(spacing: 8) {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(memoDraft, forType: .string)
                    memoCopied = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: memoCopied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11))
                        Text(memoCopied ? "已复制" : "复制全部")
                    }
                }
                .disabled(isEmpty)

                Button("清空") {
                    memoDraft = ""
                    memoCopied = false
                }
                .disabled(memoDraft.isEmpty)

                Spacer()

                Button("取消") {
                    editingMemoAccount = nil
                }

                Button("保存") {
                    store.updateMemo(for: account.id, memo: memoDraft)
                    editingMemoAccount = nil
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("s", modifiers: .command)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}
