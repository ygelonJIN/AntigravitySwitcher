import SwiftUI

struct MenuBarPopoverView: View {
    @Bindable var store: AccountStore
    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            ZenPalette.surface(for: colorScheme)
                .ignoresSafeArea()

            VStack(spacing: 12) {
                headerBar

                if let msg = store.statusMessage {
                    Text(msg)
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                }

                if store.accounts.isEmpty {
                    emptyStateView
                } else {
                    ScrollView {
                        VStack(spacing: 10) {
                            ForEach(store.accounts) { account in
                                ZenAccountCard(
                                    account: account,
                                    isActive: account.id == store.activeAccountID
                                ) {
                                    Task {
                                        await store.switchToAccount(account.id)
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .frame(maxHeight: 420)
                }

                footerBar
            }
            .padding(16)

            if store.switchPhase != .idle {
                phaseOverlay
            }
        }
        .frame(width: 380)
    }

    private var headerBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("AntiGravity 账号")
                    .font(.system(size: 14, weight: .semibold))
                Text("点击卡片直接切号 · 顺序固定")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            HStack(spacing: 6) {
                Button {
                    Task { await store.beginDirectLogin() }
                } label: {
                    Text("+ 直接登录")
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Color.primary, in: Capsule())
                        .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                }
                .buttonStyle(.plain)

                Button {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 11, weight: .medium))
                        .frame(width: 26, height: 26)
                        .background(Color.primary.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .help("打开主管理窗口")
            }
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 10) {
            Text("尚未检测到已保存账号")
                .font(.system(size: 13, weight: .medium))
            Text("点击右上角「+ 直接登录」通过官方客户端添加，或先在 AntiGravity 中登录一个账号。")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.vertical, 28)
        .padding(.horizontal, 16)
    }

    private var footerBar: some View {
        HStack {
            Button {
                Task { await store.refreshActiveQuota() }
            } label: {
                HStack(spacing: 4) {
                    if store.isRefreshingQuota {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11))
                    }
                    Text("刷新当前额度")
                        .font(.system(size: 11))
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)

            Button {
                Task { await store.restartAntigravity() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "power.circle")
                        .font(.system(size: 11))
                    Text("重启客户端")
                        .font(.system(size: 11))
                }
                .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("重启 AntiGravity 客户端以恢复卡死的模型服务")

            Spacer()

            Button("退出") {
                NSApplication.shared.terminate(nil)
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .buttonStyle(.plain)
        }
        .padding(.top, 6)
        .overlay(alignment: .top) {
            Divider().opacity(0.4)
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
                case .busy(let title, let stepText, let currentStep, let totalSteps):
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text(title)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Text("\(currentStep)/\(totalSteps)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    ProgressView(value: Double(currentStep), total: Double(max(1, totalSteps)))
                        .progressViewStyle(.linear)
                    Text(stepText)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                case .waitingForOfficialLogin:
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("请在官方客户端中登录")
                            .font(.system(size: 13.5, weight: .semibold))
                    }
                    Text("已拉起干净的 AntiGravity 客户端。完成 Google 登录后会自动保存并重启客户端以加载模型。")
                        .font(.system(size: 11.5))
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
                    .padding(.top, 4)
                }
            }
            .padding(20)
            .frame(maxWidth: 300)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }
}
