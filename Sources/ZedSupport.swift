import AppKit
import Darwin
import Foundation
import SwiftUI

// MARK: - Zed Native Status Inspector

enum ZedInspector {
    static let defaultAppPath = "/Applications/Zed.app"
    static let bundleIdPrefix = "dev.zed.Zed"
    static let dylibName = "libzedzh.dylib"
    static let dylibLoadPath = "@executable_path/../Frameworks/libzedzh.dylib"
    static let dictFileName = "zed_dict_zh_cn.json"
    static let syncMetaFileName = "zed_sync_meta.json"

    struct BundleInfo {
        let bundleId: String
        let executable: String
        let version: String
    }

    static func readBundleInfo(appPath: String) -> BundleInfo? {
        let plistPath = "\(appPath)/Contents/Info.plist"
        guard let data = FileManager.default.contents(atPath: plistPath),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return nil
        }
        return BundleInfo(
            bundleId: (plist["CFBundleIdentifier"] as? String) ?? "",
            executable: (plist["CFBundleExecutable"] as? String) ?? "zed",
            version: (plist["CFBundleShortVersionString"] as? String) ?? "未知"
        )
    }

    static func isZedBundle(appPath: String) -> Bool {
        readBundleInfo(appPath: appPath)?.bundleId.hasPrefix(bundleIdPrefix) == true
    }

    /// Fast native inspection (no subprocesses): bundle info, injection marker, dictionary, backups, signature.
    static func inspectFast(appPath: String, backupRoot: String, scriptsDir: String) -> AppStatus {
        let fm = FileManager.default
        let normalizedPath = URL(fileURLWithPath: appPath).standardizedFileURL.path
        let info = readBundleInfo(appPath: normalizedPath)
        let exeName = info?.executable ?? "zed"
        let exePath = "\(normalizedPath)/Contents/MacOS/\(exeName)"
        let exists = (info?.bundleId.hasPrefix(bundleIdPrefix) ?? false) && fm.fileExists(atPath: exePath)

        var status = AppStatus(exists: exists, appPath: normalizedPath)

        let zedBackupRoot = HelperEngine.zedBackupRoot(backupRoot)
        if let entries = try? fm.contentsOfDirectory(atPath: zedBackupRoot) {
            status.backupVersions = entries
                .filter { fm.fileExists(atPath: "\(zedBackupRoot)/\($0)/\(exeName).orig") }
                .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
        }

        if let data = fm.contents(atPath: "\(scriptsDir)/\(dictFileName)"),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            status.dictCount = obj.count
        }
        if let data = fm.contents(atPath: "\(scriptsDir)/\(syncMetaFileName)"),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let ts = obj["lastSync"] as? String {
            status.lastSync = ts
        }

        if exists, let info {
            status.version = info.version
            status.hasBackup = fm.fileExists(atPath: "\(zedBackupRoot)/\(info.version)/\(exeName).orig")
            status.isLocalized = fm.fileExists(atPath: "\(normalizedPath)/Contents/Frameworks/\(dylibName)")
                && binaryHasInjection(exePath: exePath)

            let sig = NativeStatusInspector.readSigningInfo(appPath: normalizedPath)
            status.isAdhoc = sig.isAdhoc
            status.teamId = sig.teamId
            status.signatureOk = sig.hasSignature
            status.signatureVerified = false
            status.permission = probeWritePermission(appPath: normalizedPath)
        }

        status.isRunning = HelperEngine.isZedRunning(appPath: normalizedPath)
        return status
    }

    /// Scans the Mach-O header region (first slice) for our LC_LOAD_WEAK_DYLIB path.
    static func binaryHasInjection(exePath: String) -> Bool {
        guard let fh = FileHandle(forReadingAtPath: exePath) else { return false }
        defer { try? fh.close() }
        guard var data = try? fh.read(upToCount: 64 * 1024), data.count >= 8 else { return false }
        let needle = Data(dylibLoadPath.utf8)
        // Universal binaries: first slice header sits at an aligned offset inside the fat file
        let magic = data.prefix(4).withUnsafeBytes { $0.load(as: UInt32.self) }
        if magic == 0xBEBAFECA || magic == 0xBFBAFECA {
            let sliceOffset = data.withUnsafeBytes { raw -> UInt64 in
                let b = raw.bindMemory(to: UInt8.self)
                if magic == 0xBEBAFECA {
                    return UInt64(b[16]) << 24 | UInt64(b[17]) << 16 | UInt64(b[18]) << 8 | UInt64(b[19])
                }
                var v: UInt64 = 0
                for i in 16..<24 { v = v << 8 | UInt64(b[i]) }
                return v
            }
            guard (try? fh.seek(toOffset: sliceOffset)) != nil,
                  let slice = try? fh.read(upToCount: 64 * 1024) else { return false }
            data = slice
        }
        return data.range(of: needle) != nil
    }

    /// Non-destructive O_RDWR open probe (no bytes written) on files inside Zed.app guarded by App Management.
    static func probeWritePermission(appPath: String) -> AppPermissionState {
        let targets = [
            "\(appPath)/Contents/Info.plist",
            "\(appPath)/Contents/_CodeSignature/CodeResources",
        ]
        for target in targets where FileManager.default.fileExists(atPath: target) {
            let fd = Darwin.open(target, O_RDWR)
            if fd >= 0 {
                Darwin.close(fd)
                continue
            }
            let err = errno
            if err == EACCES || err == EROFS { return .needsFileOwnership }
            return .needsAppManagement
        }
        return .granted
    }
}

// MARK: - Zed Process / Paths

extension HelperEngine {
    static func zedBackupRoot(_ root: String = HelperEngine.backupRoot) -> String {
        "\(root)/zed"
    }

    static var bundledZedDylibPath: String? {
        guard let path = Bundle.main.privateFrameworksPath.map({ "\($0)/\(ZedInspector.dylibName)" }),
              FileManager.default.fileExists(atPath: path) else {
            return nil
        }
        return path
    }

    private static func isZedApp(_ app: NSRunningApplication, appPath: String) -> Bool {
        if let bid = app.bundleIdentifier, bid.hasPrefix(ZedInspector.bundleIdPrefix) {
            return true
        }
        let target = URL(fileURLWithPath: appPath).standardizedFileURL.path
        return app.bundleURL?.standardizedFileURL.path == target
    }

    static func isZedRunning(appPath: String) -> Bool {
        NSWorkspace.shared.runningApplications.contains { isZedApp($0, appPath: appPath) }
    }

    static func restartZed(appPath: String, onLines: @escaping @Sendable ([String]) -> Void) async -> Bool {
        onLines(["[重启] 正在关闭 Zed..."])
        let running = NSWorkspace.shared.runningApplications.filter { isZedApp($0, appPath: appPath) }
        for app in running {
            app.terminate()
        }
        for _ in 0..<30 {
            if !isZedRunning(appPath: appPath) { break }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        if isZedRunning(appPath: appPath) {
            onLines(["⚠️ Zed 未在 9 秒内退出（可能有未保存的文件），请手动保存后关闭 Zed 再重新打开。"])
            return false
        }
        onLines(["[重启] 正在启动 \(appPath)..."])
        let code = await runStreaming(executable: "/usr/bin/open", arguments: [appPath], onLines: onLines)
        if code == 0 {
            onLines(["✅ Zed 已重新启动！"])
            return true
        }
        onLines(["❌ 启动 Zed 失败（退出码 \(code)）"])
        return false
    }
}

// MARK: - Zed Store Actions

extension HelperStore {
    var zedHeroHeadline: String {
        if !zedStatus.exists { return "未找到 Zed" }
        return zedStatus.isLocalized ? "简体中文已启用" : "官方英文原版"
    }

    var zedHeroSubtitle: String {
        if isBusy && busyTarget == .zed && !busyMessage.isEmpty {
            return busyMessage
        }
        if !zedStatus.exists {
            return "选择 Zed.app 路径，或直接将 Zed.app 拖入窗口"
        }
        let runningTag = zedStatus.isRunning ? "运行中" : "未运行"
        if zedStatus.isLocalized {
            return "v\(zedStatus.version) · \(runningTag) · 编辑器正文与终端保持原样不翻译"
        }
        return "v\(zedStatus.version) · \(runningTag) · 点击下方按钮一键注入简体中文界面"
    }

    var zedShortSignatureLabel: String {
        guard zedStatus.exists else { return "未检测" }
        if zedStatus.isAdhoc {
            return zedStatus.signatureOk ? "本地签名" : "签名异常"
        }
        if !zedStatus.teamId.isEmpty && zedStatus.teamId != "not set" {
            return zedStatus.signatureOk ? "Zed 官方" : "签名异常"
        }
        return zedStatus.signatureOk ? "校验通过" : "未签名"
    }

    var zedFormattedDictCount: String {
        NumberFormatter.localizedString(from: NSNumber(value: zedStatus.dictCount), number: .decimal)
    }

    var zedCompactLastSync: String {
        guard !zedStatus.lastSync.isEmpty else { return "内置词典" }
        let parts = zedStatus.lastSync.split(separator: " ")
        if parts.count == 2 {
            let dateSub = parts[0].count >= 10 ? String(parts[0].dropFirst(5)) : String(parts[0])
            let timeSub = parts[1].count >= 5 ? String(parts[1].prefix(5)) : String(parts[1])
            return "\(dateSub) \(timeSub)"
        }
        return zedStatus.lastSync
    }

    func refreshZedStatus() async {
        let target = zedAppPath
        let backupRoot = HelperEngine.backupRoot
        let scriptsDir = HelperEngine.persistentScriptsDir

        let fast = await Task.detached(priority: .userInitiated) {
            ZedInspector.inspectFast(appPath: target, backupRoot: backupRoot, scriptsDir: scriptsDir)
        }.value
        guard zedAppPath == target else { return }
        zedStatus = fast

        async let strictSig = Task.detached(priority: .utility) {
            fast.exists ? NativeStatusInspector.verifySignatureStrict(appPath: target) : false
        }.value
        async let records = Task.detached(priority: .utility) {
            HelperEngine.scanBackupRecords(
                versions: fast.backupVersions,
                currentVersion: fast.version,
                root: HelperEngine.zedBackupRoot(backupRoot),
                markerFile: "\(ZedInspector.readBundleInfo(appPath: target)?.executable ?? "zed").orig"
            )
        }.value
        let (sigOk, recs) = await (strictSig, records)
        guard zedAppPath == target else { return }
        var updated = zedStatus
        updated.signatureOk = sigOk
        updated.signatureVerified = true
        zedStatus = updated
        zedBackupRecords = recs
    }

    func chooseZedBundle() {
        let panel = NSOpenPanel()
        panel.title = "选择 Zed.app"
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        if panel.runModal() == .OK, let url = panel.url {
            zedAppPath = url.path
            Task { await refreshZedStatus() }
        }
    }

    private func runZedScript(_ args: [String]) async -> Int32 {
        let python = HelperEngine.findPython()
        return await HelperEngine.runStreaming(executable: python, arguments: args) { [weak self] lines in
            Task { @MainActor in self?.appendLogs(lines) }
        }
    }

    private func beginBusy(_ message: String, target: AppTab) {
        isBusy = true
        busyTarget = target
        busyMessage = message
        bannerMessage = nil
    }

    private func endBusy() {
        isBusy = false
        busyTarget = nil
        busyMessage = ""
    }

    func applyZedLocalization() async {
        guard !isBusy else { return }
        guard zedStatus.exists else {
            setBanner("未检测到有效的 Zed.app，请检查应用路径。", isError: true)
            return
        }
        guard await ensureWritePermission(for: .zedLocalize) else { return }
        beginBusy("正在注入 Zed 简体中文界面...", target: .zed)
        appendLog("=== 开始注入 Zed 中文汉化 (\(zedAppPath)) ===")

        await Task.detached(priority: .utility) { HelperEngine.ensureScriptsReady() }.value
        let scripts = HelperEngine.persistentScriptsDir
        let dylib = HelperEngine.bundledZedDylibPath ?? "\(scripts)/\(ZedInspector.dylibName)"
        let code = await runZedScript([
            "\(scripts)/patch_zed.py",
            "--target", zedAppPath,
            "--backup-dir", HelperEngine.backupRoot,
            "--scripts-dir", scripts,
            "--dylib", dylib,
        ])

        if code == 0 {
            if zedAutoRestart && HelperEngine.isZedRunning(appPath: zedAppPath) {
                busyMessage = "正在重启 Zed..."
                let ok = await HelperEngine.restartZed(appPath: zedAppPath) { [weak self] lines in
                    Task { @MainActor in self?.appendLogs(lines) }
                }
                setBanner(ok ? "Zed 汉化注入成功，已自动重启！" : "Zed 汉化注入成功，请手动重启 Zed 生效。")
            } else {
                setBanner("Zed 汉化注入成功，重启 Zed 即可生效。")
            }
        } else {
            setBanner("Zed 汉化注入失败，请前往「控制台」查看详细日志。", isError: true)
        }
        await refreshZedStatus()
        endBusy()
    }

    func restoreZed() async {
        guard !isBusy else { return }
        guard await ensureWritePermission(for: .zedRestore) else { return }
        beginBusy("正在还原 Zed 官方原版...", target: .zed)
        appendLog("=== 开始还原 Zed 官方签名原版 ===")

        await Task.detached(priority: .utility) { HelperEngine.ensureScriptsReady() }.value
        let scripts = HelperEngine.persistentScriptsDir
        let code = await runZedScript([
            "\(scripts)/patch_zed.py",
            "--restore",
            "--target", zedAppPath,
            "--backup-dir", HelperEngine.backupRoot,
        ])

        if code == 0 {
            if zedAutoRestart && HelperEngine.isZedRunning(appPath: zedAppPath) {
                busyMessage = "正在重启 Zed..."
                _ = await HelperEngine.restartZed(appPath: zedAppPath) { [weak self] lines in
                    Task { @MainActor in self?.appendLogs(lines) }
                }
            }
            setBanner("已无损还原 Zed 官方签名原版！")
        } else {
            setBanner("Zed 还原失败，请前往「控制台」查看详细日志。", isError: true)
        }
        await refreshZedStatus()
        endBusy()
    }

    func syncZedDict() async {
        guard !isBusy else { return }
        beginBusy("正在同步 Zed 社区词典...", target: .zed)
        appendLog("=== 开始同步 Zed 社区最新词典 ===")

        await Task.detached(priority: .utility) { HelperEngine.ensureScriptsReady() }.value
        let scripts = HelperEngine.persistentScriptsDir
        let code = await runZedScript(["\(scripts)/sync_zed_dict.py", "--out-dir", scripts])

        await refreshZedStatus()
        if code == 0 {
            setBanner(zedStatus.isLocalized
                      ? "Zed 词典已更新（共 \(zedFormattedDictCount) 条），重新注入后生效。"
                      : "Zed 词典已更新（共 \(zedFormattedDictCount) 条），可立即点击注入。")
        } else {
            setBanner("Zed 词典同步失败，请检查网络连接（本地词典不受影响）。", isError: true)
        }
        endBusy()
    }

    func restartZedOnly() async {
        guard !isBusy else { return }
        beginBusy("正在重启 Zed...", target: .zed)
        let ok = await HelperEngine.restartZed(appPath: zedAppPath) { [weak self] lines in
            Task { @MainActor in self?.appendLogs(lines) }
        }
        setBanner(ok ? "已重新启动 Zed。" : "重启 Zed 失败，请查看控制台日志。", isError: !ok)
        await refreshZedStatus()
        endBusy()
    }
}
