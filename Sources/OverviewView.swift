import SwiftUI

struct OverviewView: View {
    @Bindable var store: HelperStore
    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var isHoveringPath = false

    private var isOverviewBusy: Bool { store.isBusy && store.busyTarget == .overview }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 14)

            // MARK: CleanMyMac Single Focal Hero Stage (Open Air, Zero Outer Box)
            VStack(spacing: 14) {
                AntigravityHeroEmblem(
                    status: store.status,
                    isBusy: isOverviewBusy,
                    size: 86
                )

                VStack(spacing: 6) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(store.status.stageAccent)
                            .frame(width: 8, height: 8)
                            .shadow(color: store.status.stageAccent.opacity(0.65), radius: 3)

                        Text(store.heroHeadline)
                            .font(.system(size: 24, weight: .semibold, design: .rounded))
                            .foregroundStyle(.primary)
                    }

                    Text(store.heroSubtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                // Minimalist Clickable App Path Chip
                Button {
                    store.chooseAppBundle()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "app.dashed")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        Text(store.appPath)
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
                .help("点击选择其他 Antigravity.app，或直接将 .app 拖入窗口")

                // Pre-Flight Permission Notice Pill (ONLY visible when App Management permission is missing)
                if store.status.exists && !store.status.hasWritePermission && store.status.permission != .unknown {
                    Button {
                        store.pendingProtectedAction = .localize
                        store.showPermissionSheet = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.shield.fill")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.orange)
                            Text(store.status.permission == .needsFileOwnership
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
                    if store.status.exists && !store.status.hasWritePermission && store.status.permission != .unknown {
                        store.pendingProtectedAction = .localize
                        store.showPermissionSheet = true
                    } else {
                        Task { await store.applyLocalization() }
                    }
                } label: {
                    HStack(spacing: 8) {
                        if isOverviewBusy {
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
                .disabled(store.isBusy || !store.status.exists)

                LiquidGlassGroup(spacing: 8) {
                    HStack(spacing: 8) {
                        Button {
                            Task { await store.syncGitHubDicts() }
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
                            store.showRestoreConfirm = true
                        } label: {
                            Label("还原原版", systemImage: "arrow.uturn.backward")
                                .font(.system(size: 12.5, weight: .medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                        }
                        .liquidSecondaryButtonStyle(tint: store.status.hasBackup ? .orange : nil)
                        .controlSize(.regular)
                        .disabled(store.isBusy || !store.status.hasBackup)

                        Button {
                            Task { await store.restartOnly() }
                        } label: {
                            Label("重启应用", systemImage: "power")
                                .font(.system(size: 12.5, weight: .medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                        }
                        .liquidSecondaryButtonStyle()
                        .controlSize(.regular)
                        .disabled(store.isBusy || !store.status.exists)
                    }
                }

                Toggle(isOn: $store.autoRestart) {
                    Text("完成后自动重启 Antigravity")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .toggleStyle(.switch)
                .controlSize(.mini)
                .disabled(store.isBusy)
                .padding(.top, 2)
            }

            Spacer(minLength: 24)

            // MARK: Raycast Monochrome Hairline Telemetry Strip (4-in-1, Zero Box Clutter)
            telemetryStrip
                .padding(.horizontal, 24)
                .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var needsAuthFirst: Bool {
        store.status.exists && !store.status.hasWritePermission && store.status.permission != .unknown
    }

    private var primaryButtonIcon: String {
        if needsAuthFirst { return "checkmark.shield" }
        return store.status.isLocalized ? "sparkles" : "wand.and.stars"
    }

    private var primaryButtonTint: Color {
        if needsAuthFirst { return .orange }
        return store.status.stageAccent
    }

    private var primaryButtonTitle: String {
        if isOverviewBusy && !store.busyMessage.isEmpty {
            return store.busyMessage
        }
        if needsAuthFirst {
            return "先授权「App 管理」权限"
        }
        return store.status.isLocalized ? "重新注入简体中文" : "一键注入简体中文"
    }

    private var telemetryStrip: some View {
        let dividerColor = colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.08)

        return HStack(spacing: 0) {
            TelemetryCell(
                label: "签名",
                value: store.shortSignatureLabel,
                valueColor: store.status.signatureOk ? .primary : .orange
            )

            Rectangle().fill(dividerColor).frame(width: 0.75, height: 26)

            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    store.selectedTab = .backups
                }
            } label: {
                TelemetryCell(
                    label: "原版备份",
                    value: store.status.hasBackup
                        ? "已备份 (\(store.status.backupVersions.count))"
                        : "注入时自动备份",
                    valueColor: store.status.hasBackup ? .primary : .secondary,
                    showsChevron: true
                )
            }
            .buttonStyle(.plain)

            Rectangle().fill(dividerColor).frame(width: 0.75, height: 26)

            TelemetryCell(
                label: "汉化词典",
                value: "\(store.formattedDictCount) 条 · 27 模块"
            )

            Rectangle().fill(dividerColor).frame(width: 0.75, height: 26)

            TelemetryCell(
                label: "词典同步",
                value: store.compactLastSync,
                valueColor: .secondary
            )
        }
        .padding(.vertical, 10)
        .hairlinePanel(cornerRadius: 14)
    }
}

private struct TelemetryCell: View {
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
