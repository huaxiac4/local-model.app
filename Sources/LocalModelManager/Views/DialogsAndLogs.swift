import AppKit
import SwiftUI

// MARK: - 添加路径模式

enum AddPathMode: String, Identifiable {
    case dir
    case model

    // 兼容旧枚举成员名
    static let directory: AddPathMode = .dir
    static let singleModel: AddPathMode = .model

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dir: return "添加模型扫描目录"
        case .model: return "注册单个本地模型"
        }
    }

    var subtitle: String {
        switch self {
        case .dir:
            return "选择存放本地模型的目录，系统将自动扫描其中的 MLX / HF / GGUF 模型。"
        case .model:
            return "选择单个模型目录（MLX / HF）或单个 .gguf 权重文件。"
        }
    }

    var placeholder: String {
        switch self {
        case .dir: return "/Users/yourname/models"
        case .model: return "/Users/yourname/models/Qwen3-32B-4bit 或 .gguf 文件路径"
        }
    }

    var iconName: String {
        switch self {
        case .dir: return "folder.badge.plus"
        case .model: return "cube.box.fill"
        }
    }
}

// MARK: - 彩色日志流解析与渲染组件

private enum LogLineLevel {
    case error
    case warning
    case info
    case normal
}

private struct ParsedLogLine: Identifiable {
    let id: Int
    let text: String
    let level: LogLineLevel
}

private func parseLogLines(_ raw: String) -> [ParsedLogLine] {
    guard !raw.isEmpty else { return [] }
    let lines = raw.components(separatedBy: .newlines)
    return lines.enumerated().map { idx, line in
        let upper = line.uppercased()
        let level: LogLineLevel
        if upper.contains("[ERR]") || upper.contains("ERROR") || upper.contains("TRACEBACK") || upper.contains("CRITICAL") || upper.contains("EXCEPTION") {
            level = .error
        } else if upper.contains("[WRN]") || upper.contains("WARNING") || upper.contains("WARN") {
            level = .warning
        } else if upper.contains("[INFO]") || upper.contains("[SYS]") || upper.contains("INFO:") || upper.contains("STARTED") {
            level = .info
        } else {
            level = .normal
        }
        return ParsedLogLine(id: idx, text: line, level: level)
    }
}

private struct CookLogTerminalView: View {
    let rawText: String
    var fontSize: CGFloat = 11.5

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let p = CookPalette(colorScheme)
        let parsed = parseLogLines(rawText)

        ScrollViewReader { proxy in
            ScrollView([.vertical, .horizontal]) {
                if parsed.isEmpty {
                    Text("（暂无日志输出，启动模型服务后将自动采集实时日志）")
                        .font(.system(size: fontSize, design: .monospaced))
                        .foregroundStyle(p.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                } else {
                    LazyVStack(alignment: .leading, spacing: 2.5) {
                        ForEach(parsed) { item in
                            HStack(alignment: .top, spacing: 10) {
                                Text(String(format: "%4d", item.id + 1))
                                    .font(.system(size: fontSize - 1, design: .monospaced))
                                    .foregroundStyle(p.muted.opacity(0.55))
                                    .frame(width: 34, alignment: .trailing)

                                Text(item.text.isEmpty ? " " : item.text)
                                    .font(.system(size: fontSize, design: .monospaced))
                                    .foregroundStyle(lineColor(item.level, p: p))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }

                        Color.clear
                            .frame(height: 1)
                            .id("cook-log-bottom")
                    }
                    .padding(14)
                }
            }
            .background(p.isDark ? Color(red: 0.09, green: 0.09, blue: 0.10) : p.panel2)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(p.line, lineWidth: 1)
            )
            .onChange(of: rawText) { _ in
                proxy.scrollTo("cook-log-bottom", anchor: .bottom)
            }
        }
    }

    private func lineColor(_ level: LogLineLevel, p: CookPalette) -> Color {
        switch level {
        case .error: return p.rose
        case .warning: return p.amber
        case .info: return p.cyan
        case .normal: return p.text.opacity(0.92)
        }
    }
}

private func revealPathInFinder(_ path: String) {
    let url = URL(fileURLWithPath: path)
    if FileManager.default.fileExists(atPath: path) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    } else {
        let parent = url.deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: parent.path) {
            NSWorkspace.shared.open(parent)
        }
    }
}

private func copyTextToPasteboard(_ text: String) {
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setString(text, forType: .string)
}

// MARK: - 监控与日志主页面 LogsAndAnalyticsPageView

struct LogsAndAnalyticsPageView: View {
    @ObservedObject var store: ModelManagerStore
    @Binding var selectedKey: String?

    @Environment(\.colorScheme) private var colorScheme
    @State private var activeSubTab: SubTab = .analytics
    @State private var logText: String = ""
    @State private var autoRefresh: Bool = true
    @State private var lineCount: Int = 200
    @State private var copiedFeedback: Bool = false

    private let lineOptions = [100, 200, 500, 1000]

    private enum SubTab: String, CaseIterable, Identifiable {
        case analytics = "性能分析"
        case logs = "运行日志"

        var id: String { rawValue }
    }

    private var activeInstance: ModelInstance? {
        if let key = selectedKey,
           let inst = store.config.instances.first(where: { $0.key == key }) {
            return inst
        }
        return store.orderedInstances.first
    }

    private var activeState: InstanceRuntimeState {
        guard let inst = activeInstance else { return InstanceRuntimeState() }
        return store.states[inst.key] ?? InstanceRuntimeState()
    }

    var body: some View {
        let p = CookPalette(colorScheme)

        VStack(spacing: 0) {
            // 顶部控制条
            headerBar(p: p)
                .padding(.horizontal, 22)
                .padding(.top, 16)
                .padding(.bottom, 12)

            if let inst = activeInstance {
                if activeSubTab == .analytics {
                    ScrollView {
                        analyticsContent(instance: inst, state: activeState, p: p)
                            .padding(.horizontal, 22)
                            .padding(.bottom, 26)
                    }
                } else {
                    logsContent(instance: inst, p: p)
                        .padding(.horizontal, 22)
                        .padding(.bottom, 20)
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 26, weight: .medium))
                        .foregroundStyle(p.muted)
                    Text("尚未配置任何模型实例")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(p.text)
                    Text("在「模型仓库」配置实例后，可在此查看实时吞吐曲线、KV 命中率、MTP 接受率与运行日志。")
                        .font(.system(size: 12))
                        .foregroundStyle(p.muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(24)
            }
        }
        .background(p.bg)
        .onAppear {
            syncDefaultSelection()
            refreshLogs()
        }
        .onChange(of: selectedKey) { _ in
            refreshLogs()
        }
        .onChange(of: lineCount) { _ in
            refreshLogs()
        }
        .onChange(of: activeSubTab) { _ in
            if activeSubTab == .logs {
                refreshLogs()
            }
        }
        .task(id: autoRefresh) {
            guard autoRefresh else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled else { break }
                if activeSubTab == .logs {
                    refreshLogs()
                }
            }
        }
    }

    // MARK: 顶部控制条

    private func headerBar(p: CookPalette) -> some View {
        HStack(spacing: 12) {
            // 实例选择器
            Menu {
                ForEach(store.orderedInstances) { inst in
                    let st = store.states[inst.key] ?? InstanceRuntimeState()
                    Button {
                        selectedKey = inst.key
                    } label: {
                        HStack {
                            Text("\(inst.name) (:\(inst.port)) · \(st.status.label)")
                            if activeInstance?.key == inst.key {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if let inst = activeInstance {
                        CookStatusDot(status: activeState.status, size: 6.5)
                        Text(inst.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(p.text)
                            .lineLimit(1)
                        Text(":\(inst.port)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(p.muted)
                    } else {
                        Text("选择模型实例")
                            .font(.system(size: 12.5))
                            .foregroundStyle(p.muted)
                    }
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(p.muted)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 6.5)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(p.panel))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.line, lineWidth: 1))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            // 分段 Tab（「性能分析」「运行日志」）
            HStack(spacing: 3) {
                ForEach(SubTab.allCases) { tab in
                    let selected = activeSubTab == tab
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            activeSubTab = tab
                        }
                    } label: {
                        Text(tab.rawValue)
                            .font(.system(size: 12, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? p.accent : p.muted)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                    .fill(selected ? p.accentSoft : Color.clear)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                    .strokeBorder(selected ? p.accentBorder : Color.clear, lineWidth: 0.8)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(p.panel2))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(p.line, lineWidth: 1))

            Spacer(minLength: 8)

            // 右侧状态胶囊 + 日志工具
            if let inst = activeInstance {
                if activeState.status == .loaded {
                    CookLiveBadge(urlText: "\(inst.baseURLString)/v1") {
                        store.copyConnectionInfo(inst)
                    }
                } else {
                    CookParamPill(activeState.status.label)
                }

                if activeSubTab == .logs {
                    Picker("行数", selection: $lineCount) {
                        ForEach(lineOptions, id: \.self) { count in
                            Text("最近 \(count) 行").tag(count)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 104)

                    Toggle("自动刷新", isOn: $autoRefresh)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.muted)

                    Button {
                        refreshLogs()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .cookSecondaryButton()
                    .help("刷新日志")

                    Button {
                        copyTextToPasteboard(logText)
                        copiedFeedback = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                            copiedFeedback = false
                        }
                    } label: {
                        Label(copiedFeedback ? "已复制" : "复制", systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                    }
                    .cookSecondaryButton()

                    if let path = inst.logPath, !path.isEmpty {
                        Button {
                            revealPathInFinder(path)
                        } label: {
                            Label("定位", systemImage: "folder")
                        }
                        .cookSecondaryButton()
                        .help("在 Finder 中定位日志文件")
                    }
                }
            }
        }
    }

    // MARK: 性能分析 Tab（CookLLM InferenceInspector 风格）

    private func analyticsContent(instance: ModelInstance, state: InstanceRuntimeState, p: CookPalette) -> some View {
        let decodeValue = state.liveTps > 0.05 ? state.liveTps : state.genTps
        let kvHit = state.cachePct ?? state.sessHitPct ?? 0
        let mtpValue = state.mtpAccept ?? 0

        return VStack(alignment: .leading, spacing: 14) {
            // 顶部两列并排：左上「当前性能汇总卡」+ 右上「历史吞吐趋势卡」
            HStack(alignment: .top, spacing: 14) {
                // 左上：当前性能汇总卡
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("当前性能汇总")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(p.text)
                        Spacer()
                        CookParamPill(instance.isLlama ? "llama.cpp" : "oMLX", tint: instance.isLlama ? p.cyan : p.accent)
                    }

                    // 四大等宽核心指标
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 10),
                            GridItem(.flexible(), spacing: 10)
                        ],
                        spacing: 10
                    ) {
                        summaryMetricBox(
                            title: "Decode 生成",
                            value: decodeValue > 0.05 ? String(format: "%.1f", decodeValue) : "0.0",
                            unit: "tok/s",
                            tint: p.accent,
                            p: p
                        )
                        summaryMetricBox(
                            title: "Prefill 预填",
                            value: state.prefillTps > 0.05 ? String(format: "%.0f", state.prefillTps) : "0",
                            unit: "tok/s",
                            tint: p.cyan,
                            p: p
                        )
                        summaryMetricBox(
                            title: "KV 命中率",
                            value: (state.cachePct ?? state.sessHitPct).map { String(format: "%.1f", $0) } ?? "—",
                            unit: (state.cachePct ?? state.sessHitPct) != nil ? "%" : "",
                            tint: p.green,
                            p: p
                        )
                        summaryMetricBox(
                            title: "MTP 接受率",
                            value: state.mtpAccept.map { String(format: "%.1f", $0) } ?? "—",
                            unit: state.mtpAccept != nil ? "%" : "",
                            tint: p.rose,
                            p: p
                        )
                    }

                    // KV 命中率细进度条
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text("KV Cache 命中率")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(p.muted)
                            Spacer()
                            Text(String(format: "%.1f%%", kvHit))
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(p.green)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(p.line.opacity(0.7))
                                Capsule()
                                    .fill(p.green)
                                    .frame(width: max(2, geo.size.width * CGFloat(min(1.0, max(0.0, kvHit / 100.0)))))
                            }
                        }
                        .frame(height: 5)
                    }

                    Rectangle().fill(p.line.opacity(0.75)).frame(height: 1)

                    // 会话累计 Token 统计
                    HStack(spacing: 14) {
                        sessionTokenStat("已运行", state.uptimeMs > 0 ? Formatters.duration(state.uptimeMs) : "—", p: p)
                        sessionTokenStat("总计", Formatters.tok(state.sessTotal), p: p)
                        sessionTokenStat("已缓存", Formatters.tok(state.sessCached), p: p)
                        sessionTokenStat("未缓存", Formatters.tok(state.sessUncached), p: p)
                        sessionTokenStat("输出", Formatters.tok(state.sessOutput), p: p)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .cookCard(cornerRadius: 12)

                // 右上：历史吞吐趋势卡
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("历史吞吐趋势")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(p.text)
                        Spacer()
                        Text("活跃 \(state.active) · 排队 \(state.waiting)")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(p.muted)
                    }

                    CookDualTrendChart(
                        primary: state.tpsHistory,
                        secondary: state.prefillHistory,
                        primaryColor: p.accent,
                        secondaryColor: p.cyan,
                        primaryLabel: "Decode",
                        secondaryLabel: "Prefill",
                        height: 168
                    )

                    HStack(spacing: 10) {
                        CookParamPill("单路均速 \(state.liveTpsAvg > 0 ? String(format: "%.1f tok/s", state.liveTpsAvg) : "—")")
                        if let mtpTok = state.mtpTok {
                            CookParamPill(String(format: "%.2f tok/cycle", mtpTok), tint: p.rose)
                        }
                        Spacer()
                        Text("最近 40 次采样")
                            .font(.system(size: 10.5))
                            .foregroundStyle(p.muted)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .cookCard(cornerRadius: 12)
            }

            // 中部四连实时监控卡（LazyVGrid 4 列）
            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 12),
                    GridItem(.flexible(), spacing: 12),
                    GridItem(.flexible(), spacing: 12),
                    GridItem(.flexible(), spacing: 12)
                ],
                spacing: 12
            ) {
                sparkMonitorCard(
                    title: "实时 Decode",
                    valueText: "\(String(format: "%.1f", state.liveTps)) tok/s",
                    subtitle: state.liveCount > 0 ? "\(state.liveCount) 路并发" : "生成速度",
                    points: state.tpsHistory,
                    color: p.accent,
                    p: p
                )

                sparkMonitorCard(
                    title: "实时 Prefill",
                    valueText: "\(String(format: "%.0f", state.prefillTps)) tok/s",
                    subtitle: "提示词预填",
                    points: state.prefillHistory,
                    color: p.cyan,
                    p: p
                )

                sparkMonitorCard(
                    title: "模型内存占用",
                    valueText: "\(Formatters.gb(state.memoryGb)) GB",
                    subtitle: state.ceilingGb > 0 ? "上限 \(Formatters.gb(state.ceilingGb)) GB" : "统一内存",
                    points: state.memHistory,
                    color: p.violet,
                    p: p
                )

                sparkMonitorCard(
                    title: "MTP 接受率",
                    valueText: state.mtpAccept != nil ? String(format: "%.1f%%", mtpValue) : "—",
                    subtitle: state.specType ?? "推测解码",
                    points: state.mtpHistory,
                    color: p.rose,
                    p: p
                )
            }
        }
    }

    private func summaryMetricBox(
        title: String,
        value: String,
        unit: String,
        tint: Color,
        p: CookPalette
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(p.muted)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 18, weight: .bold, design: .monospaced))
                    .foregroundStyle(tint)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(p.muted)
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(p.panel2))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.line.opacity(0.8), lineWidth: 0.8))
    }

    private func sessionTokenStat(_ label: String, _ value: String, p: CookPalette) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(p.muted)
            Text(value)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(p.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sparkMonitorCard(
        title: String,
        valueText: String,
        subtitle: String,
        points: [Double],
        color: Color,
        p: CookPalette
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(p.muted)
                    .lineLimit(1)
                Spacer()
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(p.muted.opacity(0.8))
                    .lineLimit(1)
            }

            Text(valueText)
                .font(.system(size: 16, weight: .bold, design: .monospaced))
                .foregroundStyle(color)
                .lineLimit(1)

            CookSparkChart(points: points, color: color, height: 58, showGrid: true)
        }
        .padding(14)
        .cookCard(cornerRadius: 11)
    }

    // MARK: 运行日志 Tab

    private func logsContent(instance: ModelInstance, p: CookPalette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let path = instance.logPath, !path.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "doc.plaintext")
                        .font(.system(size: 11))
                        .foregroundStyle(p.muted)
                    Text(path)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(p.muted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                }
            }

            CookLogTerminalView(rawText: logText, fontSize: 11.5)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func syncDefaultSelection() {
        if selectedKey == nil || !store.config.instances.contains(where: { $0.key == selectedKey }) {
            selectedKey = store.orderedInstances.first?.key
        }
    }

    private func refreshLogs() {
        guard let inst = activeInstance else {
            logText = ""
            return
        }
        logText = store.readLogs(for: inst, lines: lineCount)
    }
}

// MARK: - 底部可展开 Dock 内容视图 LogDockContentView

struct LogDockContentView: View {
    @ObservedObject var store: ModelManagerStore
    @Binding var selectedKey: String?
    @Binding var tab: LogDockTab

    @Environment(\.colorScheme) private var colorScheme
    @State private var logText: String = ""
    @State private var autoRefresh: Bool = true
    @State private var copied: Bool = false

    private var activeInstance: ModelInstance? {
        if let key = selectedKey,
           let inst = store.config.instances.first(where: { $0.key == key }) {
            return inst
        }
        return store.orderedInstances.first
    }

    private var activeState: InstanceRuntimeState {
        guard let inst = activeInstance else { return InstanceRuntimeState() }
        return store.states[inst.key] ?? InstanceRuntimeState()
    }

    var body: some View {
        let p = CookPalette(colorScheme)

        VStack(spacing: 8) {
            // 精简工具条
            HStack(spacing: 10) {
                Menu {
                    ForEach(store.orderedInstances) { inst in
                        Button {
                            selectedKey = inst.key
                        } label: {
                            Text("\(inst.name) (:\(inst.port))")
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        if let inst = activeInstance {
                            CookStatusDot(status: activeState.status, size: 6)
                            Text(inst.name)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(p.text)
                            Text(":\(inst.port)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(p.muted)
                        } else {
                            Text("无实例")
                                .font(.system(size: 11.5))
                                .foregroundStyle(p.muted)
                        }
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9))
                            .foregroundStyle(p.muted)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(p.panel2))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(p.line, lineWidth: 0.8))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Spacer()

                if tab == .logs {
                    Toggle("自动刷新", isOn: $autoRefresh)
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .font(.system(size: 11))
                        .foregroundStyle(p.muted)

                    Button {
                        refreshLogs()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11))
                    }
                    .cookSecondaryButton()

                    Button {
                        copyTextToPasteboard(logText)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                            copied = false
                        }
                    } label: {
                        Text(copied ? "已复制" : "复制")
                            .font(.system(size: 11))
                    }
                    .cookSecondaryButton()
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)

            // 主体内容
            if let _ = activeInstance {
                if tab == .logs {
                    CookLogTerminalView(rawText: logText, fontSize: 11)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                } else {
                    dockAnalyticsStrip(state: activeState, p: p)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                }
            } else {
                Text("暂无可监控的模型实例")
                    .font(.system(size: 12))
                    .foregroundStyle(p.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(p.panel)
        .onAppear {
            if selectedKey == nil {
                selectedKey = store.orderedInstances.first?.key
            }
            refreshLogs()
        }
        .onChange(of: selectedKey) { _ in
            refreshLogs()
        }
        .onChange(of: tab) { _ in
            if tab == .logs {
                refreshLogs()
            }
        }
        .task(id: autoRefresh) {
            guard autoRefresh else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled else { break }
                if tab == .logs {
                    refreshLogs()
                }
            }
        }
    }

    private func dockAnalyticsStrip(state: InstanceRuntimeState, p: CookPalette) -> some View {
        HStack(spacing: 10) {
            dockSparkCard(
                title: "实时 Decode",
                value: "\(String(format: "%.1f", state.liveTps)) tok/s",
                points: state.tpsHistory,
                color: p.accent,
                p: p
            )
            dockSparkCard(
                title: "实时 Prefill",
                value: "\(String(format: "%.0f", state.prefillTps)) tok/s",
                points: state.prefillHistory,
                color: p.cyan,
                p: p
            )
            dockSparkCard(
                title: "模型内存",
                value: "\(Formatters.gb(state.memoryGb)) GB",
                points: state.memHistory,
                color: p.violet,
                p: p
            )
            dockSparkCard(
                title: "KV / MTP",
                value: "\(state.cachePct.map { String(format: "%.0f%%", $0) } ?? "—") · \(state.mtpAccept.map { String(format: "%.0f%%", $0) } ?? "—")",
                points: state.mtpHistory,
                color: p.rose,
                p: p
            )
        }
    }

    private func dockSparkCard(
        title: String,
        value: String,
        points: [Double],
        color: Color,
        p: CookPalette
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(p.muted)
                Spacer()
                Text(value)
                    .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(color)
                    .lineLimit(1)
            }
            CookSparkChart(points: points, color: color, height: 92, showGrid: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(p.panel2))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(p.line, lineWidth: 0.85))
    }

    private func refreshLogs() {
        guard let inst = activeInstance else {
            logText = ""
            return
        }
        logText = store.readLogs(for: inst, lines: 150)
    }
}

// MARK: - 设置页面 SettingsPageView

struct SettingsPageView: View {
    @ObservedObject var store: ModelManagerStore
    let onAddDir: () -> Void
    let onAddModel: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isGeneratingReport: Bool = false
    @State private var copiedReport: Bool = false

    var body: some View {
        let p = CookPalette(colorScheme)
        let dirs = store.config.modelDirs ?? []

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // 1. 模型扫描目录管理
                settingsSectionCard(
                    title: "模型扫描目录",
                    subtitle: "自动发现本地 MLX / Hugging Face / GGUF 模型权重",
                    icon: "folder.fill",
                    accentColor: p.accent,
                    p: p
                ) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Button {
                                onAddDir()
                            } label: {
                                Label("添加目录", systemImage: "folder.badge.plus")
                            }
                            .cookPrimaryButton()

                            Button {
                                onAddModel()
                            } label: {
                                Label("注册单个模型", systemImage: "cube.box")
                            }
                            .cookSecondaryButton()

                            Button {
                                store.rescanModels()
                            } label: {
                                Label("立即扫描", systemImage: "arrow.clockwise")
                            }
                            .cookSecondaryButton()

                            Spacer()

                            CookParamPill("已发现 \(store.discoveredModels.count) 个模型")
                        }

                        if dirs.isEmpty {
                            Text("尚未添加任何模型目录，请点击上方「添加目录」。")
                                .font(.system(size: 12))
                                .foregroundStyle(p.muted)
                                .padding(.vertical, 8)
                        } else {
                            VStack(spacing: 7) {
                                ForEach(dirs, id: \.self) { dir in
                                    HStack(spacing: 10) {
                                        Image(systemName: "folder.fill")
                                            .font(.system(size: 12))
                                            .foregroundStyle(p.accent)

                                        Text(dir)
                                            .font(.system(size: 12, design: .monospaced))
                                            .foregroundStyle(p.text)
                                            .lineLimit(1)
                                            .truncationMode(.middle)

                                        Spacer()

                                        Button {
                                            revealPathInFinder(dir)
                                        } label: {
                                            Image(systemName: "arrow.up.forward.square")
                                                .font(.system(size: 12))
                                                .foregroundStyle(p.muted)
                                        }
                                        .buttonStyle(.plain)
                                        .help("在 Finder 中打开")

                                        Button {
                                            store.removeModelDir(dir)
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.system(size: 12))
                                                .foregroundStyle(p.rose)
                                        }
                                        .buttonStyle(.plain)
                                        .help("从扫描列表移除")
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(p.panel2))
                                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.line.opacity(0.85), lineWidth: 0.8))
                                }
                            }
                        }
                    }
                }

                // 2. 外观与主题切换
                settingsSectionCard(
                    title: "外观主题",
                    subtitle: "切换浅色、深色或自动跟随 macOS 系统外观",
                    icon: "circle.lefthalf.filled",
                    accentColor: p.violet,
                    p: p
                ) {
                    HStack(spacing: 10) {
                        ForEach(ThemeMode.allCases) { mode in
                            let selected = store.themeMode == mode
                            Button {
                                store.themeMode = mode
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: themeIcon(mode))
                                        .font(.system(size: 13, weight: .semibold))
                                    Text(mode.title)
                                        .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                                }
                                .foregroundStyle(selected ? p.accent : p.text)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(selected ? p.accentSoft : p.panel2)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(selected ? p.accentBorder : p.line, lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // 3. 配置持久化与 DSH 迁移
                settingsSectionCard(
                    title: "配置与数据迁移",
                    subtitle: "管理本地配置文件位置，或从 ~/.dsh/model-manager.json 一键导入已有实例",
                    icon: "square.and.arrow.down.on.square",
                    accentColor: p.cyan,
                    p: p
                ) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("当前配置文件路径")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(p.muted)
                                Text(ConfigManager.configPath)
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(p.text)
                                    .textSelection(.enabled)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }

                            Spacer()

                            Button {
                                revealPathInFinder(ConfigManager.configPath)
                            } label: {
                                Label("在 Finder 中显示", systemImage: "folder")
                            }
                            .cookSecondaryButton()
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(p.panel2))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.line.opacity(0.85), lineWidth: 0.8))

                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("从 DSH 导入历史配置")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(p.text)
                                Text("读取 ~/.dsh/model-manager.json 并增量合并未添加的实例，不会覆盖现有配置。")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(p.muted)
                            }
                            Spacer()
                            Button {
                                store.importFromDsh()
                            } label: {
                                Label("立即导入", systemImage: "square.and.arrow.down")
                            }
                            .cookSecondaryButton()
                        }
                    }
                }

                // 4. 本机环境检测报告
                settingsSectionCard(
                    title: "本机环境检测报告",
                    subtitle: "诊断芯片、统一内存、磁盘余量、oMLX 与 llama-server 运行时状态",
                    icon: "stethoscope",
                    accentColor: p.green,
                    p: p
                ) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Button {
                                Task {
                                    isGeneratingReport = true
                                    await store.generateEnvReport()
                                    isGeneratingReport = false
                                }
                            } label: {
                                if isGeneratingReport {
                                    HStack(spacing: 6) {
                                        ProgressView().controlSize(.mini).scaleEffect(0.75)
                                        Text("检测中…")
                                    }
                                } else {
                                    Label(store.envReportText.isEmpty ? "生成检测报告" : "重新检测", systemImage: "arrow.clockwise")
                                }
                            }
                            .cookPrimaryButton()
                            .disabled(isGeneratingReport)

                            Button {
                                copyTextToPasteboard(store.envReportText)
                                copiedReport = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                    copiedReport = false
                                }
                            } label: {
                                Label(copiedReport ? "已复制" : "一键复制报告", systemImage: copiedReport ? "checkmark" : "doc.on.doc")
                            }
                            .cookSecondaryButton()
                            .disabled(store.envReportText.isEmpty || isGeneratingReport)

                            Spacer()
                        }

                        ScrollView([.vertical, .horizontal]) {
                            Text(
                                store.envReportText.isEmpty
                                    ? "点击「生成检测报告」以采集本机硬件与推理引擎诊断信息。"
                                    : store.envReportText
                            )
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(store.envReportText.isEmpty ? p.muted : p.text)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                        }
                        .frame(minHeight: 150, maxHeight: 260)
                        .background(p.isDark ? Color(red: 0.09, green: 0.09, blue: 0.10) : p.panel2)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.line, lineWidth: 0.9))
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 16)
            .padding(.bottom, 28)
        }
        .background(p.bg)
    }

    private func themeIcon(_ mode: ThemeMode) -> String {
        switch mode {
        case .auto: return "laptopcomputer"
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        }
    }

    private func settingsSectionCard<Content: View>(
        title: String,
        subtitle: String,
        icon: String,
        accentColor: Color,
        p: CookPalette,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(accentColor.opacity(p.isDark ? 0.18 : 0.12))
                        .frame(width: 30, height: 30)
                    Image(systemName: icon)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(accentColor)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(p.text)
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.muted)
                }

                Spacer()
            }

            content()
        }
        .padding(16)
        .cookCard(cornerRadius: 12)
    }
}

// MARK: - 添加目录 / 注册单个模型居中模态弹窗 AddPathSheet

struct AddPathSheet: View {
    @ObservedObject var store: ModelManagerStore
    let mode: AddPathMode

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var pathText: String = ""

    private var trimmedPath: String {
        let raw = pathText.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("~") {
            return (raw as NSString).expandingTildeInPath
        }
        return raw
    }

    private var pathExists: Bool {
        guard !trimmedPath.isEmpty else { return true }
        return FileManager.default.fileExists(atPath: trimmedPath)
    }

    var body: some View {
        let p = CookPalette(colorScheme)

        VStack(alignment: .leading, spacing: 18) {
            // 顶部标题区
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(p.accentSoft)
                        .frame(width: 38, height: 38)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(p.accentBorder, lineWidth: 1)
                        )
                    Image(systemName: mode.iconName)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(p.accent)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(mode.title)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(p.text)
                    Text(mode.subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(p.muted)
                }

                Spacer()
            }

            // 路径输入区
            VStack(alignment: .leading, spacing: 10) {
                Text("本地文件系统路径")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(p.text)

                HStack(spacing: 8) {
                    TextField(mode.placeholder, text: $pathText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundStyle(p.text)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(p.panel2))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.line, lineWidth: 1))

                    Button {
                        openFilePanel()
                    } label: {
                        Label("浏览…", systemImage: "folder")
                    }
                    .cookSecondaryButton()
                }

                if !trimmedPath.isEmpty && !pathExists {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11.5))
                        Text("该路径当前不存在，请检查拼写或点击「浏览…」选择。")
                            .font(.system(size: 11.5))
                    }
                    .foregroundStyle(p.amber)
                }
            }
            .padding(14)
            .cookCard(cornerRadius: 10)

            // 底部按钮区
            HStack(spacing: 10) {
                Spacer()

                Button("取消") {
                    dismiss()
                }
                .cookSecondaryButton()
                .keyboardShortcut(.cancelAction)

                Button("确认添加") {
                    let target = trimmedPath
                    guard !target.isEmpty else { return }
                    switch mode {
                    case .dir:
                        store.addModelDir(target)
                    case .model:
                        store.addSingleModel(target)
                    }
                    dismiss()
                }
                .cookPrimaryButton()
                .keyboardShortcut(.defaultAction)
                .disabled(trimmedPath.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 540)
        .background(p.bg)
    }

    private func openFilePanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false

        switch mode {
        case .dir:
            panel.message = "选择包含本地模型的目录"
            panel.prompt = "选择目录"
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
        case .model:
            panel.message = "选择单个模型目录（MLX / HF）或 .gguf 文件"
            panel.prompt = "选择模型"
            panel.canChooseDirectories = true
            panel.canChooseFiles = true
        }

        if !trimmedPath.isEmpty {
            let url = URL(fileURLWithPath: trimmedPath)
            if FileManager.default.fileExists(atPath: url.path) {
                panel.directoryURL = url
            }
        }

        if panel.runModal() == .OK, let url = panel.url {
            pathText = url.path
        }
    }
}
