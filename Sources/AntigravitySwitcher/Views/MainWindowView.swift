import SwiftUI

struct MainWindowView: View {
    @Bindable var store: AccountStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var aliasDraft = ""

    private var selectedAccount: AccountProfile? {
        store.accounts.first { $0.id == store.selectedAccountID } ?? store.activeAccount ?? store.accounts.first
    }

    var body: some View {
        ZStack {
            ZenPalette.surface(for: colorScheme)
                .ignoresSafeArea()

            HStack(spacing: 0) {
                sidebarList
                    .frame(width: 288)

                Divider()

                detailPane
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if store.switchPhase != .idle {
                phaseOverlay
            }
        }
        .frame(minWidth: 680, minHeight: 440)
        .onChange(of: store.selectedAccountID) { _, _ in
            aliasDraft = selectedAccount?.alias ?? ""
        }
        .onAppear {
            aliasDraft = selectedAccount?.alias ?? ""
        }
    }

    private var sidebarList: some View {
        VStack(spacing: 12) {
            HStack {
                Text("账号列表")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button {
                    Task { await store.refreshActiveQuota() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                        .frame(width: 24, height: 24)
                        .background(Color.primary.opacity(0.07), in: Circle())
                }
                .buttonStyle(.plain)
                .help("刷新当前账号额度")

                Button {
                    Task { await store.beginDirectLogin() }
                } label: {
                    Text("+ 直接登录")
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.primary, in: Capsule())
                        .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.top, 14)

            ScrollView {
                VStack(spacing: 8) {
                    ForEach(store.accounts) { account in
                        let isSelected = account.id == selectedAccount?.id
                        let isActive = account.id == store.activeAccountID

                        Button {
                            store.selectedAccountID = account.id
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    Text(account.alias)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .lineLimit(1)
                                    Text(account.tier)
                                        .font(.system(size: 10, weight: .semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.indigo.opacity(0.14), in: Capsule())
                                        .foregroundStyle(.indigo)
                                    Spacer()
                                    if isActive {
                                        Circle()
                                            .fill(Color.green)
                                            .frame(width: 7, height: 7)
                                    }
                                }

                                Text(account.email)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)

                                if let quota = account.quota, !quota.modelPools.isEmpty {
                                    VStack(spacing: 7) {
                                        ForEach(quota.modelPools) { pool in
                                            sidebarPoolRow(pool)
                                        }
                                    }
                                    .padding(.top, 2)
                                }
                            }
                            .padding(11)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(ZenPalette.cardBackground(active: isSelected, hovered: false, scheme: colorScheme))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(ZenPalette.cardBorder(active: isSelected, hovered: false, scheme: colorScheme), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
        }
    }

    @ViewBuilder
    private var detailPane: some View {
        if let account = selectedAccount {
            let isActive = account.id == store.activeAccountID
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(account.alias)
                                    .font(.system(size: 18, weight: .semibold))
                                Text(account.tier)
                                    .font(.system(size: 11, weight: .medium))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.indigo.opacity(0.14), in: Capsule())
                                    .foregroundStyle(.indigo)
                            }
                            Text(account.email)
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        if isActive {
                            Text("当前使用中")
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Color.green.opacity(0.15), in: Capsule())
                                .foregroundStyle(.green)
                        } else {
                            Button {
                                Task { await store.switchToAccount(account.id) }
                            } label: {
                                Text("切换至此账号")
                                    .font(.system(size: 12, weight: .medium))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(Color.indigo, in: Capsule())
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    // 各模型池真实额度卡片
                    VStack(alignment: .leading, spacing: 14) {
                        if let quota = account.quota, !quota.modelPools.isEmpty {
                            ForEach(quota.modelPools) { pool in
                                QuotaBarView(
                                    title: pool.label,
                                    remainingPercent: pool.remainingPercent,
                                    resetText: pool.resetText,
                                    barHeight: 8
                                )
                            }

                            Divider().opacity(0.4)
                            HStack {
                                Text("订阅方案：\(quota.tierDisplayName)")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }
                        } else {
                            Text("暂无缓存额度数据。切换到此账号并启动 AntiGravity 后会自动同步。")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(16)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(ZenPalette.cardBackground(active: true, hovered: false, scheme: colorScheme))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(ZenPalette.cardBorder(active: false, hovered: false, scheme: colorScheme), lineWidth: 1)
                    )

                    // 备注编辑与账号管理
                    HStack(spacing: 10) {
                        TextField("账号备注名称", text: $aliasDraft)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 220)
                        Button("保存备注") {
                            store.updateAlias(for: account.id, alias: aliasDraft)
                        }
                        .buttonStyle(.bordered)

                        Spacer()

                        if !isActive {
                            Button("移除账号", role: .destructive) {
                                store.removeAccount(account.id)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                .padding(22)
            }
        } else {
            VStack(spacing: 8) {
                Text("暂无账号")
                    .font(.system(size: 15, weight: .medium))
                Text("点击左上角「+ 直接登录」添加第一个 AntiGravity 账号")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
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
                case .switching(let email, let stepText):
                    ProgressView()
                    Text("正在切换至 \(email)")
                        .font(.system(size: 14, weight: .semibold))
                    Text(stepText)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                case .waitingForOfficialLogin:
                    Text("请在官方客户端中登录")
                        .font(.system(size: 14, weight: .semibold))
                    Text("已拉起干净的 AntiGravity 客户端。完成 Google 登录后会自动捕获并保存。")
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

    private func shortPoolName(_ label: String) -> String {
        if label.contains("Gemini") { return "Gemini" }
        if label.contains("Claude") { return "Claude/GPT" }
        return label
    }

    @ViewBuilder
    private func sidebarPoolRow(_ pool: ModelPoolQuota) -> some View {
        let isWeekly = pool.resetText.hasPrefix("周额度")
        let isFiveHour = pool.resetText.hasPrefix("5小时窗口")
        let windowTag = isWeekly ? "周额度" : (isFiveHour ? "5小时" : "满额")
        let tagColor: Color = pool.remainingPercent == 0 ? .red : (isWeekly ? .purple : (isFiveHour ? .indigo : .green))
        let remainColor: Color = pool.remainingPercent == 0 ? .red : (pool.remainingPercent <= 20 ? .orange : .primary)
        let resetDetail: String = {
            if let range = pool.resetText.range(of: " · ") {
                return String(pool.resetText[range.upperBound...])
            }
            return pool.resetText
        }()

        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(shortPoolName(pool.label))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(windowTag)
                    .font(.system(size: 9.5, weight: .semibold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(tagColor.opacity(0.14), in: Capsule())
                    .foregroundStyle(tagColor)
                Spacer()
                Text("余 \(pool.remainingPercent)%")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(remainColor)
                    .monospacedDigit()
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                    if pool.remainingPercent > 0 {
                        Capsule()
                            .fill(ZenPalette.barGradient(for: pool.remainingPercent))
                            .frame(width: max(4, geo.size.width * CGFloat(pool.remainingPercent) / 100.0))
                    }
                }
            }
            .frame(height: 4)

            HStack {
                Text("已用 \(100 - pool.remainingPercent)%")
                Spacer()
                Text(resetDetail)
            }
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
            .monospacedDigit()
        }
    }
}
