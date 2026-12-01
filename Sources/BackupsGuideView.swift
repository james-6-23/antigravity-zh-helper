import SwiftUI

struct BackupsGuideView: View {
    @Bindable var store: HelperStore
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                backupSection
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

    private var backupSection: some View {
        let dividerColor = colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07)

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("原版备份")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                LiquidGlassGroup(spacing: 6) {
                    HStack(spacing: 6) {
                        Button("在访达中打开") {
                            store.openBackupFolder()
                        }
                        .liquidSecondaryButtonStyle()
                        .controlSize(.small)

                        Button("还原当前版本") {
                            store.showRestoreConfirm = true
                        }
                        .liquidSecondaryButtonStyle(tint: store.status.hasBackup ? .orange : nil)
                        .controlSize(.small)
                        .disabled(store.isBusy || !store.status.hasBackup)
                    }
                }
            }
            .padding(.horizontal, 2)

            VStack(spacing: 0) {
                if store.backupRecords.isEmpty {
                    HStack(spacing: 10) {
                        Image(systemName: "externaldrive.badge.checkmark")
                            .font(.system(size: 15))
                            .foregroundStyle(.tertiary)
                        Text("尚未创建原版备份。首次一键汉化时会自动存档官方签名的 app.asar、Info.plist 与 _CodeSignature。")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ForEach(Array(store.backupRecords.enumerated()), id: \.element.id) { idx, record in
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
                                    Text("Antigravity v\(record.version)")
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
                    detail: "恢复 Google 签名，解除应用内更新校验",
                    isRecommended: store.status.isLocalized && store.status.hasBackup
                )

                Rectangle().fill(dividerColor).frame(width: 0.75, height: 64)

                UpdateStepColumn(
                    number: "02",
                    title: "更新 Antigravity",
                    detail: "打开原版自动更新，或安装官方新版",
                    isRecommended: store.status.exists && !store.status.isLocalized
                )

                Rectangle().fill(dividerColor).frame(width: 0.75, height: 64)

                UpdateStepColumn(
                    number: "03",
                    title: "同步并重新汉化",
                    detail: "拉取最新社区词典，一键重新注入中文",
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
            Text("内置 \(store.formattedDictCount) 条精选词条与 27 个主进程原生模块 · 自动隔离聊天正文、代码块与终端防误翻")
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
