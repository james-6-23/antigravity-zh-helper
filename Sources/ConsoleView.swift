import SwiftUI

struct ConsoleView: View {
    @Bindable var store: HelperStore
    @Namespace private var filterNamespace
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 10) {
            // Single-row Raycast Minimalist Toolbar
            HStack(spacing: 8) {
                HStack(spacing: 2) {
                    ForEach(LogFilter.allCases) { filter in
                        let isSelected = store.logFilter == filter
                        Button {
                            withAnimation(.easeOut(duration: 0.16)) {
                                store.logFilter = filter
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(filter.title)
                                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                if let count = countForFilter(filter), count > 0 {
                                    Text("\(count)")
                                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .foregroundStyle(isSelected ? .primary : .secondary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4.5)
                            .background {
                                if isSelected {
                                    Capsule()
                                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.09))
                                        .matchedGeometryEffect(id: "consoleFilter", in: filterNamespace)
                                }
                            }
                            .contentShape(Capsule())
                        }
                        .buttonStyle(InstantPillButtonStyle())
                    }
                }
                .padding(2.5)
                .hairlinePanel(cornerRadius: 99)

                Spacer(minLength: 4)

                // Compact Search Input
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                    TextField("搜索…", text: $store.logSearchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                        .frame(width: 96)
                    if !store.logSearchText.isEmpty {
                        Button {
                            store.logSearchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .hairlinePanel(cornerRadius: 99)

                // Utility Icon Trio
                LiquidGlassGroup(spacing: 4) {
                    HStack(spacing: 4) {
                        Button {
                            store.copyLogs()
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .liquidSecondaryButtonStyle()
                        .controlSize(.small)
                        .help("复制日志")
                        .disabled(store.filteredLogs.isEmpty)

                        Button {
                            store.clearLogs()
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .liquidSecondaryButtonStyle()
                        .controlSize(.small)
                        .help("清空日志")
                        .disabled(store.logs.isEmpty)

                        Button {
                            store.openBackupFolder()
                        } label: {
                            Image(systemName: "folder")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .liquidSecondaryButtonStyle()
                        .controlSize(.small)
                        .help("打开备份目录")
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 8)

            // Recessed Monospaced Log Stream
            Group {
                if store.filteredLogs.isEmpty {
                    emptyConsoleState
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 4) {
                                ForEach(store.filteredLogs) { entry in
                                    LogRowView(entry: entry)
                                        .id(entry.id)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                        }
                        .onChange(of: store.logs.count) { _, _ in
                            guard store.autoScrollLogs, let lastID = store.filteredLogs.last?.id else { return }
                            proxy.scrollTo(lastID, anchor: .bottom)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .hairlinePanel(cornerRadius: 16)
            .padding(.horizontal, 22)
            .padding(.bottom, 10)
        }
    }

    private var emptyConsoleState: some View {
        VStack(spacing: 10) {
            Image(systemName: store.logs.isEmpty ? "terminal" : "line.3.horizontal.decrease")
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(.tertiary)

            Text(store.logs.isEmpty ? "暂无运行日志" : "没有匹配的日志")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.secondary)

            Text(store.logs.isEmpty
                 ? "点击「一键注入」或「同步词典」时，所有执行细节会实时流式显示在这里。"
                 : "可尝试切换过滤条件或清空搜索关键词。")
                .font(.system(size: 11.5))
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)

            if !store.logs.isEmpty {
                Button("重置筛选") {
                    store.logFilter = .all
                    store.logSearchText = ""
                }
                .liquidSecondaryButtonStyle()
                .controlSize(.small)
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func countForFilter(_ filter: LogFilter) -> Int? {
        switch filter {
        case .all: return store.logs.count
        case .success: return store.successLogCount
        case .issues: return store.issueLogCount
        case .stages: return store.stageLogCount
        }
    }
}

private struct LogRowView: View {
    let entry: LogEntry

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(entry.timestamp)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.tertiary)
                .frame(width: 56, alignment: .leading)

            Circle()
                .fill(entry.level.color.opacity(entry.level == .info ? 0.30 : 0.85))
                .frame(width: 5.5, height: 5.5)
                .offset(y: -1)

            Text(entry.message)
                .font(.system(size: 11.5, weight: entry.level == .section ? .semibold : .regular, design: .monospaced))
                .foregroundStyle(entry.level == .info ? .primary.opacity(0.90) : entry.level.color)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, entry.level == .section ? 4 : 1.5)
        .background {
            if entry.level == .section {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.cyan.opacity(0.07))
            } else if entry.level == .error {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.red.opacity(0.08))
            }
        }
    }
}
