import SwiftUI
import AppKit

// MARK: - 工作区导航与底部控制台枚举

enum WorkspaceTab: String, CaseIterable, Identifiable {
    case models = "models"
    case profiles = "profiles"
    case logs = "logs"
    case settings = "settings"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .models: return "模型仓库"
        case .profiles: return "运行预设"
        case .logs: return "监控日志"
        case .settings: return "设置"
        }
    }

    var icon: String {
        switch self {
        case .models: return "square.stack.3d.up.fill"
        case .profiles: return "slider.horizontal.3"
        case .logs: return "waveform.path.ecg"
        case .settings: return "gearshape.fill"
        }
    }
}

enum LogDockTab: String, CaseIterable, Identifiable {
    case logs = "运行日志"
    case analytics = "性能分析"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .logs: return "terminal"
        case .analytics: return "chart.xyaxis.line"
        }
    }
}

// MARK: - CookLLM 三段式桌面工作台主视图

struct DashboardView: View {
    @ObservedObject var store: ModelManagerStore
    @Environment(\.colorScheme) private var colorScheme

    @State private var activeTab: WorkspaceTab = .models
    @State private var sidebarCollapsed: Bool = false
    @State private var selectedInstanceKey: String? = nil
    @State private var logDockExpanded: Bool = false
    @State private var logDockTab: LogDockTab = .logs

    @State private var settingsTarget: ModelInstance? = nil
    @State private var addPathMode: AddPathMode? = nil

    private var activeInstance: ModelInstance? {
        if let key = selectedInstanceKey,
           let matched = store.config.instances.first(where: { $0.key == key }) {
            return matched
        }
        return store.orderedInstances.first
    }

    private var activeRuntimeState: InstanceRuntimeState {
        guard let inst = activeInstance else { return InstanceRuntimeState() }
        return store.states[inst.key] ?? InstanceRuntimeState()
    }

    var body: some View {
        let p = CookPalette(colorScheme)

        HStack(spacing: 0) {
            sidebarView(p)

            Rectangle()
                .fill(p.line)
                .frame(width: 1)
                .ignoresSafeArea(.container, edges: .top)

            rightWorkspace(p)
        }
        .background(p.bg)
        .onAppear {
            syncSelectedInstanceIfNeeded()
        }
        .onChange(of: store.config.instances.map(\.key)) { _ in
            syncSelectedInstanceIfNeeded()
        }
        .onChange(of: store.runningCount) { _ in
            if selectedInstanceKey == nil {
                syncSelectedInstanceIfNeeded()
            }
        }
        .sheet(item: $settingsTarget) { inst in
            SettingsEditorSheet(store: store, instance: inst)
        }
        .sheet(item: $addPathMode) { mode in
            AddPathSheet(store: store, mode: mode)
        }
    }

    private func syncSelectedInstanceIfNeeded() {
        let instances = store.orderedInstances
        if let current = selectedInstanceKey,
           instances.contains(where: { $0.key == current }) {
            return
        }
        selectedInstanceKey = instances.first?.key
    }

    // MARK: - 左侧可折叠导航栏

    private func sidebarView(_ p: CookPalette) -> some View {
        VStack(spacing: 0) {
            // 顶部品牌区（为窗口交通灯预留安全顶部间距）
            sidebarHeader(p)
                .padding(.top, 34)
                .padding(.horizontal, sidebarCollapsed ? 10 : 14)
                .padding(.bottom, 16)

            // 中部工作区导航
            VStack(alignment: .leading, spacing: 4) {
                if !sidebarCollapsed {
                    Text("工作区")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(p.muted)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 4)
                }

                ForEach(WorkspaceTab.allCases) { tab in
                    SidebarNavItem(
                        tab: tab,
                        isSelected: activeTab == tab,
                        isCollapsed: sidebarCollapsed,
                        runningCount: tab == .models ? store.runningCount : 0,
                        hasLiveThroughput: tab == .logs && store.totalLiveTps > 0.1,
                        action: {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                activeTab = tab
                            }
                        }
                    )
                }
            }
            .padding(.horizontal, sidebarCollapsed ? 8 : 10)

            Spacer(minLength: 12)

            // 左下角硬件性能监控小卡
            miniStatusBar(p)
                .padding(.horizontal, sidebarCollapsed ? 8 : 10)
                .padding(.bottom, 10)

            Rectangle()
                .fill(p.line)
                .frame(height: 1)

            // 底部版本与明暗主题一键切换
            sidebarFooter(p)
                .padding(.horizontal, sidebarCollapsed ? 8 : 12)
                .padding(.vertical, 10)
        }
        .frame(width: sidebarCollapsed ? 64 : 240)
        .frame(maxHeight: .infinity)
        .background(p.sidebar)
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: sidebarCollapsed)
    }

    @ViewBuilder
    private func sidebarHeader(_ p: CookPalette) -> some View {
        if sidebarCollapsed {
            VStack(spacing: 10) {
                brandIcon(p, size: 30)

                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        sidebarCollapsed = false
                    }
                } label: {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(p.muted)
                        .frame(width: 30, height: 26)
                        .background {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(p.panel2)
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(p.line, lineWidth: 0.85)
                        }
                }
                .buttonStyle(.plain)
                .help("展开侧边栏")
            }
        } else {
            HStack(spacing: 10) {
                brandIcon(p, size: 30)

                VStack(alignment: .leading, spacing: 1) {
                    Text("LocalModel")
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(p.text)
                        .lineLimit(1)
                    Text("本地模型工作台")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(p.muted)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        sidebarCollapsed = true
                    }
                } label: {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(p.muted)
                        .frame(width: 28, height: 28)
                        .background {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(p.panel2)
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(p.line, lineWidth: 0.85)
                        }
                }
                .buttonStyle(.plain)
                .help("折叠侧边栏")
            }
        }
    }

    private func brandIcon(_ p: CookPalette, size: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [p.accent, p.amber],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .shadow(color: p.accent.opacity(0.28), radius: 5, x: 0, y: 2)

            Image(systemName: "cpu.fill")
                .font(.system(size: size * 0.46, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }

    @ViewBuilder
    private func miniStatusBar(_ p: CookPalette) -> some View {
        let sys = store.sysInfo
        let cap = sys.metalCapGb
        let ratio = cap > 0 ? min(max(sys.wiredGb / cap, 0), 1) : 0
        let pct = Int((ratio * 100).rounded())
        let statusColor: Color = ratio >= 0.85 ? p.rose : (ratio >= 0.70 ? p.amber : p.green)

        if sidebarCollapsed {
            VStack(spacing: 4) {
                Image(systemName: "memorychip")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(p.amber)
                Text(cap > 0 ? "\(pct)%" : "—")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(statusColor)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .cookCard(cornerRadius: 10)
            .help("统一内存：\(Formatters.gb(sys.wiredGb)) / \(Formatters.gb(cap)) GB · 可用 \(Formatters.gb(sys.headroomGb)) GB · Swap \(Formatters.gb(sys.swapUsedGb)) GB")
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "memorychip")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(p.amber)
                    Text("统一内存监测")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(p.muted)
                    Spacer(minLength: 4)
                    if cap > 0 {
                        Text("\(pct)%")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundStyle(statusColor)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background {
                                Capsule().fill(statusColor.opacity(p.isDark ? 0.16 : 0.12))
                            }
                    }
                }

                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 2) {
                            Text(cap > 0 ? Formatters.gb(sys.wiredGb) : "—")
                                .font(.system(size: 16.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(p.text)
                            Text("/ \(Formatters.gb(cap))G")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(p.muted)
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                        HStack(spacing: 4) {
                            Text("余量 \(Formatters.gb(sys.headroomGb))G")
                                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(statusColor)
                            Text("·")
                                .font(.system(size: 9))
                                .foregroundStyle(p.line)
                            Text("Swap \(Formatters.gb(sys.swapUsedGb))G")
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(sys.swapUsedGb > 4 ? p.amber : p.muted)
                        }
                        .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    CookSparkChart(
                        points: store.sysMemHistory,
                        color: p.amber,
                        height: 38,
                        showGrid: true
                    )
                    .frame(width: 74)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 3)
                    .background {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(p.panel2)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(p.line.opacity(0.75), lineWidth: 0.6)
                    }
                }
            }
            .padding(10)
            .cookCard(cornerRadius: 11)
        }
    }

    @ViewBuilder
    private func sidebarFooter(_ p: CookPalette) -> some View {
        if sidebarCollapsed {
            Button {
                cycleThemeMode()
            } label: {
                Image(systemName: themeIconName)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(p.muted)
                    .frame(width: 32, height: 28)
                    .background {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(p.panel2)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(p.line, lineWidth: 0.85)
                    }
            }
            .buttonStyle(.plain)
            .help("切换外观主题（当前：\(store.themeMode.title)）")
        } else {
            HStack(spacing: 8) {
                Text("v1.0")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(p.muted)

                Spacer()

                Button {
                    cycleThemeMode()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: themeIconName)
                            .font(.system(size: 11, weight: .semibold))
                        Text(themeShortTitle)
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(p.text)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(p.panel2)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(p.line, lineWidth: 0.85)
                    }
                }
                .buttonStyle(.plain)
                .help("一键切换浅色 / 深色 / 跟随系统")
            }
        }
    }

    private var themeIconName: String {
        switch store.themeMode {
        case .auto: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        }
    }

    private var themeShortTitle: String {
        switch store.themeMode {
        case .auto: return "跟随"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    private func cycleThemeMode() {
        switch store.themeMode {
        case .auto: store.themeMode = .light
        case .light: store.themeMode = .dark
        case .dark: store.themeMode = .auto
        }
    }

    // MARK: - 右侧纵向工作区

    private func rightWorkspace(_ p: CookPalette) -> some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                topbarView(p)

                Rectangle()
                    .fill(p.line)
                    .frame(height: 1)

                mainContentView
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if activeTab != .logs {
                    logDockView(p)
                }
            }

            if let notice = store.notice, !notice.isEmpty {
                noticeToast(notice, palette: p)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .padding(.bottom, activeTab == .logs ? 18 : (logDockExpanded ? 290 : 48))
            }
        }
        .animation(.spring(response: 0.30, dampingFraction: 0.85), value: store.notice)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 顶栏（56pt 融合 Liquid Glass 毛玻璃底）

    private func topbarView(_ p: CookPalette) -> some View {
        HStack(spacing: 14) {
            HStack(spacing: 10) {
                Text(activeTab.title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(p.text)
                    .lineLimit(1)

                topbarStatusPill(p)
            }

            Spacer(minLength: 12)

            launcherCapsule(p)
        }
        .padding(.horizontal, 20)
        .frame(height: 56)
        .background {
            ZStack {
                Rectangle()
                    .fill(.ultraThinMaterial)
                Rectangle()
                    .fill(p.panel.opacity(p.isDark ? 0.52 : 0.64))
            }
            .ignoresSafeArea(.container, edges: .top)
        }
    }

    @ViewBuilder
    private func topbarStatusPill(_ p: CookPalette) -> some View {
        if activeTab == .settings {
            CookParamPill("目录 · 环境 · 外观")
        } else {
            let isRunning = store.runningCount > 0
            let statusText: String = {
                if store.totalLiveTps > 0.05 {
                    return "\(store.runningCount) 运行中 · \(String(format: "%.1f", store.totalLiveTps)) tok/s"
                }
                return "\(store.runningCount)/\(store.config.instances.count) 运行中"
            }()

            HStack(spacing: 6) {
                Circle()
                    .fill(isRunning ? p.green : p.muted.opacity(0.45))
                    .frame(width: 6.5, height: 6.5)
                    .shadow(color: isRunning ? p.green.opacity(0.6) : .clear, radius: 3)
                Text(statusText)
                    .font(.system(size: 11, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(isRunning ? p.green : p.muted)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background {
                Capsule().fill(isRunning ? p.greenSoft : p.panel2)
            }
            .overlay {
                Capsule().strokeBorder(isRunning ? p.greenBorder : p.line, lineWidth: 0.85)
            }
        }
    }

    // MARK: - 一体化启动胶囊（LauncherCapsule）

    private func launcherCapsule(_ p: CookPalette) -> some View {
        let inst = activeInstance
        let state = activeRuntimeState
        let isBusy = inst.map { store.busyKeys.contains($0.key) } ?? false

        return HStack(spacing: 0) {
            // 左半部分：模型选择下拉菜单
            Menu {
                if store.orderedInstances.isEmpty {
                    Text("尚未配置任何模型实例")
                } else {
                    ForEach(store.orderedInstances) { item in
                        let itemState = store.states[item.key] ?? InstanceRuntimeState()
                        Button {
                            selectedInstanceKey = item.key
                        } label: {
                            HStack {
                                Text("\(itemState.status == .loaded ? "● " : "○ ")\(item.name)  :\(item.port)")
                                if item.key == inst?.key {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 7) {
                    if let inst {
                        CookStatusDot(status: state.status, size: 7)

                        Text(inst.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(p.text)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: 190, alignment: .leading)

                        if state.status == .loaded && state.liveTps > 0.1 {
                            Text(String(format: "%.1f tok/s", state.liveTps))
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(p.accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background {
                                    Capsule().fill(p.accentSoft)
                                }
                        }
                    } else {
                        Image(systemName: "cube.box")
                            .font(.system(size: 11.5))
                            .foregroundStyle(p.muted)
                        Text("暂无模型实例")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(p.muted)
                    }

                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(p.muted)
                }
                .padding(.leading, 10)
                .padding(.trailing, 10)
                .frame(height: 34)
                .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()

            Rectangle()
                .fill(p.line)
                .frame(width: 1, height: 20)

            // 右半部分：一键启停主按钮
            launcherActionButton(inst: inst, state: state, isBusy: isBusy, palette: p)
                .padding(.horizontal, 5)
        }
        .frame(height: 36)
        .cookGlassSurface(cornerRadius: 11)
    }

    @ViewBuilder
    private func launcherActionButton(
        inst: ModelInstance?,
        state: InstanceRuntimeState,
        isBusy: Bool,
        palette p: CookPalette
    ) -> some View {
        if let inst {
            if isBusy || state.status == .loading {
                HStack(spacing: 5) {
                    ProgressView()
                        .controlSize(.small)
                    Text("处理中")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(p.muted)
                }
                .padding(.horizontal, 10)
                .frame(height: 26)
            } else if state.status == .loaded {
                Button {
                    Task { await store.unloadAndStop(inst) }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "power")
                            .font(.system(size: 10.5, weight: .bold))
                        Text("停止")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .padding(.horizontal, 2)
                }
                .cookGreenButton()
                .help("卸载并停止 \(inst.name)")
            } else if state.status.canStart {
                Button {
                    Task { await store.startAndLoad(inst) }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 9.5, weight: .bold))
                        Text("启动")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .padding(.horizontal, 2)
                }
                .cookPrimaryButton()
                .help("启动并加载 \(inst.name)")
            } else {
                CookParamPill("端口占用", tint: p.amber)
                    .padding(.horizontal, 4)
            }
        } else {
            Button {
                addPathMode = .singleModel
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .bold))
                    Text("添加")
                        .font(.system(size: 11.5, weight: .semibold))
                }
            }
            .cookSecondaryButton()
        }
    }

    // MARK: - 主内容区

    @ViewBuilder
    private var mainContentView: some View {
        switch activeTab {
        case .models:
            ModelsPageView(
                store: store,
                onEditSettings: { inst in
                    settingsTarget = inst
                },
                onOpenLogs: { inst in
                    selectedInstanceKey = inst.key
                    withAnimation(.easeInOut(duration: 0.16)) {
                        activeTab = .logs
                    }
                },
                onAddDir: {
                    addPathMode = .directory
                },
                onAddModel: {
                    addPathMode = .singleModel
                }
            )

        case .profiles:
            ProfilesPageView(
                store: store,
                onEditSettings: { inst in
                    settingsTarget = inst
                }
            )

        case .logs:
            LogsAndAnalyticsPageView(store: store, selectedKey: $selectedInstanceKey)

        case .settings:
            SettingsPageView(
                store: store,
                onAddDir: {
                    addPathMode = .directory
                },
                onAddModel: {
                    addPathMode = .singleModel
                }
            )
        }
    }

    // MARK: - 底部常驻可展开控制台（LogDock）

    private func logDockView(_ p: CookPalette) -> some View {
        let inst = activeInstance
        let state = activeRuntimeState

        return VStack(spacing: 0) {
            Rectangle()
                .fill(p.line)
                .frame(height: 1)

            // 34pt 常驻状态条
            HStack(spacing: 10) {
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        logDockExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 8) {
                        CookStatusDot(status: state.status, size: 6.5)

                        if let inst {
                            Text(inst.name)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(p.text)
                                .lineLimit(1)

                            CookParamPill(
                                inst.isLlama ? "llama.cpp" : "oMLX",
                                tint: inst.isLlama ? p.cyan : p.accent
                            )

                            if state.status == .loaded {
                                if state.liveTps > 0.1 {
                                    Text(String(format: "%.1f tok/s", state.liveTps))
                                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                                        .foregroundStyle(p.accent)
                                } else if state.genTps > 0.1 {
                                    Text(String(format: "均速 %.1f tok/s", state.genTps))
                                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                                        .foregroundStyle(p.muted)
                                } else {
                                    Text("空闲待命 · :\(inst.port)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(p.muted)
                                }
                            } else {
                                Text(state.status.label)
                                    .font(.system(size: 11))
                                    .foregroundStyle(p.muted)
                            }
                        } else {
                            Text("控制台就绪 · 暂无模型实例")
                                .font(.system(size: 11.5))
                                .foregroundStyle(p.muted)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer(minLength: 8)

                // 右侧「运行日志」「性能分析」快捷展开按钮
                HStack(spacing: 6) {
                    ForEach(LogDockTab.allCases) { tab in
                        let isActive = logDockExpanded && logDockTab == tab
                        Button {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                if logDockExpanded && logDockTab == tab {
                                    logDockExpanded = false
                                } else {
                                    logDockTab = tab
                                    logDockExpanded = true
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: tab.icon)
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text(tab.rawValue)
                                    .font(.system(size: 11, weight: isActive ? .semibold : .medium))
                            }
                            .foregroundStyle(isActive ? p.accent : p.muted)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(isActive ? p.accentSoft : Color.clear)
                            }
                            .overlay {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(isActive ? p.accentBorder : Color.clear, lineWidth: 0.8)
                            }
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                            logDockExpanded.toggle()
                        }
                    } label: {
                        Image(systemName: logDockExpanded ? "chevron.down" : "chevron.up")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(p.muted)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(logDockExpanded ? "收起控制台" : "展开控制台")
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 34)
            .background(p.panel)

            if logDockExpanded {
                Rectangle()
                    .fill(p.line)
                    .frame(height: 1)

                LogDockContentView(
                    store: store,
                    selectedKey: $selectedInstanceKey,
                    tab: $logDockTab
                )
                .frame(height: 240)
                .background(p.sidebar)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    // MARK: - 底部悬浮 Notice Toast

    private func noticeToast(_ message: String, palette p: CookPalette) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(p.accent)

            Text(message)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(p.text)
                .lineLimit(2)

            Button {
                store.notice = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(p.muted)
                    .padding(4)
            }
            .buttonStyle(.plain)
            .help("关闭提示")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .cookGlassSurface(cornerRadius: 18)
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(p.accentBorder, lineWidth: 0.9)
        }
        .shadow(color: Color.black.opacity(p.isDark ? 0.35 : 0.10), radius: 14, x: 0, y: 6)
        .padding(.horizontal, 24)
    }
}

// MARK: - 侧边栏导航项

private struct SidebarNavItem: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    let tab: WorkspaceTab
    let isSelected: Bool
    let isCollapsed: Bool
    let runningCount: Int
    let hasLiveThroughput: Bool
    let action: () -> Void

    var body: some View {
        let p = CookPalette(colorScheme)
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)

        Button(action: action) {
            HStack(spacing: 10) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: tab.icon)
                        .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? p.accent : p.muted)
                        .frame(width: 20, height: 20)

                    if isCollapsed && runningCount > 0 {
                        Circle()
                            .fill(p.green)
                            .frame(width: 6.5, height: 6.5)
                            .offset(x: 4, y: -2)
                    }
                }

                if !isCollapsed {
                    Text(tab.title)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? p.accent : p.text)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if runningCount > 0 {
                        Text("\(runningCount)")
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(p.green)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 1.5)
                            .background {
                                Capsule().fill(p.greenSoft)
                            }
                            .overlay {
                                Capsule().strokeBorder(p.greenBorder, lineWidth: 0.75)
                            }
                    } else if hasLiveThroughput {
                        Circle()
                            .fill(p.green)
                            .frame(width: 6, height: 6)
                            .shadow(color: p.green.opacity(0.6), radius: 3)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: isCollapsed ? .center : .leading)
            .padding(.horizontal, isCollapsed ? 0 : 10)
            .padding(.vertical, 8)
            .background {
                if isSelected {
                    shape.fill(
                        LinearGradient(
                            colors: [p.accentSoft, p.accentSoft.opacity(0.55)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                } else if isHovered {
                    shape.fill(p.panel2)
                }
            }
            .overlay {
                if isSelected {
                    shape.strokeBorder(p.accentBorder, lineWidth: 1)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(isCollapsed ? tab.title : "")
    }
}
