import SwiftUI
import AppKit

/// 顶部菜单栏 CookLLM 风格弹出面板（宽度 360pt）
struct MenuBarView: View {
    @ObservedObject var store: ModelManagerStore
    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorScheme) private var colorScheme
    @State private var isRefreshing = false

    var body: some View {
        let p = CookPalette(colorScheme)

        VStack(spacing: 10) {
            headerCard(p)
            instancesSection(p)
            footerSection(p)
        }
        .padding(12)
        .frame(width: 360)
        .background(p.bg)
    }

    // MARK: - 顶部状态与内存监测卡

    private func headerCard(_ p: CookPalette) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .center, spacing: 10) {
                appIconBadge(p)

                VStack(alignment: .leading, spacing: 2) {
                    Text("LocalModel")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(p.text)

                    if store.totalLiveTps > 0.1 {
                        HStack(spacing: 3) {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 9, weight: .bold))
                            Text(String(format: "%.1f tok/s", store.totalLiveTps))
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        }
                        .foregroundStyle(p.accent)
                    } else {
                        Text(store.orderedInstances.isEmpty ? "就绪 · 暂无模型" : "已配置 \(store.orderedInstances.count) 个实例")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(p.muted)
                    }
                }

                Spacer(minLength: 6)

                runningCountBadge(p)
            }

            Divider()
                .overlay(p.line)

            memorySummaryView(p)
        }
        .padding(12)
        .cookCard(cornerRadius: 12)
    }

    private func appIconBadge(_ p: CookPalette) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [p.accent, p.amber],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .shadow(color: p.accent.opacity(0.28), radius: 5, x: 0, y: 2)

            Image(systemName: "cpu.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: 28, height: 28)
    }

    private func runningCountBadge(_ p: CookPalette) -> some View {
        let isRunning = store.runningCount > 0
        return HStack(spacing: 5) {
            Circle()
                .fill(isRunning ? p.green : p.muted.opacity(0.5))
                .frame(width: 6, height: 6)
                .shadow(color: isRunning ? p.green.opacity(0.6) : .clear, radius: 3)
            Text("\(store.runningCount) 运行中")
                .font(.system(size: 10.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(isRunning ? p.green : p.muted)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background {
            Capsule().fill(isRunning ? p.greenSoft : p.panel3)
        }
        .overlay {
            Capsule().strokeBorder(isRunning ? p.greenBorder : p.line, lineWidth: 0.85)
        }
    }

    private func memorySummaryView(_ p: CookPalette) -> some View {
        let sys = store.sysInfo
        let cap = sys.metalCapGb
        let ratio = cap > 0 ? min(max(sys.wiredGb / cap, 0), 1) : 0
        let barTint = memoryBarColor(ratio: ratio, palette: p)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("统一内存")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(p.muted)

                if cap > 0 {
                    Text("\(Formatters.gb(sys.wiredGb)) / \(Formatters.gb(cap)) GB")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(p.text)
                } else {
                    Text("读取中…")
                        .font(.system(size: 11))
                        .foregroundStyle(p.muted)
                }

                Spacer(minLength: 4)

                if cap > 0 {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text("可用")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(p.muted)
                        Text(Formatters.gb(sys.headroomGb))
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .foregroundStyle(barTint)
                        Text("GB")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(barTint.opacity(0.85))
                    }
                }
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(p.panel3)
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [barTint.opacity(0.85), barTint],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(0, geo.size.width * ratio))
                        .animation(.easeOut(duration: 0.35), value: ratio)
                }
            }
            .frame(height: 6)

            if sys.swapUsedGb > 0.1 {
                HStack(spacing: 6) {
                    Text("Free \(Formatters.gb(sys.freeGb)) GB")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(p.muted)
                    Text("·")
                        .foregroundStyle(p.line)
                    Text("Swap \(Formatters.gb(sys.swapUsedGb)) GB")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(sys.swapUsedGb > 4 ? p.amber : p.muted)
                    Spacer()
                }
            }
        }
    }

    private func memoryBarColor(ratio: Double, palette p: CookPalette) -> Color {
        if ratio >= 0.85 { return p.rose }
        if ratio >= 0.70 { return p.amber }
        return p.green
    }

    // MARK: - 模型快捷启停列表

    private func instancesSection(_ p: CookPalette) -> some View {
        let instances = store.orderedInstances

        return Group {
            if instances.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray")
                        .font(.system(size: 20, weight: .light))
                        .foregroundStyle(p.muted.opacity(0.75))
                    Text("暂无已配置模型")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(p.text)
                    Text("打开主工作台扫描或配置本地模型")
                        .font(.system(size: 11))
                        .foregroundStyle(p.muted)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
                .padding(.horizontal, 16)
                .cookCard(cornerRadius: 12)
            } else {
                let listHeight = min(CGFloat(instances.count) * 62 + 4, 360)
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 7) {
                        ForEach(instances) { inst in
                            MenuBarInstanceRow(
                                instance: inst,
                                state: store.states[inst.key] ?? InstanceRuntimeState(),
                                isBusy: store.busyKeys.contains(inst.key),
                                onStart: {
                                    Task { await store.startAndLoad(inst) }
                                },
                                onStop: {
                                    Task { await store.unloadAndStop(inst) }
                                },
                                onRestart: {
                                    Task { await store.restart(inst) }
                                },
                                onCopyConnection: {
                                    store.copyConnectionInfo(inst)
                                }
                            )
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(height: listHeight)
            }
        }
    }

    // MARK: - 底部操作栏

    private func footerSection(_ p: CookPalette) -> some View {
        HStack(spacing: 8) {
            Button {
                openDashboard()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "macwindow")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("打开主工作台")
                        .font(.system(size: 12, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
            }
            .cookPrimaryButton()

            Button {
                guard !isRefreshing else { return }
                isRefreshing = true
                Task {
                    await store.refreshAll()
                    isRefreshing = false
                }
            } label: {
                Group {
                    if isRefreshing {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                }
                .frame(width: 16, height: 16)
            }
            .cookSecondaryButton()
            .help("刷新全部状态")
            .disabled(isRefreshing)

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Image(systemName: "power")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(p.rose)
                    .frame(width: 16, height: 16)
            }
            .cookSecondaryButton()
            .help("退出 LocalModel")
        }
        .padding(8)
        .cookGlassSurface(cornerRadius: 12)
    }

    private func openDashboard() {
        openWindow(id: "dashboard")
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
}

// MARK: - 单行模型快捷卡片

private struct MenuBarInstanceRow: View {
    @Environment(\.colorScheme) private var colorScheme

    let instance: ModelInstance
    let state: InstanceRuntimeState
    let isBusy: Bool
    let onStart: () -> Void
    let onStop: () -> Void
    let onRestart: () -> Void
    let onCopyConnection: () -> Void

    var body: some View {
        let p = CookPalette(colorScheme)
        let isLoaded = state.status == .loaded

        HStack(spacing: 9) {
            CookStatusDot(status: state.status, size: 7)

            VStack(alignment: .leading, spacing: 4) {
                Text(instance.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(p.text)
                    .lineLimit(1)
                    .truncationMode(.tail)

                metadataRow(p)
            }

            Spacer(minLength: 4)

            HStack(spacing: 5) {
                actionControl(p)
                moreMenu(p)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .cookCard(
            cornerRadius: 10,
            highlighted: isLoaded,
            tint: cardTint(p)
        )
    }

    private func metadataRow(_ p: CookPalette) -> some View {
        HStack(spacing: 5) {
            CookParamPill(":\(instance.port)")

            if state.status == .loaded {
                if state.liveTps > 0.1 {
                    CookParamPill(
                        String(format: "%.1f tok/s", state.liveTps),
                        tint: p.accent
                    )
                } else if state.genTps > 0.1 {
                    CookParamPill(
                        String(format: "%.1f tok/s", state.genTps)
                    )
                }

                if state.memoryGb > 0 {
                    CookParamPill(
                        "\(Formatters.gb(state.memoryGb))G",
                        tint: p.green
                    )
                }
            } else {
                Text(state.status.label)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(subtitleColor(p))
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private func actionControl(_ p: CookPalette) -> some View {
        if isBusy || state.status == .loading {
            ProgressView()
                .controlSize(.small)
                .frame(width: 52, height: 24)
        } else if state.status == .loaded {
            Button(action: onStop) {
                HStack(spacing: 3) {
                    Image(systemName: "power")
                        .font(.system(size: 9.5, weight: .bold))
                    Text("停止")
                        .font(.system(size: 11, weight: .semibold))
                }
            }
            .cookGreenButton()
        } else if state.status.canStart {
            Button(action: onStart) {
                HStack(spacing: 3) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 9, weight: .bold))
                    Text("启动")
                        .font(.system(size: 11, weight: .semibold))
                }
            }
            .cookPrimaryButton()
        } else {
            CookParamPill("占用", tint: p.amber)
        }
    }

    private func moreMenu(_ p: CookPalette) -> some View {
        Menu {
            Button {
                onRestart()
            } label: {
                Label("重启服务", systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(isBusy)

            Button {
                onCopyConnection()
            } label: {
                Label("复制连接信息", systemImage: "doc.on.doc")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(p.muted)
                .frame(width: 24, height: 24)
                .background {
                    Circle().fill(p.panel2)
                }
                .overlay {
                    Circle().strokeBorder(p.line, lineWidth: 0.85)
                }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("更多操作")
    }

    private func cardTint(_ p: CookPalette) -> Color? {
        switch state.status {
        case .loaded:
            return p.green
        case .loading:
            return p.amber
        case .other:
            return p.rose
        default:
            return nil
        }
    }

    private func subtitleColor(_ p: CookPalette) -> Color {
        switch state.status {
        case .loading: return p.amber
        case .other: return p.rose
        default: return p.muted
        }
    }
}
