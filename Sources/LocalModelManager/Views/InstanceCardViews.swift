import SwiftUI

// MARK: - 状态辅助扩展（供菜单栏与业务页面复用）

extension InstanceStatus {
    var statusColor: Color {
        switch self {
        case .loaded: return .green
        case .loading: return .orange
        case .ready: return .yellow
        case .other: return .red
        case .idleForeign: return .blue
        case .offline: return .secondary
        }
    }

    var startButtonTitle: String {
        switch self {
        case .idleForeign: return "接管并加载"
        case .ready: return "加载模型"
        default: return "启动服务"
        }
    }

    var canRestart: Bool {
        self == .loaded || self == .loading || self == .ready
    }

    var canStop: Bool {
        self == .loaded || self == .loading || self == .ready || self == .idleForeign
    }

    var canRemove: Bool {
        self == .offline || self == .other || self == .idleForeign
    }
}

// MARK: - 轻量启动预设摘要（零磁盘 IO，直接从 ModelInstance.start 解析）

private struct InstancePresetSummary {
    var contextLabel: String?
    var maxTokensLabel: String?
    var concurrencyLabel: String?
    var cacheLabel: String?
    var specLabel: String?
    var specEnabled: Bool = false
    var logLevel: String?
    var hostLabel: String

    static func from(instance: ModelInstance, state: InstanceRuntimeState) -> InstancePresetSummary {
        let args = instance.start ?? []

        func argValue(_ keys: [String]) -> String? {
            for key in keys {
                if let idx = args.firstIndex(of: key), idx + 1 < args.count {
                    return args[idx + 1]
                }
                for arg in args where arg.hasPrefix(key + "=") {
                    return String(arg.dropFirst(key.count + 1))
                }
            }
            return nil
        }

        func formatTokenCount(_ raw: String?) -> String? {
            guard let raw, let val = Int(raw), val > 0 else { return nil }
            if val >= 1024 && val % 1024 == 0 {
                return "\(val / 1024)K"
            }
            if val >= 1000 {
                return String(format: "%.0fK", Double(val) / 1000.0)
            }
            return "\(val)"
        }

        let ctxStr = formatTokenCount(argValue(["--ctx-size", "-c", "--max-model-len", "--context-length", "--max-context"]))
        let maxTokStr = formatTokenCount(argValue(["--max-tokens", "--max-output-tokens"]))
        let concRaw = argValue(["--max-concurrent-requests", "--parallel", "-np"])
        let concStr = concRaw.map { "\($0) 并发" }

        let cacheMax = state.cacheMaxGb > 0 ? state.cacheMaxGb : (instance.cacheMaxGb ?? 0)
        let cacheStr: String? = instance.isLlama
            ? nil
            : (cacheMax > 0 ? "\(cacheMax)GB 缓存" : nil)

        let hasSpecFlag = args.contains { arg in
            arg.contains("speculative") || arg.contains("mtp") || arg.contains("draft")
        }
        let specType = state.specType
        let specEnabled = (specType != nil && !(specType?.isEmpty ?? true)) || hasSpecFlag
        let specLabel: String? = {
            if let st = specType, !st.isEmpty {
                return "\(st) 推测"
            }
            if hasSpecFlag {
                return "推测解码"
            }
            return nil
        }()

        let logLvl = argValue(["--log-level", "--verbosity", "-v"])

        return InstancePresetSummary(
            contextLabel: ctxStr.map { "\($0) 上下文" },
            maxTokensLabel: maxTokStr.map { "最大输出 \($0)" },
            concurrencyLabel: concStr,
            cacheLabel: cacheStr,
            specLabel: specLabel,
            specEnabled: specEnabled,
            logLevel: logLvl,
            hostLabel: instance.effectiveHost
        )
    }
}

// MARK: - 模型仓库主页面 ModelsPageView

struct ModelsPageView: View {
    @ObservedObject var store: ModelManagerStore
    let onEditSettings: (ModelInstance) -> Void
    let onOpenLogs: (ModelInstance) -> Void
    let onAddDir: () -> Void
    let onAddModel: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var searchText: String = ""
    @State private var isRefreshing: Bool = false

    private var filteredInstances: [ModelInstance] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.orderedInstances }
        return store.orderedInstances.filter { inst in
            if inst.name.lowercased().contains(q) { return true }
            if inst.modelId.lowercased().contains(q) { return true }
            if inst.effectiveRunner.lowercased().contains(q) { return true }
            if "\(inst.port)".contains(q) { return true }
            if let info = store.infoForInstance(inst) {
                if info.format.lowercased().contains(q) { return true }
                if info.quant.lowercased().contains(q) { return true }
                if info.loader.lowercased().contains(q) { return true }
            }
            return false
        }
    }

    private var filteredAvailableModels: [DiscoveredModel] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.availableModels }
        return store.availableModels.filter { model in
            model.name.lowercased().contains(q)
                || model.format.lowercased().contains(q)
                || model.quant.lowercased().contains(q)
                || model.loader.lowercased().contains(q)
                || model.path.lowercased().contains(q)
        }
    }

    private var summaryCountText: String {
        let total = store.config.instances.count
        let running = store.runningCount
        if store.totalLiveTps > 0.05 {
            return "\(total) 个实例 · \(running) 运行中 · \(String(format: "%.1f", store.totalLiveTps)) tok/s"
        }
        return "\(total) 个实例 · \(running) 运行中"
    }

    var body: some View {
        let p = CookPalette(colorScheme)

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // 顶部工具栏
                toolbarSection(p: p)

                // 已配置模型实例区
                instancesSection(p: p)

                // 未配置的本地模型区
                availableModelsSection(p: p)
            }
            .padding(.horizontal, 22)
            .padding(.top, 16)
            .padding(.bottom, 28)
        }
        .background(p.bg)
    }

    // MARK: 顶部工具栏

    private func toolbarSection(p: CookPalette) -> some View {
        HStack(spacing: 12) {
            // 左侧圆角搜索框
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(p.muted)

                TextField("搜索模型名称、ID、格式或端口…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(p.text)

                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(p.muted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .frame(minWidth: 220, maxWidth: 320)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(p.panel)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(p.line, lineWidth: 1)
            )

            // 汇总计数
            HStack(spacing: 6) {
                Circle()
                    .fill(store.runningCount > 0 ? p.green : p.muted.opacity(0.45))
                    .frame(width: 6.5, height: 6.5)
                Text(summaryCountText)
                    .font(.system(size: 12, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(p.muted)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(p.panel2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(p.line.opacity(0.85), lineWidth: 0.85)
            )

            Spacer(minLength: 8)

            // 网格 / 列表双视图切换
            HStack(spacing: 2) {
                viewModeButton(
                    icon: "square.grid.2x2",
                    tooltip: "网格卡片视图",
                    selected: store.layoutMode == .cards,
                    p: p
                ) {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        store.layoutMode = .cards
                    }
                }
                viewModeButton(
                    icon: "list.bullet",
                    tooltip: "流线列表视图",
                    selected: store.layoutMode == .compact,
                    p: p
                ) {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        store.layoutMode = .compact
                    }
                }
            }
            .padding(3)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(p.panel2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(p.line, lineWidth: 1)
            )

            // 刷新
            Button {
                Task {
                    isRefreshing = true
                    await store.refreshAll()
                    isRefreshing = false
                }
            } label: {
                if isRefreshing {
                    ProgressView()
                        .controlSize(.mini)
                        .frame(width: 14, height: 14)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                }
            }
            .cookSecondaryButton()
            .disabled(isRefreshing)
            .help("立即刷新全部实例状态")

            // + 目录
            Button {
                onAddDir()
            } label: {
                Label("目录", systemImage: "folder.badge.plus")
            }
            .cookSecondaryButton()

            // + 模型（暖橙主按钮）
            Button {
                onAddModel()
            } label: {
                Label("模型", systemImage: "plus")
            }
            .cookPrimaryButton()
        }
    }

    private func viewModeButton(
        icon: String,
        tooltip: String,
        selected: Bool,
        p: CookPalette,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(selected ? p.accent : p.muted)
                .frame(width: 28, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(selected ? p.accentSoft : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(selected ? p.accentBorder : Color.clear, lineWidth: 0.8)
                )
        }
        .buttonStyle(.plain)
        .help(tooltip)
    }

    // MARK: 已配置模型实例区

    @ViewBuilder
    private func instancesSection(p: CookPalette) -> some View {
        if store.orderedInstances.isEmpty {
            VStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(p.accentSoft)
                        .frame(width: 48, height: 48)
                    Image(systemName: "cube.transparent")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(p.accent)
                }

                Text("尚未配置任何本地模型实例")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(p.text)

                Text("可在下方「未配置的本地模型」中一键配置，或点击右上角「+ 目录」「+ 模型」添加。")
                    .font(.system(size: 12))
                    .foregroundStyle(p.muted)
                    .multilineTextAlignment(.center)

                HStack(spacing: 10) {
                    Button {
                        onAddDir()
                    } label: {
                        Label("添加扫描目录", systemImage: "folder.badge.plus")
                    }
                    .cookSecondaryButton()

                    Button {
                        onAddModel()
                    } label: {
                        Label("注册单个模型", systemImage: "plus")
                    }
                    .cookPrimaryButton()
                }
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
            .padding(.horizontal, 24)
            .cookCard(cornerRadius: 12)
        } else if filteredInstances.isEmpty {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(p.muted)
                Text("未找到与「\(searchText)」匹配的模型实例。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(p.muted)
                Spacer()
                Button("清除搜索") {
                    searchText = ""
                }
                .cookSecondaryButton()
            }
            .padding(16)
            .cookCard(cornerRadius: 12)
        } else if store.layoutMode == .cards {
            let columns = [
                GridItem(.adaptive(minimum: 420, maximum: 680), spacing: 14, alignment: .top)
            ]
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(filteredInstances) { inst in
                    let st = store.states[inst.key] ?? InstanceRuntimeState()
                    let busy = store.busyKeys.contains(inst.key)
                    CookModelCard(
                        store: store,
                        instance: inst,
                        state: st,
                        info: store.infoForInstance(inst),
                        isBusy: busy,
                        onEditSettings: onEditSettings,
                        onOpenLogs: onOpenLogs
                    )
                }
            }
        } else {
            CookCompactListView(
                store: store,
                instances: filteredInstances,
                onEditSettings: onEditSettings,
                onOpenLogs: onOpenLogs
            )
        }
    }

    // MARK: 未配置的本地模型区

    private func availableModelsSection(p: CookPalette) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(p.accent)
                    .frame(width: 3, height: 15)

                Text("未配置的本地模型")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(p.text)

                CookParamPill("\(filteredAvailableModels.count)")

                Spacer()

                Button {
                    store.rescanModels()
                } label: {
                    Label("重新扫描", systemImage: "magnifyingglass")
                }
                .cookSecondaryButton()
            }

            if filteredAvailableModels.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(p.green)
                    Text(
                        searchText.isEmpty
                            ? "已扫描目录中的所有本地模型均已配置，或尚未发现新模型。"
                            : "当前搜索条件下无未配置的本地模型。"
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(p.muted)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                .cookCard(cornerRadius: 12)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(filteredAvailableModels) { model in
                        HStack(spacing: 14) {
                            CookFormatBadge(
                                runner: model.loader,
                                format: model.format,
                                size: 34
                            )

                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 6) {
                                    Text(model.name)
                                        .font(.system(size: 13.5, weight: .semibold))
                                        .foregroundStyle(p.text)
                                        .lineLimit(1)

                                    if !model.isLLM {
                                        CookParamPill("非 LLM 模型", tint: p.amber)
                                    }
                                    if let params = model.paramsB, params > 0 {
                                        CookParamPill("≈\(Int(params.rounded()))B", tint: p.violet)
                                    }
                                    if !model.quant.isEmpty {
                                        CookParamPill(model.quant, tint: p.cyan)
                                    }
                                    if !model.format.isEmpty {
                                        CookParamPill(model.format, tint: p.accent)
                                    }
                                    if !model.loader.isEmpty {
                                        CookParamPill(model.loader)
                                    }
                                }

                                Text(model.path)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(p.muted)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }

                            Spacer(minLength: 10)

                            Button {
                                store.configureModel(model)
                            } label: {
                                Label("一键配置", systemImage: "plus.circle.fill")
                            }
                            .cookPrimaryButton()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .cookCard(cornerRadius: 11)
                    }
                }
            }
        }
    }
}

// MARK: - CookLLM 4 层模型网格卡片 CookModelCard

private struct CookModelCard: View {
    @ObservedObject var store: ModelManagerStore
    let instance: ModelInstance
    let state: InstanceRuntimeState
    let info: DiscoveredModel?
    let isBusy: Bool
    let onEditSettings: (ModelInstance) -> Void
    let onOpenLogs: (ModelInstance) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var confirmClearCache: Bool = false
    @State private var confirmRemove: Bool = false

    private var isRunning: Bool {
        state.status == .loaded
    }

    private var effectiveCacheMaxGb: Int {
        state.cacheMaxGb > 0 ? state.cacheMaxGb : (instance.cacheMaxGb ?? 0)
    }

    private var memRatio: Double {
        guard state.ceilingGb > 0 else { return 0 }
        return min(1.0, max(0.0, state.memoryGb / state.ceilingGb))
    }

    var body: some View {
        let p = CookPalette(colorScheme)
        let preset = InstancePresetSummary.from(instance: instance, state: state)

        VStack(alignment: .leading, spacing: 12) {
            // 第 1 层：头部行
            headerLayer(p: p)

            // 第 2 层：元数据标签行
            metadataLayer(p: p)

            // 第 3 层：双列规格卡
            dualSpecLayer(p: p)

            // 第 4 层：预设参数与启停底栏
            presetAndFooterLayer(p: p, preset: preset)
        }
        .padding(16)
        .cookCard(
            cornerRadius: 12,
            highlighted: isRunning,
            tint: isRunning ? p.green : nil
        )
        .alert("确认清空 KV 缓存？", isPresented: $confirmClearCache) {
            Button("取消", role: .cancel) {}
            Button("清空缓存", role: .destructive) {
                Task { await store.clearCache(instance) }
            }
        } message: {
            Text("将清空「\(instance.name)」的磁盘 KV 缓存文件（\(Formatters.gb(state.cacheUsedGb)) GB），不会删除模型权重。")
        }
        .alert("确认删除实例？", isPresented: $confirmRemove) {
            Button("取消", role: .cancel) {}
            Button("删除实例", role: .destructive) {
                store.removeInstance(instance)
            }
        } message: {
            Text("将从管理列表中移除「\(instance.name)」（端口 \(instance.port)），不会删除本地模型权重文件。")
        }
    }

    // 第 1 层：格式角标 + 模型名 + LIVE 徽章 + 副标题 + 右上角更多菜单
    private func headerLayer(p: CookPalette) -> some View {
        HStack(alignment: .top, spacing: 11) {
            CookFormatBadge(
                runner: instance.effectiveRunner,
                format: info?.format,
                size: 36
            )

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(instance.name)
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(p.text)
                        .lineLimit(1)

                    if isBusy {
                        HStack(spacing: 4) {
                            ProgressView()
                                .controlSize(.mini)
                                .scaleEffect(0.75)
                            Text("处理中")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(p.muted)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(p.panel3))
                    } else if isRunning {
                        CookLiveBadge(urlText: "\(instance.baseURLString)/v1") {
                            store.copyConnectionInfo(instance)
                        }
                    } else {
                        HStack(spacing: 4) {
                            CookStatusDot(status: state.status, size: 6.5)
                            Text(state.status.label)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(state.status == .offline ? p.muted : p.amber)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(p.panel2))
                        .overlay(Capsule().strokeBorder(p.line, lineWidth: 0.75))
                    }
                }

                Text("端口 \(instance.port) · \(instance.modelId)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(p.muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 4)

            Menu {
                Button {
                    onEditSettings(instance)
                } label: {
                    Label("编辑参数预设", systemImage: "slider.horizontal.3")
                }

                Button {
                    onOpenLogs(instance)
                } label: {
                    Label("查看运行日志", systemImage: "doc.text")
                }

                Button {
                    store.copyConnectionInfo(instance)
                } label: {
                    Label("复制 API 连接信息", systemImage: "link")
                }

                Divider()

                Button {
                    Task { await store.restart(instance) }
                } label: {
                    Label("重启服务", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(!state.status.canRestart || isBusy)

                if !instance.isLlama {
                    Button {
                        confirmClearCache = true
                    } label: {
                        Label("清空磁盘 KV 缓存", systemImage: "trash")
                    }
                    .disabled(isBusy)
                }

                Divider()

                Button(role: .destructive) {
                    confirmRemove = true
                } label: {
                    Label("删除实例配置", systemImage: "minus.circle")
                }
                .disabled(!state.status.canRemove || isBusy)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(p.muted)
                    .frame(width: 26, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(p.panel2)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(p.line, lineWidth: 0.8)
                    )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 26, height: 26)
        }
    }

    // 第 2 层：紧凑元数据标签行
    private func metadataLayer(p: CookPalette) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if let params = info?.paramsB, params > 0 {
                    CookParamPill("≈\(Int(params.rounded()))B", tint: p.violet)
                }
                if let quant = info?.quant, !quant.isEmpty {
                    CookParamPill(quant, tint: p.cyan)
                }
                let formatLabel = (info?.format.isEmpty == false) ? info!.format : (instance.isLlama ? "GGUF" : "MLX")
                CookParamPill(formatLabel, tint: p.accent)

                let loaderLabel = (info?.loader.isEmpty == false) ? info!.loader : (instance.isLlama ? "llama.cpp" : "oMLX")
                CookParamPill(loaderLabel)

                if let st = state.specType, !st.isEmpty {
                    CookParamPill(st, tint: p.rose)
                }
            }
        }
    }

    // 第 3 层：双列规格卡（左框内存/规格，右框实时吞吐/缓存盘）
    private func dualSpecLayer(p: CookPalette) -> some View {
        HStack(spacing: 10) {
            // 左框：内存 / 上限（运行中）或 模型格式 / 端口（未运行）
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(isRunning || state.status == .loading ? "内存 / 上限" : "引擎 / 监听")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(p.muted)
                    Spacer()
                    if isRunning && state.ceilingGb > 0 {
                        Text(String(format: "%.0f%%", memRatio * 100))
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(memRatio > 0.85 ? p.rose : (memRatio > 0.65 ? p.amber : p.violet))
                    }
                }

                if isRunning || state.status == .loading {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(Formatters.gb(state.memoryGb))
                            .font(.system(size: 16, weight: .bold, design: .monospaced))
                            .foregroundStyle(p.text)
                        Text(state.ceilingGb > 0 ? "/ \(Formatters.gb(state.ceilingGb)) GB" : "GB")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(p.muted)
                    }

                    // 细进度条
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(p.line.opacity(0.65))
                            Capsule()
                                .fill(memRatio > 0.85 ? p.rose : (memRatio > 0.65 ? p.amber : p.violet))
                                .frame(width: max(2, geo.size.width * CGFloat(memRatio)))
                        }
                    }
                    .frame(height: 3.5)
                } else {
                    Text("\(instance.isLlama ? "llama.cpp" : "oMLX") · :\(instance.port)")
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        .foregroundStyle(p.text)
                        .lineLimit(1)

                    Text("监听 \(instance.effectiveHost)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(p.muted)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(p.panel2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(p.line.opacity(0.85), lineWidth: 0.85)
            )

            // 右框：实时吞吐（运行中）或 缓存盘（未运行）
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(isRunning ? "实时吞吐" : "缓存盘")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(p.muted)
                    Spacer()
                    if isRunning, let pct = state.cachePct {
                        Text(String(format: "KV %.0f%%", pct))
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(p.green)
                    }
                }

                if isRunning {
                    let displayTps = state.liveTps > 0.05 ? state.liveTps : state.genTps
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(displayTps > 0.05 ? String(format: "%.1f", displayTps) : "0.0")
                            .font(.system(size: 16, weight: .bold, design: .monospaced))
                            .foregroundStyle(displayTps > 0.05 ? p.accent : p.muted)
                        Text("tok/s")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(p.muted)
                    }

                    Text(throughputSubtext)
                        .font(.system(size: 10.5))
                        .foregroundStyle(p.muted)
                        .lineLimit(1)
                } else if instance.isLlama && effectiveCacheMaxGb == 0 {
                    Text("内存驻留")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(p.text)

                    Text("不使用磁盘 KV 缓存")
                        .font(.system(size: 10.5))
                        .foregroundStyle(p.muted)
                        .lineLimit(1)
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(Formatters.gb(state.cacheUsedGb))
                            .font(.system(size: 16, weight: .bold, design: .monospaced))
                            .foregroundStyle(p.text)
                        Text(effectiveCacheMaxGb > 0 ? "/ \(effectiveCacheMaxGb) GB" : "GB")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(p.muted)
                    }

                    Text("SSD KV 缓存占用")
                        .font(.system(size: 10.5))
                        .foregroundStyle(p.muted)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(p.panel2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(p.line.opacity(0.85), lineWidth: 0.85)
            )
        }
    }

    private var throughputSubtext: String {
        if state.liveCount > 0 {
            return "\(state.liveCount) 路生成 · 单路 \(String(format: "%.1f", state.liveTpsAvg))"
        }
        if state.active > 0 {
            return "预填中（\(state.active) 路活跃）"
        }
        if state.genTps > 0.05 {
            return "空闲 · 历史均速"
        }
        return "服务就绪 · 当前空闲"
    }

    // 第 4 层：启动预设胶囊链 + 启停底栏
    private func presetAndFooterLayer(p: CookPalette, preset: InstancePresetSummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("启动预设")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(p.muted)
                    Spacer()
                    Button("编辑参数") {
                        onEditSettings(instance)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(p.accent)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if let ctx = preset.contextLabel {
                            CookParamPill(ctx)
                        }
                        if let conc = preset.concurrencyLabel {
                            CookParamPill(conc)
                        }
                        if let cache = preset.cacheLabel {
                            CookParamPill(cache)
                        }
                        if let spec = preset.specLabel {
                            CookParamPill(spec, tint: p.rose)
                        } else {
                            CookParamPill("推测关闭")
                        }
                        if let maxTok = preset.maxTokensLabel {
                            CookParamPill(maxTok)
                        }
                    }
                }
            }

            Rectangle()
                .fill(p.line.opacity(0.8))
                .frame(height: 1)

            // 最底栏：左侧启停主按钮 + 右侧快捷图标按钮
            HStack(spacing: 8) {
                if isRunning || state.status == .loading {
                    Button {
                        Task { await store.unloadAndStop(instance) }
                    } label: {
                        HStack(spacing: 6) {
                            if isBusy {
                                ProgressView()
                                    .controlSize(.mini)
                                    .scaleEffect(0.75)
                            } else {
                                Image(systemName: "power")
                                    .font(.system(size: 11.5, weight: .bold))
                            }
                            Text(isBusy ? "处理中…" : "关闭服务")
                        }
                    }
                    .cookGreenButton()
                    .disabled(isBusy)
                } else {
                    Button {
                        Task { await store.startAndLoad(instance) }
                    } label: {
                        HStack(spacing: 6) {
                            if isBusy {
                                ProgressView()
                                    .controlSize(.mini)
                                    .scaleEffect(0.75)
                            } else {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 10.5, weight: .bold))
                            }
                            Text(isBusy ? "启动中…" : state.status.startButtonTitle)
                        }
                    }
                    .cookPrimaryButton()
                    .disabled(!state.status.canStart || isBusy)
                }

                Spacer()

                // 快捷图标按钮：日志、重启、复制连接
                iconActionButton(icon: "doc.text", tooltip: "查看运行日志", p: p) {
                    onOpenLogs(instance)
                }

                iconActionButton(
                    icon: "arrow.triangle.2.circlepath",
                    tooltip: "重启服务",
                    disabled: !state.status.canRestart || isBusy,
                    p: p
                ) {
                    Task { await store.restart(instance) }
                }

                iconActionButton(icon: "link", tooltip: "复制 API 连接信息", p: p) {
                    store.copyConnectionInfo(instance)
                }
            }
        }
    }

    private func iconActionButton(
        icon: String,
        tooltip: String,
        disabled: Bool = false,
        p: CookPalette,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(disabled ? p.muted.opacity(0.4) : p.text)
                .frame(width: 30, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(p.panel2)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(p.line, lineWidth: 0.9)
                )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(tooltip)
    }
}

// MARK: - 流线列表视图 CookCompactListView & CookCompactRow

private struct CookCompactListView: View {
    @ObservedObject var store: ModelManagerStore
    let instances: [ModelInstance]
    let onEditSettings: (ModelInstance) -> Void
    let onOpenLogs: (ModelInstance) -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let p = CookPalette(colorScheme)

        VStack(spacing: 0) {
            // 表头
            HStack(spacing: 12) {
                Text("状态")
                    .frame(width: 92, alignment: .leading)
                Text("模型与规格")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("实时吞吐")
                    .frame(width: 102, alignment: .trailing)
                Text("内存占用")
                    .frame(width: 112, alignment: .trailing)
                Text("缓存盘")
                    .frame(width: 92, alignment: .trailing)
                Text("活跃/排队")
                    .frame(width: 72, alignment: .trailing)
                Text("操作")
                    .frame(width: 158, alignment: .trailing)
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(p.muted)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(p.panel2)

            Rectangle()
                .fill(p.line)
                .frame(height: 1)

            ForEach(instances) { inst in
                let st = store.states[inst.key] ?? InstanceRuntimeState()
                let busy = store.busyKeys.contains(inst.key)
                CookCompactRow(
                    store: store,
                    instance: inst,
                    state: st,
                    info: store.infoForInstance(inst),
                    isBusy: busy,
                    onEditSettings: onEditSettings,
                    onOpenLogs: onOpenLogs
                )

                if inst.id != instances.last?.id {
                    Rectangle()
                        .fill(p.line.opacity(0.65))
                        .frame(height: 1)
                        .padding(.horizontal, 14)
                }
            }
        }
        .cookCard(cornerRadius: 12)
    }
}

private struct CookCompactRow: View {
    @ObservedObject var store: ModelManagerStore
    let instance: ModelInstance
    let state: InstanceRuntimeState
    let info: DiscoveredModel?
    let isBusy: Bool
    let onEditSettings: (ModelInstance) -> Void
    let onOpenLogs: (ModelInstance) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isExpanded: Bool = false
    @State private var isHovered: Bool = false
    @State private var confirmClearCache: Bool = false
    @State private var confirmRemove: Bool = false

    private var effectiveCacheMaxGb: Int {
        state.cacheMaxGb > 0 ? state.cacheMaxGb : (instance.cacheMaxGb ?? 0)
    }

    var body: some View {
        let p = CookPalette(colorScheme)

        VStack(spacing: 0) {
            HStack(spacing: 12) {
                // 状态列
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(p.muted)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 10)

                    if isBusy {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.7)
                    } else {
                        CookStatusDot(status: state.status, size: 6.5)
                    }

                    Text(isBusy ? "处理中" : state.status.label)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(state.status == .loaded ? p.green : p.muted)
                        .lineLimit(1)
                }
                .frame(width: 92, alignment: .leading)

                // 模型与规格
                HStack(spacing: 9) {
                    CookFormatBadge(
                        runner: instance.effectiveRunner,
                        format: info?.format,
                        size: 28
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(instance.name)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(p.text)
                                .lineLimit(1)
                            Text(":\(instance.port)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(p.muted)
                        }
                        HStack(spacing: 5) {
                            if let params = info?.paramsB, params > 0 {
                                CookParamPill("≈\(Int(params.rounded()))B", tint: p.violet)
                            }
                            if let q = info?.quant, !q.isEmpty {
                                CookParamPill(q, tint: p.cyan)
                            }
                            if let st = state.specType, !st.isEmpty {
                                CookParamPill(st, tint: p.rose)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // 实时吞吐
                VStack(alignment: .trailing, spacing: 1) {
                    Text("\(String(format: "%.1f", state.liveTps)) tok/s")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(state.liveTps > 0.05 ? p.accent : p.text)
                    if state.liveCount > 0 {
                        Text("\(state.liveCount)路 · 均 \(String(format: "%.1f", state.liveTpsAvg))")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(p.muted)
                    } else if state.status == .loaded && state.genTps > 0 {
                        Text("均 \(String(format: "%.1f", state.genTps))")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(p.muted)
                    }
                }
                .frame(width: 102, alignment: .trailing)

                // 内存
                Text(
                    state.ceilingGb > 0
                        ? "\(Formatters.gb(state.memoryGb)) / \(Formatters.gb(state.ceilingGb))G"
                        : "\(Formatters.gb(state.memoryGb))G"
                )
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(p.text)
                .frame(width: 112, alignment: .trailing)

                // 缓存
                Text(
                    effectiveCacheMaxGb > 0
                        ? "\(Formatters.gb(state.cacheUsedGb)) / \(effectiveCacheMaxGb)G"
                        : (instance.isLlama ? "—" : "\(Formatters.gb(state.cacheUsedGb))G")
                )
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(instance.isLlama ? p.muted : p.text)
                .frame(width: 92, alignment: .trailing)

                // 活跃 / 排队
                Text("\(state.active) / \(state.waiting)")
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(state.active > 0 ? p.green : (state.waiting > 0 ? p.amber : p.muted))
                    .frame(width: 72, alignment: .trailing)

                // 快捷操作
                HStack(spacing: 6) {
                    if state.status == .loaded || state.status == .loading {
                        Button("关闭") {
                            Task { await store.unloadAndStop(instance) }
                        }
                        .cookGreenButton()
                        .disabled(isBusy)
                    } else {
                        Button("启动") {
                            Task { await store.startAndLoad(instance) }
                        }
                        .cookPrimaryButton()
                        .disabled(!state.status.canStart || isBusy)
                    }

                    Button {
                        onEditSettings(instance)
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .cookSecondaryButton()
                    .help("编辑参数")

                    Button {
                        onOpenLogs(instance)
                    } label: {
                        Image(systemName: "doc.text")
                    }
                    .cookSecondaryButton()
                    .help("查看日志")
                }
                .frame(width: 158, alignment: .trailing)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(isHovered ? p.panel2.opacity(0.85) : Color.clear)
            .contentShape(Rectangle())
            .onHover { hovering in
                withAnimation(.easeOut(duration: 0.12)) {
                    isHovered = hovering
                }
            }
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isExpanded.toggle()
                }
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 12) {
                    Rectangle()
                        .fill(p.line.opacity(0.75))
                        .frame(height: 1)

                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 16) {
                                detailPair("预填速度", state.prefillTps > 0 ? "\(String(format: "%.0f", state.prefillTps)) tok/s" : "—", p: p)
                                detailPair("解码均速", state.genTps > 0 ? "\(String(format: "%.1f", state.genTps)) tok/s" : "—", p: p)
                                detailPair("KV 命中率", state.cachePct.map { String(format: "%.1f%%", $0) } ?? "—", p: p)
                                if let acc = state.mtpAccept {
                                    detailPair("MTP 接受率", String(format: "%.1f%%", acc), p: p)
                                }
                            }

                            HStack(spacing: 16) {
                                detailPair("API 地址", "\(instance.baseURLString)/v1", p: p)
                                detailPair("Model ID", instance.modelId, p: p)
                                detailPair("会话输出", Formatters.tok(state.sessOutput), p: p)
                                detailPair("已运行", state.uptimeMs > 0 ? Formatters.duration(state.uptimeMs) : "—", p: p)
                            }
                        }

                        Spacer()

                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("吞吐走势")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(p.muted)
                                CookSparkChart(points: state.tpsHistory, color: p.accent, height: 38)
                            }
                            .padding(8)
                            .frame(width: 148)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(p.panel))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.line, lineWidth: 0.8))

                            VStack(alignment: .leading, spacing: 4) {
                                Text("内存走势")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(p.muted)
                                CookSparkChart(points: state.memHistory, color: p.violet, height: 38)
                            }
                            .padding(8)
                            .frame(width: 148)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(p.panel))
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(p.line, lineWidth: 0.8))
                        }
                    }

                    HStack(spacing: 8) {
                        Button {
                            Task { await store.restart(instance) }
                        } label: {
                            Label("重启", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .cookSecondaryButton()
                        .disabled(!state.status.canRestart || isBusy)

                        Button {
                            store.copyConnectionInfo(instance)
                        } label: {
                            Label("复制连接", systemImage: "link")
                        }
                        .cookSecondaryButton()

                        if !instance.isLlama {
                            Button {
                                confirmClearCache = true
                            } label: {
                                Label("清缓存", systemImage: "trash")
                            }
                            .cookSecondaryButton()
                            .disabled(isBusy)
                        }

                        Spacer()

                        Button {
                            confirmRemove = true
                        } label: {
                            Label("删除实例", systemImage: "minus.circle")
                        }
                        .cookSecondaryButton()
                        .disabled(!state.status.canRemove || isBusy)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
                .padding(.top, 2)
                .background(p.panel2.opacity(0.65))
            }
        }
        .alert("确认清空 KV 缓存？", isPresented: $confirmClearCache) {
            Button("取消", role: .cancel) {}
            Button("清空缓存", role: .destructive) {
                Task { await store.clearCache(instance) }
            }
        } message: {
            Text("将清空「\(instance.name)」的磁盘 KV 缓存文件，不会删除模型权重。")
        }
        .alert("确认删除实例？", isPresented: $confirmRemove) {
            Button("取消", role: .cancel) {}
            Button("删除实例", role: .destructive) {
                store.removeInstance(instance)
            }
        } message: {
            Text("将从管理列表中移除「\(instance.name)」（端口 \(instance.port)），不会删除本地模型权重文件。")
        }
    }

    private func detailPair(_ label: String, _ value: String, p: CookPalette) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(p.muted)
            Text(value)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(p.text)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}

// MARK: - 运行预设与参数总览页 ProfilesPageView

struct ProfilesPageView: View {
    @ObservedObject var store: ModelManagerStore
    let onEditSettings: (ModelInstance) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var filterText: String = ""

    private var omlxInstances: [ModelInstance] {
        filtered(store.orderedInstances.filter { !$0.isLlama })
    }

    private var llamaInstances: [ModelInstance] {
        filtered(store.orderedInstances.filter { $0.isLlama })
    }

    private func filtered(_ list: [ModelInstance]) -> [ModelInstance] {
        let q = filterText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return list }
        return list.filter {
            $0.name.lowercased().contains(q)
                || $0.modelId.lowercased().contains(q)
                || "\($0.port)".contains(q)
        }
    }

    var body: some View {
        let p = CookPalette(colorScheme)

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // 顶部搜索与统计栏
                HStack(spacing: 12) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12.5))
                            .foregroundStyle(p.muted)
                        TextField("按名称、模型 ID 或端口筛选预设…", text: $filterText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .foregroundStyle(p.text)
                        if !filterText.isEmpty {
                            Button {
                                filterText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 12))
                                    .foregroundStyle(p.muted)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .frame(minWidth: 220, maxWidth: 320)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(p.panel))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(p.line, lineWidth: 1))

                    CookParamPill("oMLX · \(omlxInstances.count)", tint: p.accent)
                    CookParamPill("llama.cpp · \(llamaInstances.count)", tint: p.cyan)

                    Spacer()

                    Text("点击「编辑预设」可调整端口、上下文、缓存上限与 CLI 启动参数")
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.muted)
                }

                if store.orderedInstances.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 24, weight: .medium))
                            .foregroundStyle(p.muted)
                        Text("暂无运行预设")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(p.text)
                        Text("请先在「模型仓库」中配置本地模型实例。")
                            .font(.system(size: 12))
                            .foregroundStyle(p.muted)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 44)
                    .cookCard(cornerRadius: 12)
                } else {
                    if !omlxInstances.isEmpty {
                        profileGroupSection(
                            title: "oMLX 推理引擎",
                            subtitle: "Apple Silicon MLX 原生加速 · 支持 SSD Paged KV 缓存与 MTP 推测解码",
                            accentColor: p.accent,
                            instances: omlxInstances,
                            p: p
                        )
                    }

                    if !llamaInstances.isEmpty {
                        profileGroupSection(
                            title: "llama.cpp 推理引擎",
                            subtitle: "GGUF 通用量化运行时 · 兼容多架构本地模型",
                            accentColor: p.cyan,
                            instances: llamaInstances,
                            p: p
                        )
                    }

                    if omlxInstances.isEmpty && llamaInstances.isEmpty {
                        HStack {
                            Text("未找到与「\(filterText)」匹配的运行预设。")
                                .font(.system(size: 12.5))
                                .foregroundStyle(p.muted)
                            Spacer()
                            Button("重置筛选") { filterText = "" }
                                .cookSecondaryButton()
                        }
                        .padding(16)
                        .cookCard(cornerRadius: 12)
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 16)
            .padding(.bottom, 28)
        }
        .background(p.bg)
    }

    private func profileGroupSection(
        title: String,
        subtitle: String,
        accentColor: Color,
        instances: [ModelInstance],
        p: CookPalette
    ) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(accentColor)
                    .frame(width: 3, height: 18)

                Text(title)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(p.text)

                CookParamPill("\(instances.count) 个预设", tint: accentColor)

                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.muted)
                    .lineLimit(1)

                Spacer()
            }

            LazyVStack(spacing: 10) {
                ForEach(instances) { inst in
                    profileRowCard(instance: inst, p: p)
                }
            }
        }
    }

    private func profileRowCard(instance: ModelInstance, p: CookPalette) -> some View {
        let state = store.states[instance.key] ?? InstanceRuntimeState()
        let isBusy = store.busyKeys.contains(instance.key)
        let info = store.infoForInstance(instance)
        let preset = InstancePresetSummary.from(instance: instance, state: state)
        let isRunning = state.status == .loaded

        return HStack(spacing: 14) {
            // 左侧：格式角标 + 名称 + 地址
            CookFormatBadge(
                runner: instance.effectiveRunner,
                format: info?.format,
                size: 34
            )

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(instance.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(p.text)
                        .lineLimit(1)

                    CookStatusDot(status: state.status, size: 6.5)

                    Text("\(instance.effectiveHost):\(instance.port)")
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(p.muted)
                }

                // 完整参数胶囊链
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        CookParamPill("端口 :\(instance.port)", tint: p.accent)
                        if let ctx = preset.contextLabel {
                            CookParamPill(ctx, tint: p.violet)
                        }
                        if let maxTok = preset.maxTokensLabel {
                            CookParamPill(maxTok, tint: p.cyan)
                        }
                        if let conc = preset.concurrencyLabel {
                            CookParamPill(conc)
                        }
                        if let cache = preset.cacheLabel {
                            CookParamPill(cache, tint: p.green)
                        }
                        if let spec = preset.specLabel {
                            CookParamPill(spec, tint: p.rose)
                        } else {
                            CookParamPill("推测解码关闭")
                        }
                        if let lvl = preset.logLevel {
                            CookParamPill("日志 \(lvl)")
                        }
                        CookParamPill("监听 \(preset.hostLabel)")
                    }
                }
            }

            Spacer(minLength: 8)

            // 右侧操作组
            HStack(spacing: 8) {
                Button {
                    onEditSettings(instance)
                } label: {
                    Label("编辑预设", systemImage: "slider.horizontal.3")
                }
                .cookSecondaryButton()

                if isRunning || state.status == .loading {
                    Button {
                        Task { await store.unloadAndStop(instance) }
                    } label: {
                        Label(isBusy ? "处理中" : "停止", systemImage: "power")
                    }
                    .cookGreenButton()
                    .disabled(isBusy)
                } else {
                    Button {
                        Task { await store.startAndLoad(instance) }
                    } label: {
                        Label(isBusy ? "启动中" : "启动", systemImage: "play.fill")
                    }
                    .cookPrimaryButton()
                    .disabled(!state.status.canStart || isBusy)
                }

                Button {
                    store.copyConnectionInfo(instance)
                } label: {
                    Image(systemName: "link")
                }
                .cookSecondaryButton()
                .help("复制 API 连接信息")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .cookCard(
            cornerRadius: 11,
            highlighted: isRunning,
            tint: isRunning ? p.green : nil
        )
    }
}
