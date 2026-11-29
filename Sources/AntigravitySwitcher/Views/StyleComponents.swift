import SwiftUI

enum ZenPalette {
    static func surface(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.11, green: 0.11, blue: 0.12)
            : Color(red: 0.98, green: 0.98, blue: 0.976)
    }

    static func cardBackground(active: Bool, hovered: Bool, scheme: ColorScheme) -> Color {
        if scheme == .dark {
            if active { return Color.white.opacity(0.12) }
            return hovered ? Color.white.opacity(0.09) : Color.white.opacity(0.05)
        } else {
            if active { return Color.white }
            return hovered ? Color.white : Color.white.opacity(0.82)
        }
    }

    static func cardBorder(active: Bool, hovered: Bool, scheme: ColorScheme) -> Color {
        if active {
            return Color.indigo.opacity(scheme == .dark ? 0.55 : 0.40)
        }
        if hovered {
            return Color.indigo.opacity(0.30)
        }
        return scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)
    }

    static func barGradient(for remaining: Int) -> LinearGradient {
        if remaining <= 20 {
            return LinearGradient(
                colors: [Color.orange, Color.pink],
                startPoint: .leading,
                endPoint: .trailing
            )
        }
        if remaining >= 80 {
            return LinearGradient(
                colors: [Color.mint, Color.teal],
                startPoint: .leading,
                endPoint: .trailing
            )
        }
        return LinearGradient(
            colors: [Color.purple, Color.indigo],
            startPoint: .leading,
            endPoint: .trailing
        )
    }
}

struct QuotaBarView: View {
    let title: String
    let remainingPercent: Int
    let resetText: String
    var barHeight: CGFloat = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("\(title) · 剩余 \(remainingPercent)%")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Spacer()
                Text(resetText)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(ZenPalette.barGradient(for: remainingPercent))
                        .frame(width: max(4, geo.size.width * CGFloat(remainingPercent) / 100.0))
                }
            }
            .frame(height: barHeight)
        }
    }
}

/// 风格 C 极简禅意账号卡片：整卡可点击直接切号，直接展示 5 小时额度与周/信用点额度
struct ZenAccountCard: View {
    let account: AccountProfile
    let isActive: Bool
    let onTap: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(account.email)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(account.tier)
                                .font(.system(size: 10, weight: .medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.07), in: Capsule())
                                .foregroundStyle(.secondary)
                        }
                        if account.alias != account.email {
                            Text(account.alias)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer()

                    if isActive {
                        Text("当前使用")
                            .font(.system(size: 10.5, weight: .medium))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.green.opacity(0.15), in: Capsule())
                            .foregroundStyle(.green)
                    } else if let quota = account.quota {
                        Text(relativeSyncText(quota.syncedAt))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                    }
                }

                if let quota = account.quota, !quota.modelPools.isEmpty {
                    VStack(spacing: 8) {
                        ForEach(quota.modelPools) { pool in
                            QuotaBarView(
                                title: pool.label,
                                remainingPercent: pool.remainingPercent,
                                resetText: pool.resetText
                            )
                        }
                    }
                } else {
                    Text("等待首次本地探测（点击卡片仍可正常切号）")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(ZenPalette.cardBackground(active: isActive, hovered: isHovered, scheme: colorScheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(ZenPalette.cardBorder(active: isActive, hovered: isHovered, scheme: colorScheme), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeInOut(duration: 0.15)) {
                isHovered = hovering
            }
        }
    }

    private func relativeSyncText(_ date: Date) -> String {
        let diff = Int(Date().timeIntervalSince(date))
        if diff < 90 { return "刚刚" }
        if diff < 3600 { return "\(diff / 60)分钟前" }
        if diff < 86400 { return "\(diff / 3600)小时前" }
        return "\(diff / 86400)天前"
    }
}
