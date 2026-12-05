import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Main Shell View (CleanMyMac Stage + Raycast Minimalist Glass)

struct MainShellView: View {
    @Bindable var store: HelperStore
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var navNamespace

    var body: some View {
        ZStack {
            // Layer 0: Calm, static Raycast glass canvas (zero full-window redraw on tab switch)
            MinimalistGlassCanvas()

            // Layer 1: Minimalist 3-region shell
            VStack(spacing: 0) {
                topBar
                    .padding(.top, 10)
                    .padding(.bottom, 4)

                if let msg = store.bannerMessage {
                    floatingToast(message: msg, isError: store.bannerIsError)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 6)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                // Keep all tabs warm in memory for instant (< 1ms) switching without tearing down GlassEffect layers
                ZStack {
                    OverviewView(store: store)
                        .opacity(store.selectedTab == .overview ? 1 : 0)
                        .allowsHitTesting(store.selectedTab == .overview)
                        .accessibilityHidden(store.selectedTab != .overview)

                    ZedView(store: store)
                        .opacity(store.selectedTab == .zed ? 1 : 0)
                        .allowsHitTesting(store.selectedTab == .zed)
                        .accessibilityHidden(store.selectedTab != .zed)

                    ConsoleView(store: store)
                        .opacity(store.selectedTab == .console ? 1 : 0)
                        .allowsHitTesting(store.selectedTab == .console)
                        .accessibilityHidden(store.selectedTab != .console)

                    BackupsGuideView(store: store)
                        .opacity(store.selectedTab == .backups ? 1 : 0)
                        .allowsHitTesting(store.selectedTab == .backups)
                        .accessibilityHidden(store.selectedTab != .backups)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                bottomWhisperBar
                    .padding(.horizontal, 24)
                    .padding(.bottom, 12)
            }

            // Layer 2: Drag & Drop Liquid Glass Overlay
            if store.isDropTargeted {
                dragDropOverlay
                    .transition(.opacity)
            }
        }
        .background(WindowStyleConfigurator())
        .liquidWindowBackground()
        .frame(minWidth: 640, idealWidth: 680, minHeight: 520, idealHeight: 560)
        .onDrop(of: [.fileURL], isTargeted: $store.isDropTargeted) { providers in
            guard let item = providers.first else { return false }
            _ = item.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.pathExtension == "app" else { return }
                Task { @MainActor in
                    await store.handleDroppedApp(url: url)
                }
            }
            return true
        }
        .animation(.easeOut(duration: 0.18), value: store.isDropTargeted)
        .sheet(isPresented: $store.showPermissionSheet) {
            PermissionSheetView(store: store)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard !store.isBusy else { return }
            let needsCheck = store.showPermissionSheet
                || (store.status.exists && !store.status.hasWritePermission)
                || (store.zedStatus.exists && !store.zedStatus.hasWritePermission)
            if needsCheck {
                Task {
                    await store.recheckPermission(continuePending: store.showPermissionSheet)
                }
            }
        }
        .alert("还原为官方原版？", isPresented: $store.showRestoreConfirm) {
            Button("取消", role: .cancel) {}
            Button("确认还原", role: .destructive) {
                Task { await store.restoreOriginal() }
            }
        } message: {
            Text("将把 \(store.appPath) (v\(store.status.version)) 无损恢复为官方 Google 签名原版（英文界面），恢复后可正常使用应用内自动更新。")
        }
        .alert("还原 Zed 为官方原版？", isPresented: $store.showZedRestoreConfirm) {
            Button("取消", role: .cancel) {}
            Button("确认还原", role: .destructive) {
                Task { await store.restoreZed() }
            }
        } message: {
            Text("将把 \(store.zedAppPath) (v\(store.zedStatus.version)) 无损恢复为 Zed 官方签名原版（英文界面），并移除注入的本地化库与词典。")
        }
    }

    // MARK: - Minimalist Top Bar (Clean Traffic Lights + Centered Liquid Glass Nav + 2 Trailing Utilities)

    private var topBar: some View {
        ZStack {
            // Trailing Utility Controls (full circular hit area + blocked from window-drag hijacking)
            HStack {
                Spacer()
                LiquidGlassGroup(spacing: 6) {
                    HStack(spacing: 6) {
                        Button {
                            Task { await store.refreshStatus() }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.primary)
                                .rotationEffect(.degrees(store.isRefreshing ? 360 : 0))
                                .animation(
                                    store.isRefreshing
                                        ? .linear(duration: 0.75).repeatForever(autoreverses: false)
                                        : .default,
                                    value: store.isRefreshing
                                )
                                .frame(width: 28, height: 28)
                                .contentShape(Circle())
                        }
                        .buttonStyle(InstantPillButtonStyle())
                        .liquidGlassCapsule(interactive: true)
                        .help("刷新状态 (⌘R)")
                        .disabled(store.isBusy || store.isRefreshing)

                        Button {
                            store.chooseActiveAppBundle()
                        } label: {
                            Image(systemName: "folder")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.primary)
                                .frame(width: 28, height: 28)
                                .contentShape(Circle())
                        }
                        .buttonStyle(InstantPillButtonStyle())
                        .liquidGlassCapsule(interactive: true)
                        .help(store.selectedTab == .zed ? "选择 Zed.app" : "选择 Antigravity.app")
                        .disabled(store.isBusy)
                    }
                }
                .background(WindowDragBlocker())
                .padding(.trailing, 18)
            }

            // Centered Floating Liquid Glass Segmented Pill (full capsule hit target + instant switch)
            HStack(spacing: 2) {
                ForEach(AppTab.allCases) { tab in
                    let isSelected = store.selectedTab == tab
                    Button {
                        guard store.selectedTab != tab else { return }
                        store.selectedTab = tab
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: tab.systemImage)
                                .font(.system(size: 11, weight: .semibold))
                            Text(tab.title)
                                .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                            if tab == .console && (store.isBusy || store.issueLogCount > 0) {
                                Circle()
                                    .fill(store.isBusy ? Color.cyan : Color.orange)
                                    .frame(width: 5.5, height: 5.5)
                            }
                        }
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.10))
                                    .matchedGeometryEffect(id: "navPill", in: navNamespace)
                            }
                        }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(InstantPillButtonStyle())
                }
            }
            .animation(.easeOut(duration: 0.14), value: store.selectedTab)
            .padding(3.5)
            .background(WindowDragBlocker())
            .liquidGlassCapsule()
        }
        .frame(height: 36)
    }

    // MARK: - Floating Toast Banner

    private func floatingToast(message: String, isError: Bool) -> some View {
        let tint: Color = isError ? .red : .green

        return HStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(tint)
            Text(message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 6)
            if isError && store.selectedTab != .console {
                Button("查看日志") {
                    store.selectedTab = .console
                }
                .liquidSecondaryButtonStyle(tint: .red)
                .controlSize(.mini)
            }
            Button {
                store.clearBanner()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .liquidGlassCapsule(tint: tint.opacity(0.16))
    }

    // MARK: - Quiet Bottom Activity / Shortcut Whisper Bar

    @ViewBuilder
    private var bottomWhisperBar: some View {
        if store.isBusy || !store.logs.isEmpty {
            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    store.selectedTab = store.selectedTab == .console ? .overview : .console
                }
            } label: {
                HStack(spacing: 8) {
                    if store.isBusy {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Circle()
                            .fill(store.issueLogCount > 0 ? Color.orange : Color.green)
                            .frame(width: 6, height: 6)
                    }
                    Text(store.isBusy ? store.busyMessage : store.latestLogLine)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 8)
                    Text(store.selectedTab == .console ? "返回概览" : "控制台 (\(store.logs.count))")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .hairlinePanel(cornerRadius: 99)
        } else {
            HStack(spacing: 6) {
                Text("拖入 .app 自动识别 · ⌘1 Antigravity · ⌘2 Zed · ⌘3 控制台 · ⌘4 备份 · ⌘R 刷新")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
        }
    }

    // MARK: - Drag & Drop Highlight Overlay

    private var dragDropOverlay: some View {
        ZStack {
            Color.black.opacity(0.22)
                .ignoresSafeArea()

            VStack(spacing: 10) {
                Image(systemName: "arrow.down.app.dashed")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(Color.accentColor)
                Text("松开以切换目标应用（自动识别 Antigravity / Zed）")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 24)
            .liquidGlassSurface(tint: .accentColor.opacity(0.14), cornerRadius: 22)
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            }
        }
    }
}

// MARK: - App Entry

@main
struct AntigravityZhHelperApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @ViewState private var store = HelperStore()

    var body: some Scene {
        WindowGroup("Antigravity 汉化助手") {
            MainShellView(store: store)
        }
        .defaultSize(width: 680, height: 560)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("导航") {
                Button("Antigravity") {
                    withAnimation(.easeOut(duration: 0.16)) { store.selectedTab = .overview }
                }
                .keyboardShortcut("1", modifiers: .command)

                Button("Zed") {
                    withAnimation(.easeOut(duration: 0.16)) { store.selectedTab = .zed }
                }
                .keyboardShortcut("2", modifiers: .command)

                Button("控制台") {
                    withAnimation(.easeOut(duration: 0.16)) { store.selectedTab = .console }
                }
                .keyboardShortcut("3", modifiers: .command)

                Button("备份") {
                    withAnimation(.easeOut(duration: 0.16)) { store.selectedTab = .backups }
                }
                .keyboardShortcut("4", modifiers: .command)

                Divider()

                Button("刷新状态") {
                    Task { await store.refreshStatus() }
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(store.isBusy)

                Button("打开「App 管理」授权设置…") {
                    store.showPermissionSheet = true
                }
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
