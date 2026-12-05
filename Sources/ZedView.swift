import AppKit
import SwiftUI

struct ZedView: View {
    @Bindable var store: HelperStore
    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var isHoveringPath = false

    private var status: AppStatus { store.zedStatus }
    private var isZedBusy: Bool { store.isBusy && store.busyTarget == .zed }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 14)

            // MARK: CleanMyMac Single Focal Hero Stage
            VStack(spacing: 14) {
                ZedHeroEmblem(
                    status: status,
                    appPath: store.zedAppPath,
                    isBusy: isZedBusy,
                    size: 86
                )

                VStack(spacing: 6) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(status.stageAccent)
                            .frame(width: 8, height: 8)
                            .shadow(color: status.stageAccent.opacity(0.65), radius: 3)

                        Text(store.zedHeroHeadline)
                            .font(.system(size: 24, weight: .semibold, design: .rounded))
                            .foregroundStyle(.primary)
                    }

                    Text(store.zedHeroSubtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                // Minimalist Clickable App Path Chip
                Button {
                    store.chooseZedBundle()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "app.dashed")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text(store.zedAppPath)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text("更改")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.primary.opacity(isHoveringPath ? 0.92 : 0.65))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(
                        Color.primary.opacity(isHoveringPath ? 0.08 : 0.045),
                        in: Capsule()
                    )
                    .overlay {
                        Capsule()
                            .strokeBorder(Color.primary.opacity(isHoveringPath ? 0.16 : 0.08), lineWidth: 0.75)
                    }
                }
                .buttonStyle(.plain)
                .disabled(store.isBusy)
                .onHover { hovering in
                    withAnimation(.easeOut(duration: 0.12)) {
                        isHoveringPath = hovering
                    }
                }
                .help("点击选择其他 Zed.app，或直接将 Zed.app 拖入窗口")

                // Pre-Flight Permission Notice Pill
                if status.exists && !status.hasWritePermission && status.permission != .unknown {
                    Button {
                        store.pendingProtectedAction = .zedLocalize
                        store.showPermissionSheet = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.shield.fill")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.orange)
                            Text(status.permission == .needsFileOwnership
                                 ? "目标应用目录只读，点击查看解决办法"
                                 : "注入前需先授权「App 管理」权限")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.orange)
                            Text("去授权 ›")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.orange)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Color.orange.opacity(0.12), in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(Color.orange.opacity(0.32), lineWidth: 0.8)
                        }
                    }
                    .buttonStyle(.plain)
                    .transition(.opacity)
                }
            }

            Spacer(minLength: 20)

            // MARK: Focused Liquid Glass Action Cluster
            VStack(spacing: 12) {
                Button {
                    if needsAuthFirst {
                        store.pendingProtectedAction = .zedLocalize
                        store.showPermissionSheet = true
                    } else {
                        Task { await store.applyZedLocalization() }
                    }
                } label: {
                    HStack(spacing: 8) {
                        if isZedBusy {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        } else {
                            Image(systemName: primaryButtonIcon)
                                .font(.system(size: 14, weight: .semibold))
                        }
                        Text(primaryButtonTitle)
                            .font(.system(size: 14.5, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(width: 286)
                    .padding(.vertical, 7)
                }
                .liquidProminentButtonStyle(tint: primaryButtonTint)
                .controlSize(.large)
                .disabled(store.isBusy || !status.exists)

                LiquidGlassGroup(spacing: 8) {
                    HStack(spacing: 8) {
                        Button {
                            Task { await store.syncZedDict() }
                        } label: {
                            Label("同步词典", systemImage: "arrow.triangle.2.circlepath")
                                .font(.system(size: 12.5, weight: .medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                        }
                        .liquidSecondaryButtonStyle()
                        .controlSize(.regular)
                        .disabled(store.isBusy)

                        Button {
                            store.showZedRestoreConfirm = true
                        } label: {
                            Label("还原原版", systemImage: "arrow.uturn.backward")
                                .font(.system(size: 12.5, weight: .medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                        }
                        .liquidSecondaryButtonStyle(tint: status.hasBackup ? .orange : nil)
                        .controlSize(.regular)
                        .disabled(store.isBusy || !status.hasBackup)

                        Button {
                            Task { await store.restartZedOnly() }
                        } label: {
                            Label("重启应用", systemImage: "power")
                                .font(.system(size: 12.5, weight: .medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                        }
                        .liquidSecondaryButtonStyle()
                        .controlSize(.regular)
                        .disabled(store.isBusy || !status.exists)
                    }
                }

                Toggle(isOn: $store.zedAutoRestart) {
                    Text("完成后自动重启 Zed")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .toggleStyle(.switch)
                .controlSize(.mini)
                .disabled(store.isBusy)
                .padding(.top, 2)
            }

            Spacer(minLength: 24)

            // MARK: Raycast Monochrome Hairline Telemetry Strip
            telemetryStrip
                .padding(.horizontal, 24)
                .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var needsAuthFirst: Bool {
        status.exists && !status.hasWritePermission && status.permission != .unknown
    }

    private var primaryButtonIcon: String {
        if needsAuthFirst { return "checkmark.shield" }
        return status.isLocalized ? "sparkles" : "wand.and.stars"
    }

    private var primaryButtonTint: Color {
        if needsAuthFirst { return .orange }
        return status.stageAccent
    }

    private var primaryButtonTitle: String {
        if isZedBusy && !store.busyMessage.isEmpty {
            return store.busyMessage
        }
        if needsAuthFirst {
            return "先授权「App 管理」权限"
        }
        return status.isLocalized ? "重新注入简体中文" : "一键注入简体中文"
    }

    private var telemetryStrip: some View {
        let dividerColor = colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.08)

        return HStack(spacing: 0) {
            ZedTelemetryCell(
                label: "签名",
                value: store.zedShortSignatureLabel,
                valueColor: status.signatureOk ? .primary : .orange
            )

            Rectangle().fill(dividerColor).frame(width: 0.75, height: 26)

            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    store.selectedTab = .backups
                }
            } label: {
                ZedTelemetryCell(
                    label: "原版备份",
                    value: status.hasBackup
                        ? "已备份 (\(status.backupVersions.count))"
                        : "注入时自动备份",
                    valueColor: status.hasBackup ? .primary : .secondary,
                    showsChevron: true
                )
            }
            .buttonStyle(.plain)

            Rectangle().fill(dividerColor).frame(width: 0.75, height: 26)

            ZedTelemetryCell(
                label: "Zed 词典",
                value: "\(store.zedFormattedDictCount) 条 · 原生注入"
            )

            Rectangle().fill(dividerColor).frame(width: 0.75, height: 26)

            ZedTelemetryCell(
                label: "词典同步",
                value: store.zedCompactLastSync,
                valueColor: .secondary
            )
        }
        .padding(.vertical, 10)
        .hairlinePanel(cornerRadius: 14)
    }
}

// MARK: - Zed Hero Emblem (Matches AntigravityHeroEmblem Liquid Glass Style)

private struct ZedHeroEmblem: View {
    let status: AppStatus
    let appPath: String
    let isBusy: Bool
    var size: CGFloat = 86

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var pulse = false

    private var zedIcon: NSImage? {
        guard status.exists else { return nil }
        return NSWorkspace.shared.icon(forFile: appPath)
    }

    var body: some View {
        let accent = status.stageAccent
        let corner = size * 0.24
        let badgeSize = size * 0.40

        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            accent.opacity(colorScheme == .dark ? 0.20 : 0.14),
                            accent.opacity(colorScheme == .dark ? 0.05 : 0.03),
                            Color.clear,
                        ],
                        center: .center,
                        startRadius: size * 0.18,
                        endRadius: size * 1.45
                    )
                )
                .frame(width: size * 2.6, height: size * 2.6)
                .allowsHitTesting(false)

            RoundedRectangle(cornerRadius: corner + 8, style: .continuous)
                .strokeBorder(
                    accent.opacity(isBusy ? (pulse ? 0.55 : 0.18) : (colorScheme == .dark ? 0.22 : 0.18)),
                    lineWidth: isBusy ? 1.8 : 1.0
                )
                .frame(width: size + 16, height: size + 16)
                .scaleEffect(isBusy && pulse ? 1.045 : 1.0)

            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.060, green: 0.085, blue: 0.175),
                        Color(red: 0.095, green: 0.155, blue: 0.310),
                        Color(red: 0.140, green: 0.235, blue: 0.455),
                    ],
                    startPoint: .bottomLeading,
                    endPoint: .topTrailing
                )

                LinearGradient(
                    colors: [
                        Color.white.opacity(0.24),
                        Color.white.opacity(0.04),
                        Color.clear,
                    ],
                    startPoint: .topLeading,
                    endPoint: .center
                )

                if let icon = zedIcon {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: size * 0.78, height: size * 0.78)
                        .offset(x: -size * 0.02, y: -size * 0.02)
                        .shadow(color: Color.black.opacity(0.32), radius: 5, y: 2)
                } else {
                    Text("Z")
                        .font(.system(size: size * 0.52, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .offset(x: -size * 0.04, y: -size * 0.03)
                }

                // Bottom-right Liquid Glass "中" lens badge
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.10, green: 0.72, blue: 0.92),
                                    Color(red: 0.16, green: 0.44, blue: 0.96),
                                    Color(red: 0.24, green: 0.26, blue: 0.82),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.86), Color.cyan.opacity(0.38)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: max(1.0, size * 0.018)
                        )
                    Text("中")
                        .font(.system(size: badgeSize * 0.56, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.32), radius: 1.5, y: 0.8)
                }
                .frame(width: badgeSize, height: badgeSize)
                .shadow(color: .black.opacity(0.42), radius: 4, y: 2)
                .offset(x: size * 0.22, y: size * 0.22)
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.54), Color.white.opacity(0.12)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.0
                    )
            }
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.40 : 0.14), radius: 14, y: 7)
        }
        .frame(width: size + 18, height: size + 18)
        .onChange(of: isBusy) { _, busy in
            guard !reduceMotion else {
                pulse = false
                return
            }
            if busy {
                withAnimation(.easeInOut(duration: 1.3).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            } else {
                withAnimation(.easeOut(duration: 0.2)) {
                    pulse = false
                }
            }
        }
    }
}

private struct ZedTelemetryCell: View {
    let label: String
    let value: String
    var valueColor: Color = .primary
    var showsChevron: Bool = false

    var body: some View {
        VStack(spacing: 3) {
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.tertiary)
            HStack(spacing: 3) {
                Text(value)
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(valueColor)
                    .lineLimit(1)
                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
    }
}
