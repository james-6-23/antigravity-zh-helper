import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Models

struct AppStatus: Codable, Sendable {
    var exists: Bool = false
    var appPath: String = "/Applications/Antigravity.app"
    var version: String = "未知"
    var isLocalized: Bool = false
    var isAdhoc: Bool = false
    var teamId: String = ""
    var signatureOk: Bool = false
    var hasBackup: Bool = false
    var backupVersions: [String] = []
    var dictCount: Int = 0
    var lastSync: String = ""
    var isRunning: Bool = false
}

// MARK: - Process Runner

final class HelperEngine: Sendable {
    static let backupRoot: String = {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return "\(home)/.gemini/antigravity/localization-backup"
    }()

    static var persistentScriptsDir: String {
        "\(backupRoot)/scripts"
    }

    static func ensureScriptsReady() {
        let fm = FileManager.default
        let dst = persistentScriptsDir
        try? fm.createDirectory(atPath: dst, withIntermediateDirectories: true)

        guard let bundledScripts = Bundle.main.resourceURL?.appendingPathComponent("scripts").path,
              fm.fileExists(atPath: bundledScripts) else {
            return
        }

        let alwaysRefresh = ["patch_antigravity.py", "apply_js_patches.js", "sync_github_dicts.py"]
        let copyIfMissing = ["super_dict_zh_cn.json", "preload_runtime_zh_cn.js", "main_patches_zh_cn.js"]

        for name in alwaysRefresh {
            let src = "\(bundledScripts)/\(name)"
            let target = "\(dst)/\(name)"
            if fm.fileExists(atPath: src) {
                try? fm.removeItem(atPath: target)
                try? fm.copyItem(atPath: src, toPath: target)
            }
        }
        for name in copyIfMissing {
            let src = "\(bundledScripts)/\(name)"
            let target = "\(dst)/\(name)"
            if fm.fileExists(atPath: src) && !fm.fileExists(atPath: target) {
                try? fm.copyItem(atPath: src, toPath: target)
            }
        }
    }

    static func findPython() -> String {
        let fm = FileManager.default
        let candidates = [
            "/opt/homebrew/bin/python3",
            "/usr/local/bin/python3",
            "/usr/bin/python3",
        ]
        for path in candidates where fm.isExecutableFile(atPath: path) {
            return path
        }
        return "/usr/bin/python3"
    }

    static func findNode() -> String? {
        let fm = FileManager.default
        var candidates = [
            "/opt/homebrew/bin/node",
            "/usr/local/bin/node",
            "/usr/bin/node",
        ]
        let home = fm.homeDirectoryForCurrentUser.path
        let nvmRoot = "\(home)/.nvm/versions/node"
        if let versions = try? fm.contentsOfDirectory(atPath: nvmRoot) {
            for v in versions.sorted(by: >) {
                candidates.insert("\(nvmRoot)/\(v)/bin/node", at: 0)
            }
        }
        candidates.append("\(home)/.volta/bin/node")
        for path in candidates where fm.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    static func buildEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        var extraPaths = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin",
        ]
        if let node = findNode() {
            let nodeDir = URL(fileURLWithPath: node).deletingLastPathComponent().path
            extraPaths.insert(nodeDir, at: 0)
        }
        let existing = env["PATH"] ?? ""
        env["PATH"] = (extraPaths + (existing.isEmpty ? [] : [existing])).joined(separator: ":")
        env["PYTHONUNBUFFERED"] = "1"
        return env
    }

    static func isAntigravityRunning(appPath: String) -> Bool {
        let normalizedTarget = URL(fileURLWithPath: appPath).standardizedFileURL.path
        for app in NSWorkspace.shared.runningApplications {
            if app.bundleIdentifier == "com.google.antigravity" {
                return true
            }
            if let url = app.bundleURL?.standardizedFileURL.path, url == normalizedTarget {
                return true
            }
        }
        return false
    }

    static func runStreaming(
        executable: String,
        arguments: [String],
        onLine: @escaping @Sendable (String) -> Void
    ) async -> Int32 {
        await withCheckedContinuation { continuation in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: executable)
            proc.arguments = arguments
            proc.environment = buildEnvironment()

            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = pipe

            let handle = pipe.fileHandleForReading
            handle.readabilityHandler = { fh in
                let data = fh.availableData
                guard !data.isEmpty else { return }
                if let str = String(data: data, encoding: .utf8) {
                    for line in str.components(separatedBy: .newlines) where !line.isEmpty {
                        onLine(line)
                    }
                }
            }

            proc.terminationHandler = { p in
                handle.readabilityHandler = nil
                let rem = handle.readDataToEndOfFile()
                if !rem.isEmpty, let str = String(data: rem, encoding: .utf8) {
                    for line in str.components(separatedBy: .newlines) where !line.isEmpty {
                        onLine(line)
                    }
                }
                continuation.resume(returning: p.terminationStatus)
            }

            do {
                try proc.run()
            } catch {
                onLine("❌ 启动子进程失败：\(error.localizedDescription)")
                continuation.resume(returning: -1)
            }
        }
    }

    private final class LockedBuffer: @unchecked Sendable {
        private let lock = NSLock()
        private var text = ""
        func append(_ s: String) {
            lock.lock()
            text += s
            lock.unlock()
        }
        var value: String {
            lock.lock()
            defer { lock.unlock() }
            return text
        }
    }

    static func fetchStatus(appPath: String) async -> AppStatus {
        let python = findPython()
        let patchScript = "\(persistentScriptsDir)/patch_antigravity.py"
        let buffer = LockedBuffer()
        let code = await runStreaming(
            executable: python,
            arguments: [
                patchScript,
                "--status",
                "--target", appPath,
                "--backup-dir", backupRoot,
                "--scripts-dir", persistentScriptsDir,
            ]
        ) { line in
            buffer.append(line)
        }
        var status = AppStatus(appPath: appPath)
        if code == 0, let data = buffer.value.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(AppStatus.self, from: data) {
            status = decoded
        }
        status.isRunning = isAntigravityRunning(appPath: appPath)
        return status
    }

    static func restartAntigravity(appPath: String, onLine: @escaping @Sendable (String) -> Void) async -> Bool {
        onLine("[重启] 正在关闭 Antigravity...")
        let runningApps = NSWorkspace.shared.runningApplications.filter {
            $0.bundleIdentifier == "com.google.antigravity"
                || $0.bundleURL?.standardizedFileURL.path == URL(fileURLWithPath: appPath).standardizedFileURL.path
        }

        for app in runningApps {
            // Send SIGTERM cleanly to Electron main process (skips Cmd+Q modal prompt)
            kill(app.processIdentifier, SIGTERM)
        }

        // Wait up to 8 seconds for clean exit
        for _ in 0..<25 {
            if !isAntigravityRunning(appPath: appPath) { break }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }

        // Force terminate if still lingering
        if isAntigravityRunning(appPath: appPath) {
            for app in NSWorkspace.shared.runningApplications where app.bundleIdentifier == "com.google.antigravity" {
                app.forceTerminate()
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }

        onLine("[重启] 正在启动 \(appPath)...")
        let openCode = await runStreaming(executable: "/usr/bin/open", arguments: [appPath], onLine: onLine)
        if openCode == 0 {
            onLine("✅ Antigravity 已重新启动！")
            return true
        } else {
            onLine("❌ 启动 Antigravity 失败（退出码 \(openCode)）")
            return false
        }
    }
}

// MARK: - ViewModel

@MainActor
final class HelperViewModel: ObservableObject {
    @Published var appPath: String = "/Applications/Antigravity.app"
    @Published var status: AppStatus = AppStatus()
    @Published var autoRestart: Bool = true
    @Published var isBusy: Bool = false
    @Published var busyMessage: String = ""
    @Published var logs: [String] = []
    @Published var showRestoreConfirm: Bool = false
    @Published var bannerMessage: String? = nil
    @Published var bannerIsError: Bool = false

    init() {
        HelperEngine.ensureScriptsReady()
        Task { await refreshStatus() }
    }

    func appendLog(_ line: String) {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        logs.append("[\(df.string(from: Date()))] \(line)")
        if logs.count > 400 {
            logs.removeFirst(logs.count - 400)
        }
    }

    func setBanner(_ msg: String, isError: Bool = false) {
        bannerMessage = msg
        bannerIsError = isError
    }

    func refreshStatus() async {
        let s = await HelperEngine.fetchStatus(appPath: appPath)
        self.status = s
    }

    func chooseAppBundle() {
        let panel = NSOpenPanel()
        panel.title = "选择 Antigravity.app"
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        if panel.runModal() == .OK, let url = panel.url {
            appPath = url.path
            Task { await refreshStatus() }
        }
    }

    func applyLocalization() async {
        guard !isBusy else { return }
        guard status.exists else {
            setBanner("未检测到有效的 Antigravity.app，请检查应用路径。", isError: true)
            return
        }
        isBusy = true
        busyMessage = "正在注入简体中文汉化..."
        bannerMessage = nil
        appendLog("=== 开始注入中文汉化 (\(appPath)) ===")

        let python = HelperEngine.findPython()
        let patchScript = "\(HelperEngine.persistentScriptsDir)/patch_antigravity.py"
        var args = [
            patchScript,
            "--target", appPath,
            "--backup-dir", HelperEngine.backupRoot,
            "--scripts-dir", HelperEngine.persistentScriptsDir,
        ]
        if let node = HelperEngine.findNode() {
            args.append(contentsOf: ["--node-bin", node])
        }

        let code = await HelperEngine.runStreaming(executable: python, arguments: args) { [weak self] line in
            Task { @MainActor in self?.appendLog(line) }
        }

        if code == 0 {
            if autoRestart && HelperEngine.isAntigravityRunning(appPath: appPath) {
                busyMessage = "正在重启 Antigravity..."
                _ = await HelperEngine.restartAntigravity(appPath: appPath) { [weak self] line in
                    Task { @MainActor in self?.appendLog(line) }
                }
                setBanner("汉化注入成功，已自动重启 Antigravity！")
            } else {
                setBanner("汉化注入成功！重启 Antigravity 即可生效。")
            }
        } else {
            setBanner("汉化注入失败，请查看下方运行日志。", isError: true)
        }

        await refreshStatus()
        isBusy = false
        busyMessage = ""
    }

    func syncGitHubDicts() async {
        guard !isBusy else { return }
        isBusy = true
        busyMessage = "正在从 GitHub 同步最新词典..."
        bannerMessage = nil
        appendLog("=== 开始同步 GitHub 社区最新词典 ===")

        let python = HelperEngine.findPython()
        let syncScript = "\(HelperEngine.persistentScriptsDir)/sync_github_dicts.py"
        var args = [syncScript, "--out-dir", HelperEngine.persistentScriptsDir]
        if let node = HelperEngine.findNode() {
            args.append(contentsOf: ["--node-bin", node])
        }

        let code = await HelperEngine.runStreaming(executable: python, arguments: args) { [weak self] line in
            Task { @MainActor in self?.appendLog(line) }
        }

        await refreshStatus()
        if code == 0 {
            setBanner("词典同步完成（当前共 \(status.dictCount) 条），可点击「一键汉化」应用。")
        } else {
            setBanner("GitHub 同步失败，请检查网络连接（本地词典未受影响）。", isError: true)
        }

        isBusy = false
        busyMessage = ""
    }

    func restoreOriginal() async {
        guard !isBusy else { return }
        isBusy = true
        busyMessage = "正在还原官方原版..."
        bannerMessage = nil
        appendLog("=== 开始还原官方 Google 签名原版 ===")

        let python = HelperEngine.findPython()
        let patchScript = "\(HelperEngine.persistentScriptsDir)/patch_antigravity.py"
        let args = [
            patchScript,
            "--restore",
            "--target", appPath,
            "--backup-dir", HelperEngine.backupRoot,
            "--scripts-dir", HelperEngine.persistentScriptsDir,
        ]

        let code = await HelperEngine.runStreaming(executable: python, arguments: args) { [weak self] line in
            Task { @MainActor in self?.appendLog(line) }
        }

        if code == 0 {
            if autoRestart && HelperEngine.isAntigravityRunning(appPath: appPath) {
                busyMessage = "正在重启 Antigravity..."
                _ = await HelperEngine.restartAntigravity(appPath: appPath) { [weak self] line in
                    Task { @MainActor in self?.appendLog(line) }
                }
                setBanner("已无损还原官方原版并重启，现在可正常使用应用内更新。")
            } else {
                setBanner("已无损还原官方 Google 签名原版！")
            }
        } else {
            setBanner("还原失败，请查看运行日志。", isError: true)
        }

        await refreshStatus()
        isBusy = false
        busyMessage = ""
    }

    func restartOnly() async {
        guard !isBusy else { return }
        isBusy = true
        busyMessage = "正在重启 Antigravity..."
        bannerMessage = nil
        let ok = await HelperEngine.restartAntigravity(appPath: appPath) { [weak self] line in
            Task { @MainActor in self?.appendLog(line) }
        }
        setBanner(ok ? "已重新启动 Antigravity。" : "重启失败，请查看日志。", isError: !ok)
        await refreshStatus()
        isBusy = false
        busyMessage = ""
    }

    func openBackupFolder() {
        NSWorkspace.shared.open(URL(fileURLWithPath: HelperEngine.backupRoot))
    }

    func copyLogs() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(logs.joined(separator: "\n"), forType: .string)
        setBanner("已复制全部运行日志到剪贴板。")
    }
}

// MARK: - Views

struct StatusBadge: View {
    let status: AppStatus

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(color.opacity(0.13), in: Capsule())
    }

    private var color: Color {
        if !status.exists { return .orange }
        return status.isLocalized ? .green : .blue
    }

    private var label: String {
        if !status.exists { return "未检测到应用" }
        return status.isLocalized ? "已汉化 · v\(status.version)" : "官方原版 · v\(status.version)"
    }
}

struct InfoRow: View {
    let icon: String
    let title: String
    let value: String
    var valueColor: Color = .primary

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(width: 18)
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(valueColor)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}

struct ContentView: View {
    @StateObject private var vm = HelperViewModel()

    var body: some View {
        VStack(spacing: 14) {
            // Header
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.14, green: 0.18, blue: 0.50), Color(red: 0.24, green: 0.45, blue: 0.90)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 44, height: 44)
                    Text("中")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.white)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Antigravity 汉化助手")
                        .font(.system(size: 17, weight: .semibold))
                    Text("ASAR 无损注入 · 自动备份 · 社区词典同步")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                StatusBadge(status: vm.status)

                Button {
                    Task { await vm.refreshStatus() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .medium))
                }
                .buttonStyle(.borderless)
                .help("刷新状态")
                .disabled(vm.isBusy)
            }

            // Feedback Banner
            if let msg = vm.bannerMessage {
                HStack(spacing: 8) {
                    Image(systemName: vm.bannerIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(vm.bannerIsError ? .red : .green)
                    Text(msg)
                        .font(.system(size: 12.5))
                        .lineLimit(2)
                    Spacer()
                    Button {
                        vm.bannerMessage = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    (vm.bannerIsError ? Color.red : Color.green).opacity(0.10),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                )
            }

            // Target Status Card
            VStack(spacing: 9) {
                HStack(spacing: 8) {
                    Image(systemName: "app.badge")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .frame(width: 18)
                    Text("目标应用")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(vm.appPath)
                        .font(.system(size: 12.5, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button("选择…") {
                        vm.chooseAppBundle()
                    }
                    .controlSize(.small)
                    .disabled(vm.isBusy)
                }

                Divider()

                InfoRow(
                    icon: "tag",
                    title: "版本与进程",
                    value: vm.status.exists
                        ? "v\(vm.status.version) · \(vm.status.isRunning ? "运行中" : "未运行")"
                        : "未找到应用",
                    valueColor: vm.status.exists ? (vm.status.isRunning ? .green : .primary) : .orange
                )

                InfoRow(
                    icon: "checkmark.seal",
                    title: "签名状态",
                    value: signatureDescription,
                    valueColor: vm.status.signatureOk ? .primary : .orange
                )

                InfoRow(
                    icon: "externaldrive.badge.checkmark",
                    title: "原版备份",
                    value: vm.status.hasBackup
                        ? "已备份 v\(vm.status.version)（支持无损还原）"
                        : "尚未备份（注入时自动备份）",
                    valueColor: vm.status.hasBackup ? .green : .secondary
                )

                InfoRow(
                    icon: "character.book.closed",
                    title: "汉化词典",
                    value: vm.status.lastSync.isEmpty
                        ? "\(vm.status.dictCount) 条词条 · 27 个原生模块"
                        : "\(vm.status.dictCount) 条词条 · 同步于 \(vm.status.lastSync)"
                )
            }
            .padding(14)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )

            // Primary Action Block
            VStack(spacing: 10) {
                HStack {
                    Toggle("汉化或还原完成后自动重启 Antigravity", isOn: $vm.autoRestart)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12.5))
                        .disabled(vm.isBusy)
                    Spacer()
                    if vm.isBusy {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text(vm.busyMessage)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Button {
                    Task { await vm.applyLocalization() }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "wand.and.stars")
                        Text(vm.status.isLocalized ? "重新注入简体中文汉化" : "一键注入简体中文汉化")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(vm.isBusy || !vm.status.exists)

                HStack(spacing: 10) {
                    Button {
                        Task { await vm.syncGitHubDicts() }
                    } label: {
                        Label("同步 GitHub 词典", systemImage: "arrow.triangle.2.circlepath")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .disabled(vm.isBusy)

                    Button {
                        vm.showRestoreConfirm = true
                    } label: {
                        Label("还原官方原版", systemImage: "arrow.uturn.backward")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .disabled(vm.isBusy || !vm.status.hasBackup)

                    Button {
                        Task { await vm.restartOnly() }
                    } label: {
                        Label("重启应用", systemImage: "power")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .disabled(vm.isBusy || !vm.status.exists)
                }
            }

            // Live Console Log Panel
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("运行日志", systemImage: "terminal")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("打开备份目录") {
                        vm.openBackupFolder()
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 11.5))

                    Button("复制") {
                        vm.copyLogs()
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 11.5))
                    .disabled(vm.logs.isEmpty)

                    Button("清空") {
                        vm.logs.removeAll()
                    }
                    .buttonStyle(.link)
                    .font(.system(size: 11.5))
                    .disabled(vm.logs.isEmpty)
                }

                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 3) {
                            if vm.logs.isEmpty {
                                Text("就绪。点击上方「一键注入简体中文汉化」或「同步 GitHub 词典」开始操作。")
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                                    .padding(8)
                            } else {
                                ForEach(Array(vm.logs.enumerated()), id: \.offset) { idx, line in
                                    Text(line)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(line.contains("❌") ? .red : (line.contains("✅") ? .green : .primary))
                                        .textSelection(.enabled)
                                        .id(idx)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                    }
                    .onChange(of: vm.logs.count) { _, newCount in
                        if newCount > 0 {
                            withAnimation(.easeOut(duration: 0.15)) {
                                proxy.scrollTo(newCount - 1, anchor: .bottom)
                            }
                        }
                    }
                }
                .frame(minHeight: 140, maxHeight: .infinity)
                .background(Color(nsColor: .textBackgroundColor).opacity(0.75), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                )
            }

            // Workflow Tip
            HStack(spacing: 6) {
                Image(systemName: "info.circle")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Text("官方更新流程：先点「还原官方原版」→ 更新 Antigravity → 再点「同步 GitHub 词典」与「一键汉化」")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding(18)
        .frame(minWidth: 560, idealWidth: 580, minHeight: 580, idealHeight: 620)
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard let item = providers.first else { return false }
            _ = item.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.pathExtension == "app" else { return }
                Task { @MainActor in
                    vm.appPath = url.path
                    await vm.refreshStatus()
                }
            }
            return true
        }
        .alert("还原为官方原版？", isPresented: $vm.showRestoreConfirm) {
            Button("取消", role: .cancel) {}
            Button("确认还原", role: .destructive) {
                Task { await vm.restoreOriginal() }
            }
        } message: {
            Text("将把 \(vm.appPath) (v\(vm.status.version)) 无损恢复为官方 Google 签名原版（英文界面），恢复后可正常使用应用内自动更新。")
        }
    }

    private var signatureDescription: String {
        guard vm.status.exists else { return "—" }
        if vm.status.isAdhoc {
            return vm.status.signatureOk ? "本地 ad-hoc 签名 · 校验通过" : "本地签名异常"
        }
        if !vm.status.teamId.isEmpty && vm.status.teamId != "not set" {
            return vm.status.signatureOk
                ? "Google 官方签名 (\(vm.status.teamId)) · 校验通过"
                : "官方签名不完整 (\(vm.status.teamId))"
        }
        return vm.status.signatureOk ? "签名校验通过" : "未签名或校验未通过"
    }
}

// MARK: - App Entry

@main
struct AntigravityZhHelperApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        WindowGroup("Antigravity 汉化助手") {
            ContentView()
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
