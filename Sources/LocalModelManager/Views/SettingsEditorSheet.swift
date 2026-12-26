import SwiftUI
import AppKit

struct SettingsEditorSheet: View {
    @ObservedObject var store: ModelManagerStore
    let instance: ModelInstance

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    // MARK: - 导航与 UI 状态

    private enum SettingsTab: String, CaseIterable, Identifiable {
        case basic
        case memory
        case inference
        case advanced

        var id: String { rawValue }

        var title: String {
            switch self {
            case .basic: return "基础与网络"
            case .memory: return "上下文与显存"
            case .inference: return "推理与采样"
            case .advanced: return "高级 CLI"
            }
        }

        var icon: String {
            switch self {
            case .basic: return "network"
            case .memory: return "memorychip"
            case .inference: return "sparkles"
            case .advanced: return "terminal"
            }
        }
    }

    private enum SmartPreset: String, CaseIterable, Identifiable {
        case fast
        case balanced
        case longContext
        case codePrecise

        var id: String { rawValue }

        var title: String {
            switch self {
            case .fast: return "极速响应"
            case .balanced: return "日常均衡"
            case .longContext: return "256K 长上下文"
            case .codePrecise: return "代码精准"
            }
        }

        var icon: String {
            switch self {
            case .fast: return "bolt.fill"
            case .balanced: return "slider.horizontal.3"
            case .longContext: return "doc.text.magnifyingglass"
            case .codePrecise: return "chevron.left.forwardslash.chevron.right"
            }
        }

        var subtitle: String {
            switch self {
            case .fast: return "32K · 4K · 4-bit KV · 并发 4"
            case .balanced: return "128K · 16K · 4-bit KV · 并发 2"
            case .longContext: return "256K · 32K · 4-bit KV · 并发 1"
            case .codePrecise: return "128K · 32K · 8-bit KV · T=0.2"
            }
        }
    }

    private enum SnippetKind: String, CaseIterable, Identifiable {
        case curl
        case python
        case env

        var id: String { rawValue }

        var title: String {
            switch self {
            case .curl: return "curl"
            case .python: return "Python (OpenAI SDK)"
            case .env: return "环境变量"
            }
        }
    }

    private enum HostMode: String, CaseIterable, Identifiable {
        case localhost = "127.0.0.1"
        case lan = "0.0.0.0"
        case custom = "custom"

        var id: String { rawValue }

        var label: String {
            switch self {
            case .localhost: return "127.0.0.1（本机）"
            case .lan: return "0.0.0.0（局域网）"
            case .custom: return "自定义"
            }
        }
    }

    @State private var selectedTab: SettingsTab = .basic
    @State private var activePreset: SmartPreset? = nil
    @State private var presetBanner: String? = nil
    @State private var selectedSnippet: SnippetKind = .curl

    // 复制/操作瞬时反馈
    @State private var copiedApiKey: Bool = false
    @State private var copiedSnippet: Bool = false
    @State private var copiedCommand: Bool = false
    @State private var portHint: String? = nil

    // MARK: - 表单字段状态

    @State private var loaded: Bool = false
    @State private var runner: String = "omlx"
    @State private var name: String = ""
    @State private var portText: String = "8000"
    @State private var hostMode: HostMode = .localhost
    @State private var customHost: String = "127.0.0.1"
    @State private var apiKey: String = ""
    @State private var logLevel: String = "INFO"

    // 上下文与显存
    @State private var contextText: String = ""
    @State private var maxTokensText: String = ""
    @State private var concurrency: Int = 4
    @State private var cacheMaxGbText: String = ""

    // oMLX 显存与推理扩展
    @State private var turboquantKvEnabled: Bool = false
    @State private var turboquantKvBits: Double = 4.0
    @State private var turboquantSkipLast: Bool = true
    @State private var activationFp16Enabled: Bool = false
    @State private var moeExpertOffloadEnabled: Bool = false
    @State private var moeExpertOffloadResidentFraction: Double = 0.25

    // oMLX 推测解码与结构化
    @State private var specEnabled: Bool = false
    @State private var specType: String? = nil
    @State private var specSupported: Bool = false
    @State private var specReason: String = ""
    @State private var mtpFixedDepth: Int = 2
    @State private var specprefillEnabled: Bool = false
    @State private var thinkingBudgetEnabled: Bool = false
    @State private var guidedGrammarEnabled: Bool = false
    @State private var trustRemoteCode: Bool = true
    @State private var forceSampling: Bool = false

    // 通用采样参数
    @State private var temperatureText: String = ""
    @State private var topPText: String = ""
    @State private var topKText: String = ""
    @State private var repeatPenaltyText: String = ""

    // llama.cpp 硬件与 KV 参数
    @State private var flashAttention: Bool = true
    @State private var cacheTypeK: String = "f16"
    @State private var cacheTypeV: String = "f16"
    @State private var gpuLayersText: String = "999"
    @State private var threadsText: String = ""
    @State private var batchSizeText: String = ""
    @State private var mlock: Bool = false
    @State private var jinja: Bool = true

    // 高级 CLI
    @State private var useCustomStartArgs: Bool = false
    @State private var startArgsText: String = ""

    // 保存状态与结果反馈
    @State private var isSaving: Bool = false
    @State private var resultMessage: String? = nil
    @State private var resultIsOk: Bool = true
    @State private var resultRestartRequired: Bool = false

    // MARK: - 静态预设常量

    private let contextPresets: [(label: String, value: Int)] = [
        ("32K", 32768),
        ("64K", 65536),
        ("128K", 131072),
        ("256K", 262144),
        ("512K", 524288),
        ("1M", 1048576)
    ]

    private let maxTokenPresets: [(label: String, value: Int)] = [
        ("4K", 4096),
        ("8K", 8192),
        ("16K", 16384),
        ("32K", 32768),
        ("64K", 65536)
    ]

    private let llamaCacheTypes = ["f16", "q8_0", "q4_0"]
    private let batchSizePresets = [512, 1024, 2048, 4096]
    private let omlxLogLevels = ["DEBUG", "INFO", "WARNING", "ERROR"]
    private let llamaVerbosityLevels: [(value: String, label: String)] = [
        ("0", "0 · 静默"),
        ("1", "1 · 仅错误"),
        ("2", "2 · 警告"),
        ("3", "3 · 常规信息"),
        ("4", "4 · 详细（含速度统计）")
    ]

    // MARK: - 计算属性

    private var isLlama: Bool {
        runner == "llamacpp"
    }

    private var runtimeState: InstanceRuntimeState {
        store.states[instance.key] ?? InstanceRuntimeState()
    }

    private var modelInfo: DiscoveredModel? {
        store.infoForInstance(instance)
    }

    private var effectiveHost: String {
        switch hostMode {
        case .localhost: return "127.0.0.1"
        case .lan: return "0.0.0.0"
        case .custom:
            let trimmed = customHost.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "127.0.0.1" : trimmed
        }
    }

    private var snippetConnectHost: String {
        let h = effectiveHost
        return (h == "0.0.0.0" || h == "::") ? "127.0.0.1" : h
    }

    private var displayPort: String {
        let trimmed = portText.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "\(instance.port)" : trimmed
    }

    private var effectiveApiKeyForSnippet: String {
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "omlx-local-key" : trimmed
    }

    // MARK: - 实时统一内存估算

    private struct MemoryEstimate {
        var weightGb: Double
        var kvGb: Double
        var overheadGb: Double
        var totalGb: Double
        var capGb: Double
        var ratio: Double
        var kvLabel: String
        var fromLiveState: Bool
    }

    private var memoryEstimate: MemoryEstimate {
        let liveMem = runtimeState.memoryGb
        let paramsB = modelInfo?.paramsB
        let quant = (modelInfo?.quant ?? "").lowercased()

        let bytesPerParam: Double = {
            if quant.contains("2bit") || quant.contains("q2") { return 0.35 }
            if quant.contains("3bit") || quant.contains("q3") { return 0.45 }
            if quant.contains("4bit") || quant.contains("q4") || quant.contains("4-bit") || quant.contains("int4") { return 0.58 }
            if quant.contains("5bit") || quant.contains("q5") { return 0.72 }
            if quant.contains("6bit") || quant.contains("q6") { return 0.85 }
            if quant.contains("8bit") || quant.contains("q8") || quant.contains("fp8") || quant.contains("int8") { return 1.08 }
            if quant.contains("fp16") || quant.contains("bf16") || quant.contains("f16") { return 2.05 }
            return 0.65
        }()

        let fromLive = liveMem > 0.2
        let rawWeightGb: Double
        if fromLive {
            rawWeightGb = liveMem
        } else if let pB = paramsB, pB > 0 {
            rawWeightGb = max(0.8, pB * bytesPerParam)
        } else {
            rawWeightGb = 6.0
        }

        // MoE 专家 SSD 卸载按常驻比例折减权重常驻内存
        let effectiveWeightGb: Double
        if !isLlama && moeExpertOffloadEnabled {
            let frac = max(0.1, min(1.0, moeExpertOffloadResidentFraction))
            effectiveWeightGb = rawWeightGb * (0.30 + 0.70 * frac)
        } else {
            effectiveWeightGb = rawWeightGb
        }

        let ctxTokens = Double(Int(contextText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? (isLlama ? 32768 : 131072))
        let effectiveParamsB = (paramsB != nil && paramsB! > 0) ? paramsB! : max(3.0, rawWeightGb / max(0.4, bytesPerParam))

        let kvBytesPerElem: Double
        let kvLabel: String
        if isLlama {
            let bK = llamaCacheBytes(cacheTypeK)
            let bV = llamaCacheBytes(cacheTypeV)
            kvBytesPerElem = (bK + bV) / 2.0
            kvLabel = cacheTypeK == cacheTypeV ? cacheTypeK : "\(cacheTypeK)/\(cacheTypeV)"
        } else if turboquantKvEnabled {
            if turboquantKvBits <= 4.5 {
                kvBytesPerElem = 0.55
                kvLabel = "4-bit KV"
            } else {
                kvBytesPerElem = 1.05
                kvLabel = "8-bit KV"
            }
        } else {
            kvBytesPerElem = 2.0
            kvLabel = "f16 KV"
        }

        // GQA KV cache 估算：f16 基准随模型规模增长，再按 KV 精度与并发槽位缩放
        let f16KvPer1kTokensGb = 0.018 + 0.0022 * min(effectiveParamsB, 120.0)
        let concFactor = 1.0 + Double(max(0, concurrency - 1)) * 0.45
        let kvGb = (max(1024, ctxTokens) / 1024.0) * f16KvPer1kTokensGb * (kvBytesPerElem / 2.0) * concFactor

        let overheadGb = 0.6
        let totalGb = effectiveWeightGb + kvGb + overheadGb
        let capGb = store.sysInfo.metalCapGb > 0
            ? store.sysInfo.metalCapGb
            : (store.sysInfo.totalGb > 0 ? store.sysInfo.totalGb * 0.75 : 64.0)
        let ratio = capGb > 0 ? totalGb / capGb : 0

        return MemoryEstimate(
            weightGb: effectiveWeightGb,
            kvGb: kvGb,
            overheadGb: overheadGb,
            totalGb: totalGb,
            capGb: capGb,
            ratio: ratio,
            kvLabel: kvLabel,
            fromLiveState: fromLive
        )
    }

    private func llamaCacheBytes(_ type: String) -> Double {
        switch type.lowercased() {
        case "q4_0", "q4_1": return 0.55
        case "q8_0": return 1.05
        default: return 2.0
        }
    }

    // MARK: - 主视图

    var body: some View {
        let p = CookPalette(colorScheme)

        VStack(spacing: 0) {
            headerSection(p: p)
            Rectangle().fill(p.line).frame(height: 1)

            tabBarSection(p: p)
            Rectangle().fill(p.line).frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch selectedTab {
                    case .basic:
                        basicNetworkTab(p: p)
                    case .memory:
                        memoryOptimizationTab(p: p)
                    case .inference:
                        inferenceSamplingTab(p: p)
                    case .advanced:
                        advancedToolsTab(p: p)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .background(p.bg)

            Rectangle().fill(p.line).frame(height: 1)
            footerSection(p: p)
        }
        .frame(minWidth: 740, idealWidth: 760, minHeight: 660, idealHeight: 720)
        .onAppear {
            if !loaded {
                loadInitialSettings()
                loaded = true
            }
        }
    }

    // MARK: - 1. 顶部头部区

    private func headerSection(p: CookPalette) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            // 第一行：格式角标 + 实例名 + 状态/端口胶囊 + 关闭按钮
            HStack(spacing: 12) {
                CookFormatBadge(
                    runner: runner,
                    format: modelInfo?.format,
                    size: 40
                )

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 7) {
                        Text(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? instance.name : name)
                            .font(.system(size: 15.5, weight: .bold))
                            .foregroundStyle(p.text)
                            .lineLimit(1)

                        statusPill(p: p)
                        CookParamPill("端口 :\(displayPort)", tint: p.accent)
                        CookParamPill(isLlama ? "llama.cpp" : "oMLX", tint: isLlama ? p.cyan : p.violet)
                    }

                    HStack(spacing: 8) {
                        Text(instance.modelId)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(p.muted)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if let summary = modelInfo?.summaryText, summary != "—" {
                            Text("·")
                                .font(.system(size: 11))
                                .foregroundStyle(p.muted.opacity(0.6))
                            Text(summary)
                                .font(.system(size: 11))
                                .foregroundStyle(p.muted)
                                .lineLimit(1)
                        }
                    }
                }

                Spacer()

                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(p.muted)
                        .frame(width: 28, height: 28)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(p.panel2))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(p.line, lineWidth: 0.9))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .help("关闭设置中心")
            }

            // 第二行：一键场景预设栏（Smart Presets）
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Label("场景预设", systemImage: "wand.and.stars")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(p.muted)

                    HStack(spacing: 6) {
                        ForEach(SmartPreset.allCases) { preset in
                            let isSelected = activePreset == preset
                            Button {
                                applySmartPreset(preset)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: preset.icon)
                                        .font(.system(size: 10.5, weight: .semibold))
                                    Text(preset.title)
                                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                }
                                .foregroundStyle(isSelected ? p.accent : p.text.opacity(0.88))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule().fill(isSelected ? p.accentSoft : p.panel2)
                                )
                                .overlay(
                                    Capsule().strokeBorder(isSelected ? p.accentBorder : p.line, lineWidth: 0.9)
                                )
                            }
                            .buttonStyle(.plain)
                            .help(preset.subtitle)
                        }
                    }

                    Spacer()

                    if let hint = presetBanner {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 10.5))
                            Text(hint)
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(p.green)
                        .transition(.opacity)
                    }
                }
            }

            // 第三行：实时统一内存估算条
            memoryEstimatorBar(p: p)
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .background(p.panel)
    }

    private func statusPill(p: CookPalette) -> some View {
        let st = runtimeState.status
        let tint: Color = {
            switch st {
            case .loaded: return p.green
            case .loading: return p.amber
            case .ready: return p.cyan
            case .other: return p.rose
            case .idleForeign: return p.amber
            case .offline: return p.muted
            }
        }()

        return HStack(spacing: 4) {
            CookStatusDot(status: st, size: 6)
            Text(st.label)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(Capsule().fill(tint.opacity(p.isDark ? 0.16 : 0.10)))
        .overlay(Capsule().strokeBorder(tint.opacity(0.32), lineWidth: 0.8))
    }

    private func memoryEstimatorBar(p: CookPalette) -> some View {
        let est = memoryEstimate
        let clampedRatio = min(max(est.ratio, 0), 1.0)
        let isDanger = est.ratio >= 0.92
        let isWarning = est.ratio >= 0.75 && !isDanger
        let barColor: Color = isDanger ? p.rose : (isWarning ? p.amber : p.green)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: isDanger ? "exclamationmark.octagon.fill" : (isWarning ? "exclamationmark.triangle.fill" : "memorychip"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(barColor)
                    Text("预计峰值统一内存")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(p.text)
                }

                Text(String(format: "%.1f GB / %.1f GB", est.totalGb, est.capGb))
                    .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(barColor)

                Text(
                    String(
                        format: "(%@ %.1fG + %@ %.1fG · %d路)",
                        est.fromLiveState ? "实测基线" : "权重估算",
                        est.weightGb,
                        est.kvLabel,
                        est.kvGb,
                        concurrency
                    )
                )
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(p.muted)
                .lineLimit(1)

                Spacer()

                if isDanger {
                    Text("接近/超出 Metal 上限，建议开启 4-bit KV 或降低并发")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(p.rose)
                } else if isWarning {
                    Text("内存占用偏高（\(Int((est.ratio * 100).rounded()))%）")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(p.amber)
                } else {
                    Text("余量充足（\(Int((est.ratio * 100).rounded()))%）")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(p.green)
                }
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(p.panel3)
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [barColor.opacity(0.85), barColor],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(6, geo.size.width * CGFloat(clampedRatio)))
                        .animation(.easeOut(duration: 0.2), value: clampedRatio)
                }
            }
            .frame(height: 6)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(
                    isDanger
                        ? p.rose.opacity(p.isDark ? 0.12 : 0.07)
                        : (isWarning ? p.amber.opacity(p.isDark ? 0.11 : 0.07) : p.panel2)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(
                    isDanger ? p.rose.opacity(0.45) : (isWarning ? p.amber.opacity(0.42) : p.line),
                    lineWidth: 0.9
                )
        )
    }

    // MARK: - 2. 分段 Tab 导航栏

    private func tabBarSection(p: CookPalette) -> some View {
        HStack(spacing: 6) {
            ForEach(SettingsTab.allCases) { tab in
                let isSelected = selectedTab == tab
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        selectedTab = tab
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(tab.title)
                            .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    }
                    .foregroundStyle(isSelected ? p.accent : p.muted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isSelected ? p.accentSoft : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(isSelected ? p.accentBorder : Color.clear, lineWidth: 0.9)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .background(p.panel)
    }

    // MARK: - Tab 1: 基础与网络

    private func basicNetworkTab(p: CookPalette) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            CookEditorSectionCard(title: "基础信息与网络监听", icon: "network", accent: p.accent, p: p) {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 14) {
                    GridRow {
                        fieldLabel("实例显示名称", cliFlag: "name", p: p)
                        cookTextField("显示名称", text: $name, mono: false, p: p)
                    }

                    GridRow {
                        fieldLabel("监听端口", cliFlag: "--port", p: p)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 8) {
                                cookTextField("例如 8000", text: $portText, mono: true, p: p)
                                    .frame(width: 115)

                                Button {
                                    detectAndFillFreePort()
                                } label: {
                                    Label("检测空闲端口", systemImage: "magnifyingglass.circle")
                                        .font(.system(size: 11.5, weight: .medium))
                                }
                                .cookSecondaryButton()

                                if let hint = portHint {
                                    Text(hint)
                                        .font(.system(size: 11))
                                        .foregroundStyle(p.green)
                                } else {
                                    Text("1024 – 65535")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(p.muted)
                                }
                            }
                        }
                    }

                    GridRow {
                        fieldLabel("监听地址", cliFlag: "--host", p: p)
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                ForEach(HostMode.allCases) { mode in
                                    segmentPillButton(mode.label, selected: hostMode == mode, p: p) {
                                        hostMode = mode
                                    }
                                }
                            }

                            if hostMode == .custom {
                                cookTextField("输入自定义 IP 或主机名，例如 192.168.1.10", text: $customHost, mono: true, p: p)
                            }
                        }
                    }

                    GridRow {
                        fieldLabel("API Key", cliFlag: "--api-key", p: p)
                        HStack(spacing: 8) {
                            cookTextField("Bearer 鉴权密钥", text: $apiKey, mono: true, p: p)

                            Button {
                                apiKey = generateRandomApiKey()
                            } label: {
                                Label("随机生成", systemImage: "key.fill")
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                            .cookSecondaryButton()

                            Button {
                                copyToPasteboard(effectiveApiKeyForSnippet)
                                copiedApiKey = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                                    copiedApiKey = false
                                }
                            } label: {
                                Label(copiedApiKey ? "已复制" : "复制", systemImage: copiedApiKey ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(copiedApiKey ? p.green : p.text)
                            }
                            .cookSecondaryButton()
                        }
                    }

                    GridRow {
                        fieldLabel("日志级别", cliFlag: isLlama ? "-lv / --log-verbosity" : "--log-level", p: p)
                        if isLlama {
                            Picker("", selection: $logLevel) {
                                ForEach(llamaVerbosityLevels, id: \.value) { item in
                                    Text(item.label).tag(item.value)
                                }
                                if !llamaVerbosityLevels.contains(where: { $0.value == logLevel }) {
                                    Text(logLevel).tag(logLevel)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 230)
                        } else {
                            HStack(spacing: 6) {
                                ForEach(omlxLogLevels, id: \.self) { level in
                                    segmentPillButton(level, selected: logLevel.uppercased() == level, p: p) {
                                        logLevel = level
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // 一键接入代码片段卡片
            CookEditorSectionCard(title: "一键接入代码片段", icon: "chevron.left.forwardslash.chevron.right", accent: p.green, p: p) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        ForEach(SnippetKind.allCases) { kind in
                            segmentPillButton(kind.title, selected: selectedSnippet == kind, p: p) {
                                selectedSnippet = kind
                            }
                        }

                        Spacer()

                        Button {
                            copyToPasteboard(currentSnippetCode)
                            copiedSnippet = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                                copiedSnippet = false
                            }
                        } label: {
                            Label(copiedSnippet ? "已复制代码" : "复制代码", systemImage: copiedSnippet ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(copiedSnippet ? p.green : p.text)
                        }
                        .cookSecondaryButton()
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(currentSnippetCode)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(p.text)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(p.isDark ? Color(red: 0.09, green: 0.09, blue: 0.10) : p.panel2)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(p.line, lineWidth: 0.9)
                    )

                    Text("已自动同步上方修改后的监听地址（\(snippetConnectHost)）、端口（:\(displayPort)）、API Key 与模型 ID（\(instance.modelId)）。")
                        .font(.system(size: 11))
                        .foregroundStyle(p.muted)
                }
            }
        }
    }

    private var currentSnippetCode: String {
        let baseUrl = "http://\(snippetConnectHost):\(displayPort)/v1"
        let key = effectiveApiKeyForSnippet
        let model = instance.modelId

        switch selectedSnippet {
        case .curl:
            return """
            curl \(baseUrl)/chat/completions \\
              -H "Content-Type: application/json" \\
              -H "Authorization: Bearer \(key)" \\
              -d '{
                "model": "\(model)",
                "messages": [{"role": "user", "content": "Hello!"}]
              }'
            """
        case .python:
            return """
            from openai import OpenAI

            client = OpenAI(
                base_url="\(baseUrl)",
                api_key="\(key)",
            )
            resp = client.chat.completions.create(
                model="\(model)",
                messages=[{"role": "user", "content": "Hello!"}],
            )
            print(resp.choices[0].message.content)
            """
        case .env:
            return """
            export OPENAI_BASE_URL="\(baseUrl)"
            export OPENAI_API_KEY="\(key)"
            export OPENAI_MODEL="\(model)"
            """
        }
    }

    // MARK: - Tab 2: 上下文与显存优化

    private func memoryOptimizationTab(p: CookPalette) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            CookEditorSectionCard(title: "上下文窗口与并发", icon: "text.alignleft", accent: p.cyan, p: p) {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 14) {
                    GridRow {
                        fieldLabel("上下文长度", cliFlag: isLlama ? "-c / --ctx-size" : "max_context_window", p: p)
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                cookTextField("例如 131072", text: $contextText, mono: true, p: p)
                                    .frame(width: 145)
                                Text("tokens")
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(p.muted)
                            }

                            HStack(spacing: 6) {
                                ForEach(contextPresets, id: \.value) { preset in
                                    let isSelected = contextText.trimmingCharacters(in: .whitespacesAndNewlines) == "\(preset.value)"
                                    presetPillButton(preset.label, selected: isSelected, p: p) {
                                        contextText = "\(preset.value)"
                                    }
                                }
                            }
                        }
                    }

                    if !isLlama {
                        GridRow {
                            fieldLabel("单次最大输出", cliFlag: "max_tokens", p: p)
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 8) {
                                    cookTextField("留空使用默认", text: $maxTokensText, mono: true, p: p)
                                        .frame(width: 145)
                                    Text("tokens")
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(p.muted)
                                }

                                HStack(spacing: 6) {
                                    ForEach(maxTokenPresets, id: \.value) { preset in
                                        let isSelected = maxTokensText.trimmingCharacters(in: .whitespacesAndNewlines) == "\(preset.value)"
                                        presetPillButton(preset.label, selected: isSelected, p: p) {
                                            maxTokensText = "\(preset.value)"
                                        }
                                    }
                                }
                            }
                        }
                    }

                    GridRow {
                        fieldLabel("最大并发", cliFlag: isLlama ? "--parallel" : "--max-concurrent-requests", p: p)
                        HStack(spacing: 10) {
                            Stepper(value: $concurrency, in: 1...64) {
                                Text("\(concurrency) 路")
                                    .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(p.text)
                                    .frame(width: 54, alignment: .leading)
                            }
                            Text("同时处理的请求槽位数（1 – 64），越低越省 KV 显存")
                                .font(.system(size: 11.5))
                                .foregroundStyle(p.muted)
                        }
                    }
                }
            }

            if !isLlama {
                omlxMemoryCard(p: p)
            } else {
                llamaHardwareCard(p: p)
            }
        }
    }

    private func omlxMemoryCard(p: CookPalette) -> some View {
        CookEditorSectionCard(title: "oMLX 显存与缓存优化", icon: "memorychip", accent: p.violet, p: p) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 14) {
                GridRow {
                    fieldLabel("SSD 前缀缓存上限", cliFlag: "--paged-ssd-cache-max-size", p: p)
                    HStack(spacing: 8) {
                        cookTextField("例如 80", text: $cacheMaxGbText, mono: true, p: p)
                            .frame(width: 100)
                        Text("GB（Paged KV Cache 磁盘上限，0 表示不限）")
                            .font(.system(size: 11.5))
                            .foregroundStyle(p.muted)
                    }
                }

                GridRow {
                    fieldLabel("TurboQuant KV 量化", cliFlag: "turboquant_kv_enabled", p: p)
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("启用 TurboQuant KV 缓存压缩（大幅降低长上下文显存占用）", isOn: $turboquantKvEnabled)
                            .font(.system(size: 12.5))

                        HStack(spacing: 12) {
                            HStack(spacing: 6) {
                                Text("精度")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(p.muted)
                                segmentPillButton("4-bit（省显存）", selected: turboquantKvBits <= 4.5, p: p) {
                                    turboquantKvBits = 4.0
                                }
                                segmentPillButton("8-bit（高精度）", selected: turboquantKvBits > 4.5, p: p) {
                                    turboquantKvBits = 8.0
                                }
                            }
                            .disabled(!turboquantKvEnabled)
                            .opacity(turboquantKvEnabled ? 1.0 : 0.45)

                            Text("turboquant_kv_bits")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(p.muted)
                        }

                        HStack(spacing: 8) {
                            Toggle("尾层保护（保留末层高精度 KV 以稳定生成质量）", isOn: $turboquantSkipLast)
                                .font(.system(size: 12))
                                .disabled(!turboquantKvEnabled)
                                .opacity(turboquantKvEnabled ? 1.0 : 0.45)
                            Text("turboquant_skip_last")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(p.muted)
                        }
                    }
                }

                GridRow {
                    fieldLabel("FP16 激活加速", cliFlag: "activation_fp16_enabled", p: p)
                    Toggle("使用 FP16 激活值计算以提升 Apple Silicon 推理吞吐", isOn: $activationFp16Enabled)
                        .font(.system(size: 12.5))
                }

                GridRow {
                    fieldLabel("MoE 专家 SSD 卸载", cliFlag: "moe_expert_offload_enabled", p: p)
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("将低频 MoE 专家权重按需卸载至 SSD（超大 MoE 模型防 OOM）", isOn: $moeExpertOffloadEnabled)
                            .font(.system(size: 12.5))

                        HStack(spacing: 10) {
                            Text("常驻内存比例")
                                .font(.system(size: 11.5))
                                .foregroundStyle(p.muted)

                            Slider(value: $moeExpertOffloadResidentFraction, in: 0.10...1.0, step: 0.05)
                                .frame(width: 200)
                                .disabled(!moeExpertOffloadEnabled)

                            Text("\(Int((moeExpertOffloadResidentFraction * 100).rounded()))%")
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                .foregroundStyle(moeExpertOffloadEnabled ? p.accent : p.muted)
                                .frame(width: 42, alignment: .trailing)

                            Text("moe_expert_offload_resident_fraction")
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(p.muted)
                                .lineLimit(1)
                        }
                        .opacity(moeExpertOffloadEnabled ? 1.0 : 0.45)
                    }
                }
            }
        }
    }

    private func llamaHardwareCard(p: CookPalette) -> some View {
        CookEditorSectionCard(title: "llama.cpp 硬件与 KV 缓存优化", icon: "cpu", accent: p.accent, p: p) {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 14) {
                GridRow {
                    fieldLabel("Flash Attention", cliFlag: "-fa / --flash-attn", p: p)
                    Toggle("启用 Flash Attention 加速长上下文注意力并降低显存占用", isOn: $flashAttention)
                        .font(.system(size: 12.5))
                }

                GridRow {
                    fieldLabel("K Cache 精度", cliFlag: "--cache-type-k", p: p)
                    HStack(spacing: 6) {
                        ForEach(llamaCacheTypes, id: \.self) { ct in
                            segmentPillButton(ct, selected: cacheTypeK == ct, p: p) {
                                cacheTypeK = ct
                            }
                        }
                        Text("q4_0 最省显存，f16 精度最高")
                            .font(.system(size: 11))
                            .foregroundStyle(p.muted)
                            .padding(.leading, 4)
                    }
                }

                GridRow {
                    fieldLabel("V Cache 精度", cliFlag: "--cache-type-v", p: p)
                    HStack(spacing: 6) {
                        ForEach(llamaCacheTypes, id: \.self) { ct in
                            segmentPillButton(ct, selected: cacheTypeV == ct, p: p) {
                                cacheTypeV = ct
                            }
                        }
                    }
                }

                GridRow {
                    fieldLabel("GPU 卸载层数", cliFlag: "-ngl / --n-gpu-layers", p: p)
                    HStack(spacing: 8) {
                        cookTextField("例如 999", text: $gpuLayersText, mono: true, p: p)
                            .frame(width: 110)
                        presetPillButton("999（全部 GPU）", selected: gpuLayersText.trimmingCharacters(in: .whitespacesAndNewlines) == "999", p: p) {
                            gpuLayersText = "999"
                        }
                        presetPillButton("0（纯 CPU）", selected: gpuLayersText.trimmingCharacters(in: .whitespacesAndNewlines) == "0", p: p) {
                            gpuLayersText = "0"
                        }
                    }
                }

                GridRow {
                    fieldLabel("CPU 线程数", cliFlag: "-t / --threads", p: p)
                    HStack(spacing: 8) {
                        cookTextField("留空自动", text: $threadsText, mono: true, p: p)
                            .frame(width: 110)
                        Text("建议留空或设为性能核心数")
                            .font(.system(size: 11.5))
                            .foregroundStyle(p.muted)
                    }
                }

                GridRow {
                    fieldLabel("批处理大小", cliFlag: "-b / --batch-size", p: p)
                    HStack(spacing: 8) {
                        cookTextField("留空默认", text: $batchSizeText, mono: true, p: p)
                            .frame(width: 110)
                        ForEach(batchSizePresets, id: \.self) { val in
                            presetPillButton("\(val)", selected: batchSizeText.trimmingCharacters(in: .whitespacesAndNewlines) == "\(val)", p: p) {
                                batchSizeText = "\(val)"
                            }
                        }
                    }
                }

                GridRow {
                    fieldLabel("锁内存", cliFlag: "--mlock", p: p)
                    Toggle("锁定模型权重在物理内存中，防止被系统换出到 Swap", isOn: $mlock)
                        .font(.system(size: 12.5))
                }

                GridRow {
                    fieldLabel("Jinja 模板", cliFlag: "--jinja", p: p)
                    Toggle("启用 Jinja 聊天模板引擎（工具调用 / 复杂对话推荐开启）", isOn: $jinja)
                        .font(.system(size: 12.5))
                }
            }
        }
    }

    // MARK: - Tab 3: 推理、推测与采样

    private func inferenceSamplingTab(p: CookPalette) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if !isLlama {
                CookEditorSectionCard(title: "推测解码（oMLX）", icon: "bolt.circle.fill", accent: p.rose, p: p) {
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 14) {
                        GridRow {
                            fieldLabel("MTP / 推测解码", cliFlag: "mtp_enabled", p: p)
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 8) {
                                    Toggle("启用 MTP / DFlash / DSpark 推测解码加速", isOn: $specEnabled)
                                        .font(.system(size: 12.5))
                                        .disabled(!specSupported)
                                    if let st = specType, !st.isEmpty {
                                        CookParamPill(st, tint: p.rose)
                                    }
                                }
                                if !specReason.isEmpty {
                                    Text(specReason)
                                        .font(.system(size: 11))
                                        .foregroundStyle(specSupported ? p.muted : p.amber)
                                } else if !specSupported {
                                    Text("当前模型未检测到可用的推测解码头（MTP / DFlash / DSpark），因此已禁用。")
                                        .font(.system(size: 11))
                                        .foregroundStyle(p.amber)
                                }
                            }
                        }

                        GridRow {
                            fieldLabel("MTP 预测深度", cliFlag: "mtp_fixed_depth", p: p)
                            HStack(spacing: 6) {
                                ForEach(1...6, id: \.self) { depth in
                                    presetPillButton("\(depth)", selected: mtpFixedDepth == depth, p: p) {
                                        mtpFixedDepth = depth
                                    }
                                }
                                Text("步（推荐 2 – 4，越高单步吞吐越高但验证开销略增）")
                                    .font(.system(size: 11))
                                    .foregroundStyle(p.muted)
                                    .padding(.leading, 4)
                            }
                            .disabled(!specSupported || !specEnabled)
                            .opacity((specSupported && specEnabled) ? 1.0 : 0.45)
                        }

                        GridRow {
                            fieldLabel("SpecPrefill", cliFlag: "specprefill_enabled", p: p)
                            Toggle("启用 SpecPrefill 长提示词稀疏预填充加速", isOn: $specprefillEnabled)
                                .font(.system(size: 12.5))
                        }
                    }
                }

                CookEditorSectionCard(title: "思考与结构化（oMLX）", icon: "brain.head.profile", accent: p.violet, p: p) {
                    Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 14) {
                        GridRow {
                            fieldLabel("思考预算控制", cliFlag: "thinking_budget_enabled", p: p)
                            Toggle("允许按预算限制推理模型 <think> 思考长度，避免无限思考", isOn: $thinkingBudgetEnabled)
                                .font(.system(size: 12.5))
                        }

                        GridRow {
                            fieldLabel("受限语法 / JSON", cliFlag: "guided_grammar_enabled", p: p)
                            Toggle("启用受限语法与 JSON Schema 结构化输出约束", isOn: $guidedGrammarEnabled)
                                .font(.system(size: 12.5))
                        }

                        GridRow {
                            fieldLabel("信任远程代码", cliFlag: "trust_remote_code", p: p)
                            Toggle("允许加载模型目录内自定义的 tokenizer / model 脚本", isOn: $trustRemoteCode)
                                .font(.system(size: 12.5))
                        }
                    }
                }
            }

            // 默认采样参数（oMLX + llama.cpp 通用）
            CookEditorSectionCard(
                title: "默认采样参数",
                icon: "dial.medium.fill",
                accent: p.accent,
                p: p,
                trailing: {
                    Button {
                        temperatureText = ""
                        topPText = ""
                        topKText = ""
                        repeatPenaltyText = ""
                    } label: {
                        Label("清空恢复默认", systemImage: "arrow.counterclockwise")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .cookSecondaryButton()
                }
            ) {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 14) {
                    if !isLlama {
                        GridRow {
                            fieldLabel("强制服务端采样", cliFlag: "force_sampling", p: p)
                            Toggle("强制使用下方采样参数覆盖客户端请求中的值", isOn: $forceSampling)
                                .font(.system(size: 12.5))
                        }
                    }

                    GridRow {
                        fieldLabel("Temperature", cliFlag: isLlama ? "--temp" : "temperature", p: p)
                        HStack(spacing: 8) {
                            cookTextField("留空默认（0.0 – 2.0）", text: $temperatureText, mono: true, p: p)
                                .frame(width: 155)
                            ForEach(["0.0", "0.2", "0.6", "0.7", "1.0"], id: \.self) { val in
                                presetPillButton(val, selected: temperatureText.trimmingCharacters(in: .whitespacesAndNewlines) == val, p: p) {
                                    temperatureText = val
                                }
                            }
                        }
                    }

                    GridRow {
                        fieldLabel("Top-P", cliFlag: isLlama ? "--top-p" : "top_p", p: p)
                        HStack(spacing: 8) {
                            cookTextField("留空默认（0.0 – 1.0）", text: $topPText, mono: true, p: p)
                                .frame(width: 155)
                            ForEach(["0.8", "0.9", "0.95", "1.0"], id: \.self) { val in
                                presetPillButton(val, selected: topPText.trimmingCharacters(in: .whitespacesAndNewlines) == val, p: p) {
                                    topPText = val
                                }
                            }
                        }
                    }

                    GridRow {
                        fieldLabel("Top-K", cliFlag: isLlama ? "--top-k" : "top_k", p: p)
                        HStack(spacing: 8) {
                            cookTextField("留空默认（如 20 / 40）", text: $topKText, mono: true, p: p)
                                .frame(width: 155)
                            ForEach(["20", "40", "64"], id: \.self) { val in
                                presetPillButton(val, selected: topKText.trimmingCharacters(in: .whitespacesAndNewlines) == val, p: p) {
                                    topKText = val
                                }
                            }
                        }
                    }

                    GridRow {
                        fieldLabel("Repeat Penalty", cliFlag: isLlama ? "--repeat-penalty" : "repetition_penalty", p: p)
                        HStack(spacing: 8) {
                            cookTextField("留空默认（如 1.05）", text: $repeatPenaltyText, mono: true, p: p)
                                .frame(width: 155)
                            ForEach(["1.0", "1.05", "1.1"], id: \.self) { val in
                                presetPillButton(val, selected: repeatPenaltyText.trimmingCharacters(in: .whitespacesAndNewlines) == val, p: p) {
                                    repeatPenaltyText = val
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tab 4: 高级 CLI 与快捷工具

    private func advancedToolsTab(p: CookPalette) -> some View {
        let cmdPreview = formattedStartCommandPreview

        return VStack(alignment: .leading, spacing: 14) {
            CookEditorSectionCard(
                title: "完整启动命令预览",
                icon: "terminal.fill",
                accent: p.accent,
                p: p,
                trailing: {
                    Button {
                        copyToPasteboard(cmdPreview)
                        copiedCommand = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                            copiedCommand = false
                        }
                    } label: {
                        Label(copiedCommand ? "已复制命令" : "一键复制命令", systemImage: copiedCommand ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(copiedCommand ? p.green : p.text)
                    }
                    .cookSecondaryButton()
                }
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(cmdPreview.isEmpty ? "（当前实例无启动命令参数）" : cmdPreview)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(p.text)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(p.isDark ? Color(red: 0.09, green: 0.09, blue: 0.10) : p.panel2)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(p.line, lineWidth: 0.9)
                    )

                    Text("start[] · 保存表单时将自动同步 CLI 参数；若需完全自定义，请开启下方直接编辑。")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(p.muted)
                }
            }

            CookEditorSectionCard(title: "直接编辑启动命令参数", icon: "square.and.pencil", accent: p.amber, p: p) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Toggle("直接编辑启动命令参数（覆盖上方表单生成的 CLI 参数）", isOn: $useCustomStartArgs)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(p.text)
                        if useCustomStartArgs {
                            CookParamPill("已启用自定义", tint: p.amber)
                        }
                    }

                    Text("每行填写一个参数（例如可执行文件路径、--port、8000 等）。开启后保存将直接使用下方参数数组；关闭则由表单自动合成。")
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.muted)

                    TextEditor(text: $startArgsText)
                        .font(.system(size: 12, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 150, maxHeight: 220)
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(p.isDark ? Color(red: 0.09, green: 0.09, blue: 0.10) : p.panel2)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(useCustomStartArgs ? p.accentBorder : p.line, lineWidth: 1)
                        )
                        .disabled(!useCustomStartArgs)
                        .opacity(useCustomStartArgs ? 1.0 : 0.55)
                }
            }

            CookEditorSectionCard(title: "目录与配置文件快捷工具", icon: "folder.fill", accent: p.cyan, p: p) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Button {
                            openModelPathInFinder()
                        } label: {
                            Label("在 Finder 中打开模型目录", systemImage: "folder")
                        }
                        .cookSecondaryButton()
                        .disabled((instance.modelPath ?? "").isEmpty)

                        Button {
                            openStateOrLogDirInFinder()
                        } label: {
                            Label("打开运行状态 / 日志目录", systemImage: "doc.text.magnifyingglass")
                        }
                        .cookSecondaryButton()

                        Button {
                            openModelSettingsFile()
                        } label: {
                            Label("打开 model_settings.json", systemImage: "curlybraces")
                        }
                        .cookSecondaryButton()
                        .disabled(isLlama || modelSettingsFilePath == nil)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        if let mp = instance.modelPath, !mp.isEmpty {
                            Text("模型路径：\(mp)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(p.muted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        if let dir = stateOrLogDirectoryPath {
                            Text("状态/日志：\(dir)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(p.muted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }
            }
        }
    }

    private var formattedStartCommandPreview: String {
        let lines = startArgsText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return lines.map { arg -> String in
            if arg.contains(" ") || arg.contains("\"") {
                return "\"\(arg.replacingOccurrences(of: "\"", with: "\\\""))\""
            }
            return arg
        }.joined(separator: " ")
    }

    // MARK: - 3. 底部固定操作栏

    private func footerSection(p: CookPalette) -> some View {
        HStack(spacing: 12) {
            if let msg = resultMessage, !msg.isEmpty {
                let statusColor: Color = resultIsOk
                    ? (resultRestartRequired ? p.amber : p.green)
                    : p.rose
                HStack(spacing: 7) {
                    Image(
                        systemName: resultIsOk
                            ? (resultRestartRequired ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            : "xmark.octagon.fill"
                    )
                    .font(.system(size: 12, weight: .semibold))
                    Text(msg)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(statusColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(statusColor.opacity(p.isDark ? 0.16 : 0.10))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(statusColor.opacity(0.32), lineWidth: 0.9)
                )
            } else {
                Text(isLlama ? "llama.cpp 参数修改后需重启实例生效" : "model_settings 参数支持热生效，端口/并发/CLI 改动需重启")
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.muted)
                    .lineLimit(1)
            }

            Spacer()

            Button("取消") {
                dismiss()
            }
            .cookSecondaryButton()
            .disabled(isSaving)

            Button {
                Task { await performSave(andRestart: false) }
            } label: {
                if isSaving {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.75)
                } else {
                    Label("保存配置", systemImage: "checkmark")
                }
            }
            .cookPrimaryButton()
            .disabled(isSaving)

            Button {
                Task { await performSave(andRestart: true) }
            } label: {
                Label("保存并重启", systemImage: "arrow.triangle.2.circlepath")
            }
            .cookGreenButton()
            .disabled(isSaving)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 13)
        .background(p.panel)
    }

    // MARK: - 通用表单控件

    private func fieldLabel(_ title: String, cliFlag: String, p: CookPalette) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(p.text)
            Text(cliFlag)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(p.muted)
        }
        .frame(width: 152, alignment: .trailing)
    }

    private func cookTextField(
        _ placeholder: String,
        text: Binding<String>,
        mono: Bool,
        p: CookPalette
    ) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .font(mono ? .system(size: 12.5, design: .monospaced) : .system(size: 12.5))
            .foregroundStyle(p.text)
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(p.panel2))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(p.line, lineWidth: 0.9))
    }

    private func presetPillButton(
        _ title: String,
        selected: Bool,
        p: CookPalette,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: selected ? .semibold : .medium, design: .monospaced))
                .foregroundStyle(selected ? p.accent : p.muted)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(selected ? p.accentSoft : p.panel2)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(selected ? p.accentBorder : p.line, lineWidth: 0.85)
                )
        }
        .buttonStyle(.plain)
    }

    private func segmentPillButton(
        _ title: String,
        selected: Bool,
        p: CookPalette,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? p.accent : p.muted)
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(selected ? p.accentSoft : p.panel2)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(selected ? p.accentBorder : p.line, lineWidth: 0.9)
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - 场景预设应用

    private func applySmartPreset(_ preset: SmartPreset) {
        activePreset = preset
        switch preset {
        case .fast:
            contextText = "32768"
            maxTokensText = "4096"
            concurrency = 4
            if isLlama {
                flashAttention = true
                cacheTypeK = "q4_0"
                cacheTypeV = "q4_0"
            } else {
                turboquantKvEnabled = true
                turboquantKvBits = 4.0
                turboquantSkipLast = true
                if specSupported {
                    specEnabled = true
                    mtpFixedDepth = 2
                }
            }

        case .balanced:
            contextText = "131072"
            maxTokensText = "16384"
            concurrency = 2
            if isLlama {
                flashAttention = true
                cacheTypeK = "q4_0"
                cacheTypeV = "q4_0"
            } else {
                turboquantKvEnabled = true
                turboquantKvBits = 4.0
                turboquantSkipLast = true
                if specSupported {
                    specEnabled = true
                    mtpFixedDepth = 2
                }
            }

        case .longContext:
            contextText = "262144"
            maxTokensText = "32768"
            concurrency = 1
            if isLlama {
                flashAttention = true
                cacheTypeK = "q4_0"
                cacheTypeV = "q4_0"
            } else {
                turboquantKvEnabled = true
                turboquantKvBits = 4.0
                turboquantSkipLast = true
            }

        case .codePrecise:
            contextText = "131072"
            maxTokensText = "32768"
            temperatureText = "0.2"
            topPText = "0.9"
            if isLlama {
                flashAttention = true
                cacheTypeK = "q8_0"
                cacheTypeV = "q8_0"
            } else {
                turboquantKvEnabled = true
                turboquantKvBits = 8.0
                turboquantSkipLast = true
                thinkingBudgetEnabled = true
            }
        }

        withAnimation(.easeOut(duration: 0.16)) {
            presetBanner = "已套用「\(preset.title)」"
        }
        let targetPreset = preset
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            if activePreset == targetPreset {
                withAnimation(.easeInOut(duration: 0.2)) {
                    presetBanner = nil
                }
            }
        }
    }

    // MARK: - 实用动作辅助

    private func detectAndFillFreePort() {
        let otherPorts = Set(
            store.config.instances
                .filter { $0.key != instance.key }
                .map(\.port)
        )
        let current = Int(portText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? instance.port
        let startPort = max(1024, min(65000, current + 1))
        if let free = ConfigManager.pickNextFreePort(excluding: otherPorts, startingAt: startPort) {
            portText = "\(free)"
            portHint = "已自动填入空闲端口 :\(free)"
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
                portHint = nil
            }
        } else {
            resultIsOk = false
            resultRestartRequired = false
            resultMessage = "未检测到可用空闲端口，请手动输入。"
        }
    }

    private func generateRandomApiKey() -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        var chars: [Character] = []
        chars.reserveCapacity(24)
        for _ in 0..<24 {
            if let c = alphabet.randomElement() {
                chars.append(c)
            }
        }
        return "sk-lmm-" + String(chars)
    }

    private func copyToPasteboard(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    private var stateOrLogDirectoryPath: String? {
        if let stateDir = instance.effectiveStateDir, !stateDir.isEmpty {
            return stateDir
        }
        if let logPath = instance.logPath, !logPath.isEmpty {
            return URL(fileURLWithPath: logPath).deletingLastPathComponent().path
        }
        return ConfigManager.defaultLogsDir
    }

    private var modelSettingsFilePath: String? {
        guard let stateDir = instance.effectiveStateDir, !stateDir.isEmpty else { return nil }
        return (stateDir as NSString).appendingPathComponent("model_settings.json")
    }

    private func openModelPathInFinder() {
        guard let rawPath = instance.modelPath, !rawPath.isEmpty else { return }
        var isDir: ObjCBool = false
        let url = URL(fileURLWithPath: rawPath)
        if FileManager.default.fileExists(atPath: rawPath, isDirectory: &isDir) {
            if isDir.boolValue {
                NSWorkspace.shared.open(url)
            } else {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        } else {
            NSWorkspace.shared.open(url.deletingLastPathComponent())
        }
    }

    private func openStateOrLogDirInFinder() {
        guard let dir = stateOrLogDirectoryPath else { return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(URL(fileURLWithPath: dir))
    }

    private func openModelSettingsFile() {
        guard let path = modelSettingsFilePath else { return }
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.open(url)
        } else {
            NSWorkspace.shared.open(url.deletingLastPathComponent())
        }
    }

    // MARK: - 数据加载与保存

    private func loadInitialSettings() {
        let s = store.readSettings(for: instance)
        runner = s.runner
        name = s.name
        portText = "\(s.port)"

        if s.host == "127.0.0.1" {
            hostMode = .localhost
            customHost = "127.0.0.1"
        } else if s.host == "0.0.0.0" {
            hostMode = .lan
            customHost = "0.0.0.0"
        } else {
            hostMode = .custom
            customHost = s.host
        }

        apiKey = s.apiKey
        if s.runner == "llamacpp" {
            logLevel = s.logLevel.isEmpty ? "4" : s.logLevel
        } else {
            let upper = s.logLevel.uppercased()
            logLevel = omlxLogLevels.contains(upper) ? upper : (s.logLevel.isEmpty ? "INFO" : s.logLevel)
        }

        contextText = s.context.map { "\($0)" } ?? ""
        maxTokensText = s.maxTokens.map { "\($0)" } ?? ""
        concurrency = max(1, min(64, s.concurrency ?? 4))
        cacheMaxGbText = s.cacheMaxGb.map { "\($0)" } ?? ""

        // oMLX 扩展
        turboquantKvEnabled = s.turboquantKvEnabled
        turboquantKvBits = s.turboquantKvBits
        turboquantSkipLast = s.turboquantSkipLast
        activationFp16Enabled = s.activationFp16Enabled
        moeExpertOffloadEnabled = s.moeExpertOffloadEnabled
        moeExpertOffloadResidentFraction = max(0.10, min(1.0, s.moeExpertOffloadResidentFraction))

        specEnabled = s.specEnabled
        specType = s.specType
        specSupported = s.specSupported
        specReason = s.specReason
        mtpFixedDepth = max(1, min(6, s.mtpFixedDepth))
        specprefillEnabled = s.specprefillEnabled
        thinkingBudgetEnabled = s.thinkingBudgetEnabled
        guidedGrammarEnabled = s.guidedGrammarEnabled
        trustRemoteCode = s.trustRemoteCode
        forceSampling = s.forceSampling

        // 通用采样
        temperatureText = s.temperature.map(formatCompactDouble) ?? ""
        topPText = s.topP.map(formatCompactDouble) ?? ""
        topKText = s.topK.map { "\($0)" } ?? ""
        repeatPenaltyText = s.repeatPenalty.map(formatCompactDouble) ?? ""

        // llama.cpp 硬件与 KV
        flashAttention = s.flashAttention
        cacheTypeK = s.cacheTypeK
        cacheTypeV = s.cacheTypeV
        gpuLayersText = s.gpuLayers.map { "\($0)" } ?? ""
        threadsText = s.threads.map { "\($0)" } ?? ""
        batchSizeText = s.batchSize.map { "\($0)" } ?? ""
        mlock = s.mlock
        jinja = s.jinja

        startArgsText = s.startArgs.joined(separator: "\n")
    }

    private func formatCompactDouble(_ value: Double) -> String {
        let rounded = (value * 1000).rounded() / 1000
        if rounded == rounded.rounded() {
            return String(format: "%.1f", rounded)
        }
        var s = String(format: "%.3f", rounded)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.append("0") }
        return s
    }

    private func parseOptionalDouble(_ text: String, fieldName: String, range: ClosedRange<Double>? = nil) -> (ok: Bool, value: Double?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return (true, nil) }
        guard let v = Double(trimmed) else {
            resultIsOk = false
            resultRestartRequired = false
            resultMessage = "\(fieldName) 必须是有效数字。"
            return (false, nil)
        }
        if let range, !range.contains(v) {
            resultIsOk = false
            resultRestartRequired = false
            resultMessage = "\(fieldName) 必须在 \(formatCompactDouble(range.lowerBound)) – \(formatCompactDouble(range.upperBound)) 之间。"
            return (false, nil)
        }
        return (true, v)
    }

    private func parseOptionalInt(_ text: String, fieldName: String, minValue: Int) -> (ok: Bool, value: Int?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return (true, nil) }
        guard let v = Int(trimmed), v >= minValue else {
            resultIsOk = false
            resultRestartRequired = false
            resultMessage = "\(fieldName) 必须是不少于 \(minValue) 的整数。"
            return (false, nil)
        }
        return (true, v)
    }

    private func buildEditedSettings() -> InstanceEditableSettings? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            resultIsOk = false
            resultRestartRequired = false
            resultMessage = "实例名称不能为空。"
            return nil
        }

        guard let parsedPort = Int(portText.trimmingCharacters(in: .whitespacesAndNewlines)),
              (1024...65535).contains(parsedPort) else {
            resultIsOk = false
            resultRestartRequired = false
            resultMessage = "监听端口必须是 1024 – 65535 之间的整数。"
            return nil
        }

        let ctxParsed = parseOptionalInt(contextText, fieldName: "上下文长度", minValue: 1024)
        guard ctxParsed.ok else { return nil }

        let maxTokParsed = parseOptionalInt(maxTokensText, fieldName: "单次最大输出", minValue: 1)
        guard maxTokParsed.ok else { return nil }

        let cacheParsed = parseOptionalInt(cacheMaxGbText, fieldName: "SSD 缓存上限", minValue: 0)
        guard cacheParsed.ok else { return nil }

        let tempParsed = parseOptionalDouble(temperatureText, fieldName: "Temperature", range: 0.0...2.0)
        guard tempParsed.ok else { return nil }

        let topPParsed = parseOptionalDouble(topPText, fieldName: "Top-P", range: 0.01...1.0)
        guard topPParsed.ok else { return nil }

        let topKParsed = parseOptionalInt(topKText, fieldName: "Top-K", minValue: 0)
        guard topKParsed.ok else { return nil }

        let rpParsed = parseOptionalDouble(repeatPenaltyText, fieldName: "Repeat Penalty", range: 0.1...5.0)
        guard rpParsed.ok else { return nil }

        let nglParsed = parseOptionalInt(gpuLayersText, fieldName: "GPU 卸载层数", minValue: 0)
        guard nglParsed.ok else { return nil }

        let threadsParsed = parseOptionalInt(threadsText, fieldName: "CPU 线程数", minValue: 1)
        guard threadsParsed.ok else { return nil }

        let batchParsed = parseOptionalInt(batchSizeText, fieldName: "批处理大小", minValue: 1)
        guard batchParsed.ok else { return nil }

        let parsedArgs = startArgsText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if useCustomStartArgs && parsedArgs.isEmpty {
            resultIsOk = false
            resultRestartRequired = false
            resultMessage = "已开启直接编辑启动命令参数，请至少填写一行可执行命令。"
            return nil
        }

        return InstanceEditableSettings(
            key: instance.key,
            runner: runner,
            name: trimmedName,
            port: parsedPort,
            host: effectiveHost,
            apiKey: apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
            context: ctxParsed.value,
            maxTokens: isLlama ? nil : maxTokParsed.value,
            concurrency: max(1, min(64, concurrency)),
            cacheMaxGb: isLlama ? nil : cacheParsed.value,
            specEnabled: specSupported ? specEnabled : false,
            specType: specType,
            specSupported: specSupported,
            specReason: specReason,
            logLevel: isLlama ? logLevel : logLevel.lowercased(),
            startArgs: parsedArgs,
            turboquantKvEnabled: turboquantKvEnabled,
            turboquantKvBits: turboquantKvBits,
            turboquantSkipLast: turboquantSkipLast,
            activationFp16Enabled: activationFp16Enabled,
            mtpFixedDepth: max(1, min(6, mtpFixedDepth)),
            specprefillEnabled: specprefillEnabled,
            thinkingBudgetEnabled: thinkingBudgetEnabled,
            guidedGrammarEnabled: guidedGrammarEnabled,
            moeExpertOffloadEnabled: moeExpertOffloadEnabled,
            moeExpertOffloadResidentFraction: max(0.10, min(1.0, moeExpertOffloadResidentFraction)),
            trustRemoteCode: trustRemoteCode,
            forceSampling: forceSampling,
            temperature: tempParsed.value,
            topP: topPParsed.value,
            topK: topKParsed.value,
            repeatPenalty: rpParsed.value,
            flashAttention: flashAttention,
            cacheTypeK: cacheTypeK,
            cacheTypeV: cacheTypeV,
            gpuLayers: nglParsed.value,
            threads: threadsParsed.value,
            batchSize: batchParsed.value,
            mlock: mlock,
            jinja: jinja
        )
    }

    private func performSave(andRestart: Bool) async {
        guard let edited = buildEditedSettings() else { return }
        isSaving = true
        resultMessage = nil

        let res = await store.saveSettings(edited, useCustomStartArgs: useCustomStartArgs, for: instance)
        resultIsOk = res.ok
        resultRestartRequired = res.restartRequired
        resultMessage = res.message

        if res.ok {
            if let updated = store.config.instances.first(where: { $0.key == instance.key }) {
                if !useCustomStartArgs, let args = updated.start {
                    startArgsText = args.joined(separator: "\n")
                }
                if andRestart {
                    await store.restart(updated)
                    isSaving = false
                    dismiss()
                    return
                }
            } else if andRestart {
                await store.restart(instance)
                isSaving = false
                dismiss()
                return
            }
        }

        isSaving = false
    }
}

// MARK: - 表单分组卡片容器

private struct CookEditorSectionCard<Content: View, Trailing: View>: View {
    let title: String
    let icon: String
    let accent: Color
    let p: CookPalette
    @ViewBuilder let trailing: () -> Trailing
    @ViewBuilder let content: () -> Content

    init(
        title: String,
        icon: String,
        accent: Color,
        p: CookPalette,
        @ViewBuilder trailing: @escaping () -> Trailing,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.icon = icon
        self.accent = accent
        self.p = p
        self.trailing = trailing
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(accent)
                    .frame(width: 3, height: 14)
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(accent)
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(p.text)
                Spacer()
                trailing()
            }

            content()
        }
        .padding(16)
        .cookCard(cornerRadius: 12)
    }
}

private extension CookEditorSectionCard where Trailing == EmptyView {
    init(
        title: String,
        icon: String,
        accent: Color,
        p: CookPalette,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(
            title: title,
            icon: icon,
            accent: accent,
            p: p,
            trailing: { EmptyView() },
            content: content
        )
    }
}
