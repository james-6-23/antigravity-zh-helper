import SwiftUI

struct BackupsGuideView: View {
    @Bindable var store: HelperStore
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                backupSection(
                    title: "Antigravity 原版备份",
                    appLabel: "Antigravity",
                    records: store.backupRecords,
                    hasCurrentBackup: store.status.hasBackup,
                    emptyHint: "尚未创建 Antigravity 原版备份。首次一键汉化时会自动存档官方签名的 app.asar、Info.plist 与 _CodeSignature。",
                    folderPath: HelperEngine.backupRoot,
                    onRestore: { store.showRestoreConfirm = true }
                )
                backupSection(
                    title: "Zed 原版备份",
                    appLabel: "Zed",
                    records: store.zedBackupRecords,
                    hasCurrentBackup: store.zedStatus.hasBackup,
                    emptyHint: "尚未创建 Zed 原版备份。首次注入 Zed 汉化时会自动存档官方签名的主程序、Info.plist 与 _CodeSignature。",
                    folderPath: HelperEngine.zedBackupRoot(),
                    onRestore: { store.showZedRestoreConfirm = true }
                )
                updateFlowSection
                coverageFooter
            }
            .padding(.horizontal, 24)
            .padding(.top, 10)
            .padding(.bottom, 14)
        }
        .scrollIndicators(.hidden)
    }

    // MARK: - Section 1: Apple Inset-Grouped Backup Vault

    private func backupSection(
        title: String,
        appLabel: String,
        records: [BackupRecord],
        hasCurrentBackup: Bool,
        emptyHint: String,
        folderPath: String,
        onRestore: @escaping () -> Void
    ) -> some View {
        let dividerColor = colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07)

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                LiquidGlassGroup(spacing: 6) {
                    HStack(spacing: 6) {
                        Button("在访达中打开") {
                            store.openBackupFolder(folderPath)
                        }
                        .liquidSecondaryButtonStyle()
                        .controlSize(.small)

                        Button("还原当前版本") {
                            onRestore()
                        }
                        .liquidSecondaryButtonStyle(tint: hasCurrentBackup ? .orange : nil)
                        .controlSize(.small)
                        .disabled(store.isBusy || !hasCurrentBackup)
                    }
                }
            }
            .padding(.horizontal, 2)

            VStack(spacing: 0) {
                if records.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "externaldrive.badge.checkmark")
                            .font(.system(size: 15))
                            .foregroundStyle(.tertiary)
                        Text(emptyHint)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ForEach(Array(records.enumerated()), id: \.element.id) { idx, record in
                        if idx > 0 {
                            Rectangle()
                                .fill(dividerColor)
                                .frame(height: 0.75)
                                .padding(.leading, 42)
                        }

                        HStack(spacing: 12) {
                            Image(systemName: record.isCurrentVersion ? "checkmark.circle.fill" : "archivebox")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(record.isCurrentVersion ? .green : .secondary)
                                .frame(width: 20)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text("\(appLabel) v\(record.version)")
                                        .font(.system(size: 13, weight: .medium))
                                    if record.isCurrentVersion {
                                        Text("当前版本")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(.green)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(Color.green.opacity(0.13), in: Capsule())
                                    }
                                }
                                Text("\(record.formattedDate) · \(record.formattedSize)")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }

                            Spacer()

                            Button {
                                store.openBackupFolder(record.path)
                            } label: {
                                Image(systemName: "arrow.up.right.square")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("在访达中打开 v\(record.version) 备份目录")
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }
                }
            }
            .hairlinePanel(cornerRadius: 14)
        }
    }

    // MARK: - Section 2: Minimalist 3-Step Official Update Guide

    private var updateFlowSection: some View {
        let dividerColor = colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07)

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("官方更新流程")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("本地重签名后需先还原，才能正常接收应用内更新")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 2)

            HStack(alignment: .top, spacing: 0) {
                UpdateStepColumn(
                    number: "01",
                    title: "还原官方原版",
                    detail: "恢复官方签名（Zed 自动更新会直接覆盖应用，也可直接更新）",
                    isRecommended: store.status.isLocalized && store.status.hasBackup
                )

                Rectangle().fill(dividerColor).frame(width: 0.75, height: 64)

                UpdateStepColumn(
                    number: "02",
                    title: "更新目标应用",
                    detail: "使用应用内更新，或下载官方新版覆盖安装",
                    isRecommended: store.status.exists && !store.status.isLocalized
                )

                Rectangle().fill(dividerColor).frame(width: 0.75, height: 64)

                UpdateStepColumn(
                    number: "03",
                    title: "同步并重新汉化",
                    detail: "拉取最新社区词典，一键重新注入简体中文",
                    isRecommended: false
                )
            }
            .padding(.vertical, 12)
            .hairlinePanel(cornerRadius: 14)
        }
    }

    // MARK: - Quiet Summary Footer

    private var coverageFooter: some View {
        HStack(spacing: 8) {
            Image(systemName: "shield.checkered")
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
            Text("Antigravity 内置 \(store.formattedDictCount) 条词条与 27 个主进程模块 · Zed 内置 \(store.zedFormattedDictCount) 条词条（CoreText 原生注入，跳过等宽代码与终端）")
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
    }
}

private struct UpdateStepColumn: View {
    let number: String
    let title: String
    let detail: String
    let isRecommended: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Text(number)
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(isRecommended ? Color.accentColor : Color.secondary)
                if isRecommended {
                    Text("当前建议")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.primary)
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(1.5)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(.horizontal, 14)
    }
}
