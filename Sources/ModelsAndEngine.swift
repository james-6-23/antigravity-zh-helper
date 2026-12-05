import AppKit
import Darwin
import Foundation
import Observation
import Security
import SwiftUI

// MARK: - Permission & Navigation Models

enum AppPermissionState: String, Codable, Equatable, Sendable {
    case unknown
    case granted
    case needsAppManagement   // EPERM (1): macOS TCC App Management permission required
    case needsFileOwnership   // EACCES (13): POSIX owner/permissions block writing

    var isGranted: Bool { self == .granted }

    var shortLabel: String {
        switch self {
        case .granted: return "已授权"
        case .needsAppManagement: return "未授权"
        case .needsFileOwnership: return "只读受限"
        case .unknown: return "待检测"
        }
    }
}

enum PendingProtectedAction: Sendable {
    case localize
    case restore
    case zedLocalize
    case zedRestore

    var actionTitle: String {
        switch self {
        case .localize, .zedLocalize: return "注入简体中文汉化"
        case .restore, .zedRestore: return "还原官方原版"
        }
    }

    var isZed: Bool {
        self == .zedLocalize || self == .zedRestore
    }
}

enum AppTab: String, CaseIterable, Identifiable, Sendable {
    case overview
    case zed
    case console
    case backups

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Antigravity"
        case .zed: return "Zed"
        case .console: return "控制台"
        case .backups: return "备份"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: return "sparkles"
        case .zed: return "chevron.left.forwardslash.chevron.right"
        case .console: return "terminal"
        case .backups: return "archivebox"
        }
    }
}

/// Which application a protected (App Management gated) operation targets.
struct PermissionContext: Sendable, Equatable {
    let appName: String
    let appPath: String
    let permission: AppPermissionState
}

enum LogLevel: String, Sendable {
    case info
    case success
    case warning
    case error
    case section

    var color: Color {
        switch self {
        case .info: return .primary
        case .success: return .green
        case .warning: return .orange
        case .error: return .red
        case .section: return .cyan
        }
    }

    static func classify(_ message: String) -> LogLevel {
        if message.contains("❌") || message.localizedCaseInsensitiveContains("error") || message.contains("失败") {
            return .error
        }
        if message.contains("✅") || message.contains("成功") || message.contains("完成") {
            return .success
        }
        if message.contains("⚠️") || message.contains("警告") || message.contains("异常") {
            return .warning
        }
        if message.hasPrefix("===") || message.hasPrefix("[") {
            return .section
        }
        return .info
    }
}

enum LogFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case success
    case issues
    case stages

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "全部"
        case .success: return "成功"
        case .issues: return "异常"
        case .stages: return "步骤"
        }
    }

    func matches(_ entry: LogEntry) -> Bool {
        switch self {
        case .all: return true
        case .success: return entry.level == .success
        case .issues: return entry.level == .error || entry.level == .warning
        case .stages: return entry.level == .section
        }
    }
}

struct LogEntry: Identifiable, Hashable, Sendable {
    let id = UUID()
    let timestamp: String
    let message: String
    let level: LogLevel

    var formattedLine: String {
        "[\(timestamp)] \(message)"
    }
}

struct BackupRecord: Identifiable, Hashable, Sendable {
    var id: String { path }
    let version: String
    let path: String
    let sizeBytes: Int64
    let modifiedDate: Date?
    let isCurrentVersion: Bool

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }

    var formattedDate: String {
        guard let modifiedDate else { return "未知时间" }
        return BackupRecord.dateFormatter.string(from: modifiedDate)
    }

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        return df
    }()
}

// MARK: - Core Status Model

struct AppStatus: Codable, Sendable, Equatable {
    var exists: Bool = false
    var appPath: String = "/Applications/Antigravity.app"
    var version: String = "未知"
    var isLocalized: Bool = false
    var isAdhoc: Bool = false
    var teamId: String = ""
    var signatureOk: Bool = false
    var signatureVerified: Bool = false
    var hasBackup: Bool = false
    var backupVersions: [String] = []
    var dictCount: Int = 0
    var lastSync: String = ""
    var isRunning: Bool = false
    var permission: AppPermissionState = .unknown

    var hasWritePermission: Bool {
        permission == .granted
    }
}

// MARK: - Pure Swift Native Status Inspector (< 5ms, Zero Python Subprocess!)

enum NativeStatusInspector {
    private static let patchMarkers = [
        "__ANTIGRAVITY_ZH_CN_V2_START__",
        "__ANTIGRAVITY_ZH_CN_PATCH_V1__",
    ]

    /// Fast synchronous-friendly native inspection: Info.plist, ASAR preload marker,
    /// dictionary count, sync_meta, backup versions, and Security.framework signing info.
    /// Typically completes in 2–5 ms without spawning any subprocesses.
    static func inspectFast(appPath: String, backupRoot: String, scriptsDir: String) -> AppStatus {
        let fm = FileManager.default
        let normalizedPath = URL(fileURLWithPath: appPath).standardizedFileURL.path
        let plistPath = "\(normalizedPath)/Contents/Info.plist"
        let asarPath = "\(normalizedPath)/Contents/Resources/app.asar"
        let exists = fm.fileExists(atPath: plistPath) && fm.fileExists(atPath: asarPath)

        var status = AppStatus(exists: exists, appPath: normalizedPath)

        // 1. Scan backup versions directory
        if let entries = try? fm.contentsOfDirectory(atPath: backupRoot) {
            status.backupVersions = entries
                .sorted(by: >)
                .filter { fm.fileExists(atPath: "\(backupRoot)/\($0)/app.asar.orig") }
        }

        // 2. Dictionary entry count & last sync timestamp
        let dictPath = "\(scriptsDir)/super_dict_zh_cn.json"
        if let data = fm.contents(atPath: dictPath),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            status.dictCount = obj.count
        }
        let metaPath = "\(scriptsDir)/sync_meta.json"
        if let data = fm.contents(atPath: metaPath),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let ts = obj["lastSync"] as? String {
            status.lastSync = ts
        }

        // 3. Target app Info.plist, ASAR patch marker, and fast Security signing metadata
        if exists {
            if let plistData = fm.contents(atPath: plistPath),
               let plist = try? PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any],
               let ver = plist["CFBundleShortVersionString"] as? String {
                status.version = ver
            }

            status.hasBackup = fm.fileExists(atPath: "\(backupRoot)/\(status.version)/app.asar.orig")
            status.isLocalized = checkAsarLocalized(asarPath: asarPath)

            let sigInfo = readSigningInfo(appPath: normalizedPath)
            status.isAdhoc = sigInfo.isAdhoc
            status.teamId = sigInfo.teamId
            // Optimistic initial display before async strict verify settles
            status.signatureOk = sigInfo.hasSignature
            status.signatureVerified = false

            // Non-destructive zero-byte write-open probe for macOS TCC App Management
            status.permission = probeWritePermission(appPath: normalizedPath)
        }

        status.isRunning = HelperEngine.isAntigravityRunning(appPath: normalizedPath)
        return status
    }

    /// Checks macOS App Management TCC permission (and POSIX writability) on target .app
    /// by opening Info.plist & app.asar with O_RDWR and closing immediately without writing a byte.
    /// Leaves code signatures 100% intact and automatically registers this app in System Settings -> App Management if denied.
    static func probeWritePermission(appPath: String) -> AppPermissionState {
        let normalizedPath = URL(fileURLWithPath: appPath).standardizedFileURL.path
        let probeTargets = [
            "\(normalizedPath)/Contents/Info.plist",
            "\(normalizedPath)/Contents/Resources/app.asar",
        ]

        for target in probeTargets {
            let fd = Darwin.open(target, O_RDWR)
            if fd >= 0 {
                Darwin.close(fd)
            } else {
                let err = errno
                if err == EPERM {
                    return .needsAppManagement
                }
                if err == EACCES || err == EROFS {
                    return .needsFileOwnership
                }
                return .needsAppManagement
            }
        }
        return .granted
    }

    /// Strict native Security.framework signature validation (runs off main thread).
    static func verifySignatureStrict(appPath: String) -> Bool {
        let url = URL(fileURLWithPath: appPath).standardizedFileURL as CFURL
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url, [], &staticCode) == errSecSuccess,
              let code = staticCode else {
            return false
        }
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate)
        return SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess
    }

    static func readSigningInfo(appPath: String) -> (hasSignature: Bool, isAdhoc: Bool, teamId: String) {
        let url = URL(fileURLWithPath: appPath).standardizedFileURL as CFURL
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url, [], &staticCode) == errSecSuccess,
              let code = staticCode else {
            return (false, false, "")
        }
        var infoCF: CFDictionary?
        let status = SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &infoCF)
        guard status == errSecSuccess, let info = infoCF as? [String: Any] else {
            return (false, false, "")
        }
        let teamId = (info[kSecCodeInfoTeamIdentifier as String] as? String) ?? ""
        let flagsRaw = (info[kSecCodeInfoFlags as String] as? UInt32) ?? 0
        // SecCodeSignatureFlags.adhoc == 0x0002
        let isAdhoc = (flagsRaw & 0x0002) != 0
        let hasIdentifier = info[kSecCodeInfoIdentifier as String] != nil
        return (hasIdentifier, isAdhoc, teamId)
    }

    /// Parses Electron ASAR header natively in Swift and checks dist/preload.js for patch markers (~0.8ms).
    private static func checkAsarLocalized(asarPath: String) -> Bool {
        guard let fh = FileHandle(forReadingAtPath: asarPath) else { return false }
        defer { try? fh.close() }

        guard let prefixData = try? fh.read(upToCount: 16), prefixData.count == 16 else { return false }
        let p1 = prefixData.withUnsafeBytes { $0.load(fromByteOffset: 4, as: UInt32.self).littleEndian }
        let p3 = prefixData.withUnsafeBytes { $0.load(fromByteOffset: 12, as: UInt32.self).littleEndian }
        guard p3 > 0 && p3 < 32 * 1024 * 1024 else { return false }

        guard let headerData = try? fh.read(upToCount: Int(p3)), headerData.count == Int(p3),
              let header = try? JSONSerialization.jsonObject(with: headerData) as? [String: Any],
              let files = header["files"] as? [String: Any],
              let dist = files["dist"] as? [String: Any],
              let distFiles = dist["files"] as? [String: Any],
              let preload = distFiles["preload.js"] as? [String: Any],
              let offsetStr = preload["offset"] as? String,
              let offset = UInt64(offsetStr),
              let sizeNum = preload["size"] as? NSNumber else {
            return false
        }

        let base = UInt64(8) + UInt64(p1)
        let size = sizeNum.intValue
        guard size > 0 && size < 16 * 1024 * 1024 else { return false }

        do {
            try fh.seek(toOffset: base + offset)
            guard let preloadData = try fh.read(upToCount: size),
                  let preloadText = String(data: preloadData, encoding: .utf8) else {
                return false
            }
            return patchMarkers.contains { preloadText.contains($0) }
        } catch {
            return false
        }
    }
}

// MARK: - Process Engine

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

        let alwaysRefresh = [
            "patch_antigravity.py",
            "apply_js_patches.js",
            "sync_github_dicts.py",
            "patch_zed.py",
            "sync_zed_dict.py",
            "zed_dict_overrides.json",
        ]
        let copyIfMissing = [
            "super_dict_zh_cn.json",
            "preload_runtime_zh_cn.js",
            "main_patches_zh_cn.js",
            "zed_dict_zh_cn.json",
        ]

        func syncFile(src: String, target: String) {
            guard fm.fileExists(atPath: src) else { return }
            if let sAttr = try? fm.attributesOfItem(atPath: src),
               let tAttr = try? fm.attributesOfItem(atPath: target),
               let sSize = sAttr[.size] as? NSNumber,
               let tSize = tAttr[.size] as? NSNumber,
               let sDate = sAttr[.modificationDate] as? Date,
               let tDate = tAttr[.modificationDate] as? Date,
               sSize == tSize && abs(sDate.timeIntervalSince(tDate)) < 1.0 {
                return
            }
            try? fm.removeItem(atPath: target)
            try? fm.copyItem(atPath: src, toPath: target)
        }

        for name in alwaysRefresh {
            syncFile(src: "\(bundledScripts)/\(name)", target: "\(dst)/\(name)")
        }
        if let dylibSrc = bundledZedDylibPath {
            syncFile(src: dylibSrc, target: "\(dst)/\(ZedInspector.dylibName)")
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

    static func scanBackupRecords(
        versions: [String],
        currentVersion: String,
        root: String = HelperEngine.backupRoot,
        markerFile: String = "app.asar.orig"
    ) -> [BackupRecord] {
        let fm = FileManager.default
        return versions.map { ver in
            let dirPath = "\(root)/\(ver)"
            let dirURL = URL(fileURLWithPath: dirPath)
            let attrs = try? fm.attributesOfItem(atPath: "\(dirPath)/\(markerFile)")
            let modDate = attrs?[.modificationDate] as? Date
            let totalSize = directorySize(at: dirURL, fileManager: fm)
            return BackupRecord(
                version: ver,
                path: dirPath,
                sizeBytes: totalSize,
                modifiedDate: modDate,
                isCurrentVersion: ver == currentVersion
            )
        }
    }

    private static func directorySize(at url: URL, fileManager: FileManager) -> Int64 {
        guard let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true,
                  let size = values.fileSize else {
                continue
            }
            total += Int64(size)
        }
        return total
    }

    static func runStreaming(
        executable: String,
        arguments: [String],
        onLines: @escaping @Sendable ([String]) -> Void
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
                    let lines = str.components(separatedBy: .newlines).filter { !$0.isEmpty }
                    if !lines.isEmpty {
                        onLines(lines)
                    }
                }
            }

            proc.terminationHandler = { p in
                handle.readabilityHandler = nil
                let rem = handle.readDataToEndOfFile()
                if !rem.isEmpty, let str = String(data: rem, encoding: .utf8) {
                    let lines = str.components(separatedBy: .newlines).filter { !$0.isEmpty }
                    if !lines.isEmpty {
                        onLines(lines)
                    }
                }
                continuation.resume(returning: p.terminationStatus)
            }

            do {
                try proc.run()
            } catch {
                onLines(["❌ 启动子进程失败：\(error.localizedDescription)"])
                continuation.resume(returning: -1)
            }
        }
    }

    static func restartAntigravity(appPath: String, onLines: @escaping @Sendable ([String]) -> Void) async -> Bool {
        onLines(["[重启] 正在关闭 Antigravity..."])
        let runningApps = NSWorkspace.shared.runningApplications.filter {
            $0.bundleIdentifier == "com.google.antigravity"
                || $0.bundleURL?.standardizedFileURL.path == URL(fileURLWithPath: appPath).standardizedFileURL.path
        }

        for app in runningApps {
            kill(app.processIdentifier, SIGTERM)
        }

        for _ in 0..<25 {
            if !isAntigravityRunning(appPath: appPath) { break }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }

        if isAntigravityRunning(appPath: appPath) {
            for app in NSWorkspace.shared.runningApplications where app.bundleIdentifier == "com.google.antigravity" {
                app.forceTerminate()
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }

        onLines(["[重启] 正在启动 \(appPath)..."])
        let openCode = await runStreaming(executable: "/usr/bin/open", arguments: [appPath], onLines: onLines)
        if openCode == 0 {
            onLines(["✅ Antigravity 已重新启动！"])
            return true
        } else {
            onLines(["❌ 启动 Antigravity 失败（退出码 \(openCode)）"])
            return false
        }
    }
}

// MARK: - Fine-Grained @Observable Store

@MainActor
@Observable
final class HelperStore {
    var selectedTab: AppTab = .overview
    var appPath: String = "/Applications/Antigravity.app"
    var status: AppStatus = AppStatus()
    var backupRecords: [BackupRecord] = []
    var autoRestart: Bool = true

    // Zed tab state
    var zedAppPath: String = ZedInspector.defaultAppPath
    var zedStatus: AppStatus = AppStatus(appPath: ZedInspector.defaultAppPath)
    var zedBackupRecords: [BackupRecord] = []
    var zedAutoRestart: Bool = true
    var showZedRestoreConfirm: Bool = false

    var isBusy: Bool = false
    var busyTarget: AppTab? = nil
    var isRefreshing: Bool = false
    var busyMessage: String = ""
    var logs: [LogEntry] = []
    var logFilter: LogFilter = .all
    var logSearchText: String = ""
    var autoScrollLogs: Bool = true
    var showRestoreConfirm: Bool = false
    var showPermissionSheet: Bool = false
    var pendingProtectedAction: PendingProtectedAction? = nil
    var bannerMessage: String? = nil
    var bannerIsError: Bool = false
    var isDropTargeted: Bool = false

    // Incrementally maintained log counters (O(1) read instead of O(N) full scan per view body)
    private(set) var issueLogCount: Int = 0
    private(set) var successLogCount: Int = 0
    private(set) var stageLogCount: Int = 0

    @ObservationIgnored
    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    @ObservationIgnored
    private static let decimalFormatter: NumberFormatter = {
        let nf = NumberFormatter()
        nf.numberStyle = .decimal
        return nf
    }()

    var filteredLogs: [LogEntry] {
        let query = logSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if logFilter == .all && query.isEmpty {
            return logs
        }
        return logs.filter { entry in
            guard logFilter.matches(entry) else { return false }
            if query.isEmpty { return true }
            return entry.message.localizedCaseInsensitiveContains(query)
                || entry.timestamp.localizedCaseInsensitiveContains(query)
        }
    }

    var latestLogLine: String {
        logs.last?.message ?? ""
    }

    var formattedDictCount: String {
        Self.decimalFormatter.string(from: NSNumber(value: status.dictCount)) ?? "\(status.dictCount)"
    }

    var compactLastSync: String {
        guard !status.lastSync.isEmpty else { return "内置词典" }
        // "2026-12-02 05:18:36" -> "12-02 05:18"
        let parts = status.lastSync.split(separator: " ")
        if parts.count == 2 {
            let dateSub = parts[0].count >= 10 ? String(parts[0].dropFirst(5)) : String(parts[0])
            let timeSub = parts[1].count >= 5 ? String(parts[1].prefix(5)) : String(parts[1])
            return "\(dateSub) \(timeSub)"
        }
        return status.lastSync
    }

    var shortSignatureLabel: String {
        guard status.exists else { return "未检测" }
        if status.isAdhoc {
            return status.signatureOk ? "本地签名" : "签名异常"
        }
        if !status.teamId.isEmpty && status.teamId != "not set" {
            return status.signatureOk ? "Google 官方" : "签名异常"
        }
        return status.signatureOk ? "校验通过" : "未签名"
    }

    var heroHeadline: String {
        if !status.exists { return "未找到 Antigravity" }
        return status.isLocalized ? "简体中文已启用" : "官方英文原版"
    }

    var activePermissionContext: PermissionContext {
        let isZed = pendingProtectedAction?.isZed ?? (selectedTab == .zed)
        if isZed {
            return PermissionContext(appName: "Zed", appPath: zedAppPath, permission: zedStatus.permission)
        }
        return PermissionContext(appName: "Antigravity", appPath: appPath, permission: status.permission)
    }

    var heroSubtitle: String {
        if isBusy && busyTarget == .overview && !busyMessage.isEmpty {
            return busyMessage
        }
        if !status.exists {
            return "选择应用路径，或直接将 Antigravity.app 拖入窗口"
        }
        let runningTag = status.isRunning ? "运行中" : "未运行"
        if status.isLocalized {
            return "v\(status.version) · \(runningTag) · 顶部菜单栏「视图 → 界面汉化」可随时切换"
        }
        return "v\(status.version) · \(runningTag) · 点击下方按钮一键无损注入简体中文"
    }

    init(autoLoad: Bool = true) {
        guard autoLoad else { return }
        // Fast native status load on frame 1 (< 5ms) + off-main script sync & strict sig verify
        let target = appPath
        let zedTarget = zedAppPath
        self.status = NativeStatusInspector.inspectFast(
            appPath: target,
            backupRoot: HelperEngine.backupRoot,
            scriptsDir: HelperEngine.persistentScriptsDir
        )
        self.zedStatus = ZedInspector.inspectFast(
            appPath: zedTarget,
            backupRoot: HelperEngine.backupRoot,
            scriptsDir: HelperEngine.persistentScriptsDir
        )

        Task {
            await Task.detached(priority: .utility) {
                HelperEngine.ensureScriptsReady()
            }.value
            await refreshStatus()
        }
    }

    func appendLogs(_ lines: [String]) {
        guard !lines.isEmpty else { return }
        let ts = Self.timeFormatter.string(from: Date())
        var batch: [LogEntry] = []
        batch.reserveCapacity(lines.count)
        for line in lines {
            let level = LogLevel.classify(line)
            batch.append(LogEntry(timestamp: ts, message: line, level: level))
            switch level {
            case .success: successLogCount += 1
            case .error, .warning: issueLogCount += 1
            case .section: stageLogCount += 1
            case .info: break
            }
        }
        logs.append(contentsOf: batch)
        if logs.count > 500 {
            let overflow = logs.count - 500
            let removed = logs.prefix(overflow)
            for item in removed {
                switch item.level {
                case .success: successLogCount = max(0, successLogCount - 1)
                case .error, .warning: issueLogCount = max(0, issueLogCount - 1)
                case .section: stageLogCount = max(0, stageLogCount - 1)
                case .info: break
                }
            }
            logs.removeFirst(overflow)
        }
    }

    func appendLog(_ line: String) {
        appendLogs([line])
    }

    func setBanner(_ msg: String, isError: Bool = false) {
        withAnimation(.easeOut(duration: 0.22)) {
            bannerMessage = msg
            bannerIsError = isError
        }
    }

    func clearBanner() {
        withAnimation(.easeOut(duration: 0.18)) {
            bannerMessage = nil
        }
    }

    /// Two-stage ultra-fast native refresh (zero Python subprocesses!):
    /// 1) < 5ms fast native inspection immediately updates UI
    /// 2) Background Security.framework strict validation + backup folder sizes
    func refreshStatus() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        let target = appPath
        let backupRoot = HelperEngine.backupRoot
        let scriptsDir = HelperEngine.persistentScriptsDir

        // Stage 1: Instant native status (< 5ms)
        let fastStatus = await Task.detached(priority: .userInitiated) {
            NativeStatusInspector.inspectFast(appPath: target, backupRoot: backupRoot, scriptsDir: scriptsDir)
        }.value
        self.status = fastStatus

        // Stage 2: Strict Security.framework verification & backup sizing off main thread
        async let strictSig = Task.detached(priority: .utility) {
            fastStatus.exists ? NativeStatusInspector.verifySignatureStrict(appPath: target) : false
        }.value
        async let recordsTask = Task.detached(priority: .utility) {
            HelperEngine.scanBackupRecords(versions: fastStatus.backupVersions, currentVersion: fastStatus.version)
        }.value

        let (sigOk, records) = await (strictSig, recordsTask)
        if self.appPath == target {
            var updated = self.status
            updated.signatureOk = sigOk
            updated.signatureVerified = true
            self.status = updated
            self.backupRecords = records
        }
        await refreshZedStatus()
        isRefreshing = false
    }

    func chooseActiveAppBundle() {
        if selectedTab == .zed {
            chooseZedBundle()
        } else {
            chooseAppBundle()
        }
    }

    func handleDroppedApp(url: URL) async {
        if ZedInspector.isZedBundle(appPath: url.path) {
            zedAppPath = url.path
            selectedTab = .zed
            setBanner("已切换 Zed 目标应用为：\(url.lastPathComponent)")
            await refreshZedStatus()
        } else {
            appPath = url.path
            if selectedTab == .zed {
                selectedTab = .overview
            }
            setBanner("已切换目标应用为：\(url.lastPathComponent)")
            await refreshStatus()
        }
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

    static let appManagementSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles"
    )!

    func openAppManagementSettings() {
        // Trigger a fresh kernel probe right before opening Settings so macOS guarantees
        // "Antigravity 汉化助手" is registered inside Privacy & Security -> App Management
        let isZed = pendingProtectedAction?.isZed ?? (selectedTab == .zed)
        let state: AppPermissionState
        if isZed {
            state = ZedInspector.probeWritePermission(appPath: zedAppPath)
            var updated = zedStatus
            updated.permission = state
            zedStatus = updated
        } else {
            state = NativeStatusInspector.probeWritePermission(appPath: appPath)
            var updated = status
            updated.permission = state
            status = updated
        }

        if state.isGranted {
            showPermissionSheet = false
            setBanner("「App 管理」权限已开启，现在可以直接注入。")
            return
        }
        NSWorkspace.shared.open(Self.appManagementSettingsURL)
    }

    func recheckPermission(continuePending: Bool = true) async {
        let isZed = pendingProtectedAction?.isZed ?? (selectedTab == .zed)
        if isZed {
            guard zedStatus.exists else { return }
            let target = zedAppPath
            let state = await Task.detached(priority: .userInitiated) {
                ZedInspector.probeWritePermission(appPath: target)
            }.value
            if zedAppPath == target {
                var updated = zedStatus
                updated.permission = state
                zedStatus = updated
            }
            guard state.isGranted else { return }
        } else {
            guard status.exists else { return }
            let target = appPath
            let state = await Task.detached(priority: .userInitiated) {
                NativeStatusInspector.probeWritePermission(appPath: target)
            }.value
            if appPath == target {
                var updated = status
                updated.permission = state
                status = updated
            }
            guard state.isGranted else { return }
        }

        let pending = pendingProtectedAction
        pendingProtectedAction = nil
        if showPermissionSheet {
            showPermissionSheet = false
        }
        if continuePending, let pending {
            switch pending {
            case .localize:
                await applyLocalization()
            case .restore:
                await restoreOriginal()
            case .zedLocalize:
                await applyZedLocalization()
            case .zedRestore:
                await restoreZed()
            }
        }
    }

    func ensureWritePermission(for action: PendingProtectedAction) async -> Bool {
        let state: AppPermissionState
        if action.isZed {
            let target = zedAppPath
            state = await Task.detached(priority: .userInitiated) {
                ZedInspector.probeWritePermission(appPath: target)
            }.value
            var updated = zedStatus
            updated.permission = state
            zedStatus = updated
        } else {
            let target = appPath
            state = await Task.detached(priority: .userInitiated) {
                NativeStatusInspector.probeWritePermission(appPath: target)
            }.value
            var updated = status
            updated.permission = state
            status = updated
        }

        if state.isGranted {
            return true
        }

        pendingProtectedAction = action
        showPermissionSheet = true
        appendLog("⚠️ 检测到尚未授予 macOS「App 管理」权限，已暂停\(action.actionTitle)并打开授权引导。")
        return false
    }

    func applyLocalization() async {
        guard !isBusy else { return }
        guard status.exists else {
            setBanner("未检测到有效的 Antigravity.app，请检查应用路径。", isError: true)
            return
        }
        guard await ensureWritePermission(for: .localize) else {
            return
        }
        isBusy = true
        busyTarget = .overview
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

        let code = await HelperEngine.runStreaming(executable: python, arguments: args) { [weak self] lines in
            Task { @MainActor in self?.appendLogs(lines) }
        }

        if code == 0 {
            if autoRestart && HelperEngine.isAntigravityRunning(appPath: appPath) {
                busyMessage = "正在重启 Antigravity..."
                _ = await HelperEngine.restartAntigravity(appPath: appPath) { [weak self] lines in
                    Task { @MainActor in self?.appendLogs(lines) }
                }
                setBanner("汉化注入成功，已自动重启 Antigravity！")
            } else {
                setBanner("汉化注入成功，重启 Antigravity 即可生效。")
            }
        } else {
            setBanner("汉化注入失败，请前往「控制台」查看详细日志。", isError: true)
        }

        await refreshStatus()
        isBusy = false
        busyTarget = nil
        busyMessage = ""
    }

    func syncGitHubDicts() async {
        guard !isBusy else { return }
        isBusy = true
        busyTarget = .overview
        busyMessage = "正在同步 GitHub 社区词典..."
        bannerMessage = nil
        appendLog("=== 开始同步 GitHub 社区最新词典 ===")

        let python = HelperEngine.findPython()
        let syncScript = "\(HelperEngine.persistentScriptsDir)/sync_github_dicts.py"
        var args = [syncScript, "--out-dir", HelperEngine.persistentScriptsDir]
        if let node = HelperEngine.findNode() {
            args.append(contentsOf: ["--node-bin", node])
        }

        let code = await HelperEngine.runStreaming(executable: python, arguments: args) { [weak self] lines in
            Task { @MainActor in self?.appendLogs(lines) }
        }

        await refreshStatus()
        if code == 0 {
            setBanner("词典已更新（共 \(formattedDictCount) 条），可立即点击注入。")
        } else {
            setBanner("GitHub 同步失败，请检查网络连接（本地词典不受影响）。", isError: true)
        }

        isBusy = false
        busyTarget = nil
        busyMessage = ""
    }

    func restoreOriginal() async {
        guard !isBusy else { return }
        guard await ensureWritePermission(for: .restore) else {
            return
        }
        isBusy = true
        busyTarget = .overview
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

        let code = await HelperEngine.runStreaming(executable: python, arguments: args) { [weak self] lines in
            Task { @MainActor in self?.appendLogs(lines) }
        }

        if code == 0 {
            if autoRestart && HelperEngine.isAntigravityRunning(appPath: appPath) {
                busyMessage = "正在重启 Antigravity..."
                _ = await HelperEngine.restartAntigravity(appPath: appPath) { [weak self] lines in
                    Task { @MainActor in self?.appendLogs(lines) }
                }
                setBanner("已无损还原官方原版并重启，现在可正常更新。")
            } else {
                setBanner("已无损还原官方 Google 签名原版！")
            }
        } else {
            setBanner("还原失败，请前往「控制台」查看详细日志。", isError: true)
        }

        await refreshStatus()
        isBusy = false
        busyTarget = nil
        busyMessage = ""
    }

    func restartOnly() async {
        guard !isBusy else { return }
        isBusy = true
        busyTarget = .overview
        busyMessage = "正在重启 Antigravity..."
        bannerMessage = nil
        let ok = await HelperEngine.restartAntigravity(appPath: appPath) { [weak self] lines in
            Task { @MainActor in self?.appendLogs(lines) }
        }
        setBanner(ok ? "已重新启动 Antigravity。" : "重启失败，请查看控制台日志。", isError: !ok)
        await refreshStatus()
        isBusy = false
        busyTarget = nil
        busyMessage = ""
    }

    func openBackupFolder(_ customPath: String? = nil) {
        let path = customPath ?? HelperEngine.backupRoot
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    func copyLogs() {
        let pb = NSPasteboard.general
        pb.clearContents()
        let text = filteredLogs.map(\.formattedLine).joined(separator: "\n")
        pb.setString(text, forType: .string)
        setBanner("已复制 \(filteredLogs.count) 条日志到剪贴板。")
    }

    func clearLogs() {
        logs.removeAll()
        issueLogCount = 0
        successLogCount = 0
        stageLogCount = 0
    }
}
