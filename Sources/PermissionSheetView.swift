import SwiftUI

struct PermissionSheetView: View {
    @Bindable var store: HelperStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var isChecking = false
    @ViewState private var lastCheckDenied = false

    private var permCtx: PermissionContext {
        store.activePermissionContext
    }

    private var isOwnershipIssue: Bool {
        permCtx.permission == .needsFileOwnership
    }

    var body: some View {
        VStack(spacing: 18) {
            // Header Icon + Title
            VStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill((isOwnershipIssue ? Color.red : Color.orange).opacity(0.15))
                        .frame(width: 52, height: 52)
                    Image(systemName: isOwnershipIssue ? "exclamationmark.lock.fill" : "checkmark.shield.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(isOwnershipIssue ? .red : .orange)
                }

                Text(isOwnershipIssue ? "目标应用目录无写入权限" : "需先开启「App 管理」权限")
                    .font(.system(size: 18, weight: .semibold, design: .rounded))

                Text(isOwnershipIssue
                     ? "当前用户对 \(permCtx.appPath) 没有写入权限，请确认应用归属当前账户或将 \(permCtx.appName) 重新拖入「应用程序」。"
                     : "macOS 系统会保护「应用程序」内的应用包。注入汉化或还原原版前，请先授权本助手更新其他应用程序。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 370)
            }

            if !isOwnershipIssue {
                // Visual System Settings Toggle Preview (mirrors macOS 27 Settings -> App 管理)
                VStack(alignment: .leading, spacing: 10) {
                    Text("系统设置 → 隐私与安全性 → App 管理")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 10) {
                        Image(nsImage: NSApp.applicationIconImage)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 28, height: 28)

                        Text("Antigravity 汉化助手")
                            .font(.system(size: 13, weight: .medium))

                        Spacer()

                        // Static blue active toggle visual cue
                        ZStack(alignment: .trailing) {
                            Capsule()
                                .fill(Color.accentColor)
                                .frame(width: 34, height: 19)
                            Circle()
                                .fill(.white)
                                .frame(width: 15, height: 15)
                                .padding(.trailing, 2)
                                .shadow(color: .black.opacity(0.18), radius: 1, y: 0.5)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(
                        colorScheme == .dark ? Color.white.opacity(0.06) : Color.white.opacity(0.75),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        stepLine("1.", "点击下方「打开 App 管理设置」直达系统权限页。")
                        stepLine("2.", "开启「Antigravity 汉化助手」开关；若升级重装后开关原本已开但仍受限，请先关闭再重新开启。")
                        stepLine("3.", "开启后若系统提示「退出并重新打开」，重启助手即可生效；否则切回本窗口会自动检测通过。")
                    }
                    .padding(.top, 2)
                }
                .padding(14)
                .hairlinePanel(cornerRadius: 14)
            }

            if lastCheckDenied {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.orange)
                    Text("尚未检测到「App 管理」生效，请确认已在系统设置中重新开启开关。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.orange)
                }
                .transition(.opacity)
            }

            // Action Buttons
            VStack(spacing: 10) {
                if !isOwnershipIssue {
                    Button {
                        lastCheckDenied = false
                        store.openAppManagementSettings()
                    } label: {
                        Label("打开「App 管理」设置", systemImage: "gearshape.fill")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .liquidProminentButtonStyle(tint: .accentColor)
                    .controlSize(.large)
                }

                LiquidGlassGroup(spacing: 8) {
                    HStack(spacing: 8) {
                        Button {
                            Task {
                                isChecking = true
                                lastCheckDenied = false
                                await store.recheckPermission(continuePending: true)
                                isChecking = false
                                if !store.activePermissionContext.permission.isGranted {
                                    withAnimation(.easeOut(duration: 0.16)) {
                                        lastCheckDenied = true
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                if isChecking {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                }
                                Text(store.pendingProtectedAction != nil ? "已开启，继续\(store.pendingProtectedAction!.actionTitle)" : "已开启，重新检测")
                                    .font(.system(size: 12.5, weight: .medium))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 2)
                        }
                        .liquidSecondaryButtonStyle()
                        .controlSize(.regular)
                        .disabled(isChecking)

                        Button("稍后") {
                            store.pendingProtectedAction = nil
                            dismiss()
                        }
                        .liquidSecondaryButtonStyle()
                        .controlSize(.regular)
                    }
                }
            }
        }
        .padding(22)
        .frame(width: 450)
    }

    private func stepLine(_ num: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(num)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
