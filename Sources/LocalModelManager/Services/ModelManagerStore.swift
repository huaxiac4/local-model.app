import Foundation
import Combine
import AppKit

// MARK: - 内部轮询与增量统计辅助类型

private struct OmlxSessionTracker {
    var lastRawUncached: Double = 0
    var lastRawCached: Double = 0
    var lastRawOutput: Double = 0
    var lastRawTotal: Double = 0

    var offsetUncached: Double = 0
    var offsetCached: Double = 0
    var offsetOutput: Double = 0
    var offsetTotal: Double = 0

    var initialized: Bool = false

    mutating func update(rawUncached: Double, rawCached: Double, rawOutput: Double, rawTotal: Double) -> (total: Double, uncached: Double, cached: Double, output: Double) {
        if initialized {
            // 若服务端重启导致计数重置，将之前的累计值并入 offset
            if rawUncached < lastRawUncached { offsetUncached += lastRawUncached }
            if rawCached < lastRawCached { offsetCached += lastRawCached }
            if rawOutput < lastRawOutput { offsetOutput += lastRawOutput }
            if rawTotal < lastRawTotal { offsetTotal += lastRawTotal }
        } else {
            initialized = true
        }
        lastRawUncached = rawUncached
        lastRawCached = rawCached
        lastRawOutput = rawOutput
        lastRawTotal = rawTotal

        let u = offsetUncached + rawUncached
        let c = offsetCached + rawCached
        let o = offsetOutput + rawOutput
        let t = max(offsetTotal + rawTotal, u + c + o)
        return (t, u, c, o)
    }
}

private struct LlamaLogTracker {
    var fileOffset: UInt64 = 0
    var promptTokens: Double = 0
    var genTokens: Double = 0
    var lastPrefillTps: Double = 0
    var lastDecodeTps: Double = 0
    var lastActivityAt: Date? = nil
}

private struct LiveTpsAccumulator {
    var sum: Double = 0
    var count: Int = 0
}

private struct CacheSizeEntry {
    var gb: Double
    var updatedAt: Date
}

// MARK: - 主状态存储

@MainActor
final class ModelManagerStore: ObservableObject {
    // MARK: - 公开状态

    @Published var config: AppConfig
    @Published var discoveredModels: [DiscoveredModel] = []
    @Published var states: [String: InstanceRuntimeState] = [:]
    @Published var sysInfo: SystemMemoryInfo = SystemMemoryInfo()
    @Published var sysMemHistory: [Double] = []
    @Published var busyKeys: Set<String> = []
    @Published var notice: String? = nil
    @Published var layoutMode: LayoutMode {
        didSet {
            UserDefaults.standard.set(layoutMode.rawValue, forKey: Self.layoutModeKey)
        }
    }
    @Published var themeMode: ThemeMode {
        didSet {
            UserDefaults.standard.set(themeMode.rawValue, forKey: Self.themeModeKey)
        }
    }
    @Published var envReportText: String = ""

    // MARK: - 私有状态

    private static let layoutModeKey = "lmm.layoutMode"
    private static let themeModeKey = "lmm.themeMode"
    private static let maxHistoryPoints = 40
    private static let cacheSizeTTL: TimeInterval = 30

    private var pollTask: Task<Void, Never>?
    private var scanTask: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    private var isRefreshing: Bool = false

    private var childPids: [String: Int32] = [:]
    private var omlxSessionTrackers: [String: OmlxSessionTracker] = [:]
    private var llamaLogTrackers: [String: LlamaLogTracker] = [:]
    private var liveTpsAccumulators: [String: LiveTpsAccumulator] = [:]
    private var cacheSizeCache: [String: CacheSizeEntry] = [:]
    private var specTypeCache: [String: String?] = [:]

    // MARK: - 计算属性

    /// 按 status.sortRank 升序排列（同 rank 保持原顺序）
    var orderedInstances: [ModelInstance] {
        config.instances.enumerated().sorted { lhs, rhs in
            let lRank = (states[lhs.element.key]?.status ?? .offline).sortRank
            let rRank = (states[rhs.element.key]?.status ?? .offline).sortRank
            if lRank != rRank { return lRank < rRank }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// 未配置到本地实例的模型列表（过滤已配置的 modelId 和嵌套目录）
    var availableModels: [DiscoveredModel] {
        let configuredModelIds = Set(config.instances.map(\.modelId))
        let configuredPaths = config.instances.compactMap { inst -> String? in
            guard let p = inst.modelPath, !p.isEmpty else { return nil }
            return URL(fileURLWithPath: p).standardizedFileURL.path
        }
        let configuredPathSet = Set(configuredPaths)

        // 先按路径去重，并按路径长度升序以便过滤发现结果内部的嵌套目录
        var seenPaths = Set<String>()
        var uniqueModels: [DiscoveredModel] = []
        for m in discoveredModels {
            let std = URL(fileURLWithPath: m.path).standardizedFileURL.path
            if seenPaths.insert(std).inserted {
                uniqueModels.append(m)
            }
        }
        let sortedByDepth = uniqueModels.sorted {
            URL(fileURLWithPath: $0.path).standardizedFileURL.path.count <
            URL(fileURLWithPath: $1.path).standardizedFileURL.path.count
        }

        var acceptedDirs: [String] = []
        var result: [DiscoveredModel] = []

        for m in sortedByDepth {
            let std = URL(fileURLWithPath: m.path).standardizedFileURL.path

            // 过滤已配置的 modelId 或完全匹配的 modelPath
            if configuredModelIds.contains(m.name) || configuredPathSet.contains(std) {
                continue
            }

            // 过滤位于已配置目录内部或包含已配置目录的嵌套目录
            let nestedWithConfigured = configuredPaths.contains { cfgPath in
                std.hasPrefix(cfgPath + "/") || cfgPath.hasPrefix(std + "/")
            }
            if nestedWithConfigured {
                continue
            }

            // 过滤已收录模型目录内部的嵌套子目录（单个 GGUF 文件不阻断同目录其他 GGUF）
            let nestedInAccepted = acceptedDirs.contains { parent in
                std.hasPrefix(parent + "/")
            }
            if nestedInAccepted {
                continue
            }

            if m.format != "GGUF" {
                acceptedDirs.append(std)
            }
            result.append(m)
        }

        return result
    }

    var runningCount: Int {
        config.instances.filter { states[$0.key]?.status == .loaded }.count
    }

    var totalLiveTps: Double {
        config.instances.reduce(0.0) { acc, inst in
            guard let st = states[inst.key], st.status == .loaded else { return acc }
            return acc + st.liveTps
        }
    }

    /// 自适应轮询间隔：活跃生成/加载中 1s、已加载空闲 2s、全部未加载 5s
    var currentPollIntervalSeconds: Double {
        var hasLoaded = false
        for inst in config.instances {
            guard let st = states[inst.key] else { continue }
            if st.active > 0 || st.waiting > 0 || st.liveTps > 0 || st.status == .loading {
                return 1.0
            }
            if st.status == .loaded {
                hasLoaded = true
            }
        }
        return hasLoaded ? 2.0 : 5.0
    }

    // MARK: - 生命周期与刷新

    init() {
        let savedLayout = UserDefaults.standard.string(forKey: Self.layoutModeKey)
            .flatMap(LayoutMode.init(rawValue:)) ?? .cards
        let savedTheme = UserDefaults.standard.string(forKey: Self.themeModeKey)
            .flatMap(ThemeMode.init(rawValue:)) ?? .auto
        self.layoutMode = savedLayout
        self.themeMode = savedTheme

        let loaded = ConfigManager.loadOrMigrate()
        self.config = loaded.config
        if loaded.migratedFromDsh {
            self.setNotice("已自动从 ~/.dsh/model-manager.json 迁移 \(loaded.config.instances.count) 个实例配置")
        }

        // 立即扫描一次模型目录
        rescanModels()

        // 启动自适应定时轮询（活跃 1s / 运行空闲 2s / 离线 5s）
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { break }
                await self.refreshAll()
                let delayNs = UInt64(self.currentPollIntervalSeconds * 1_000_000_000)
                try? await Task.sleep(nanoseconds: delayNs)
            }
        }

        // 启动 30 秒模型自动扫描
        scanTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                guard !Task.isCancelled, let self else { break }
                self.rescanModels()
            }
        }
    }

    deinit {
        pollTask?.cancel()
        scanTask?.cancel()
        noticeTask?.cancel()
    }

    func refreshAll() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let instances = config.instances
        let cacheDirs = instances.compactMap(\.cacheDir).filter { !$0.isEmpty }
            + (config.cacheRoot.flatMap { $0.isEmpty ? nil : [$0] } ?? [])

        // 并行采集系统内存与所有实例状态
        async let memTask = SystemMonitor.collectMemoryInfo(cacheDirs: cacheDirs)

        let prevStates = states
        let prevOmlxTrackers = omlxSessionTrackers
        let prevLlamaTrackers = llamaLogTrackers
        let prevLiveAccs = liveTpsAccumulators
        let prevCacheSizes = cacheSizeCache
        let prevSpecCache = specTypeCache

        struct PollOutcome {
            var key: String
            var state: InstanceRuntimeState
            var omlxTracker: OmlxSessionTracker?
            var llamaTracker: LlamaLogTracker?
            var liveAcc: LiveTpsAccumulator
            var cacheEntry: (dir: String, entry: CacheSizeEntry)?
            var specResolved: (path: String, type: String?)?
        }

        let outcomes: [PollOutcome] = await withTaskGroup(of: PollOutcome.self) { group in
            for inst in instances {
                let prev = prevStates[inst.key] ?? InstanceRuntimeState()
                let omlxTr = prevOmlxTrackers[inst.key] ?? OmlxSessionTracker()
                let llamaTr = prevLlamaTrackers[inst.key] ?? LlamaLogTracker()
                let liveAcc = prevLiveAccs[inst.key] ?? LiveTpsAccumulator()
                let cachedSize = inst.cacheDir.flatMap { prevCacheSizes[$0] }
                let cachedSpec: String?? = inst.modelPath.flatMap { prevSpecCache[$0] }

                group.addTask {
                    if inst.isLlama {
                        let (st, newTracker, newAcc) = await Self.pollLlamaInstance(
                            inst,
                            previous: prev,
                            tracker: llamaTr,
                            liveAcc: liveAcc
                        )
                        return PollOutcome(
                            key: inst.key,
                            state: st,
                            omlxTracker: nil,
                            llamaTracker: newTracker,
                            liveAcc: newAcc,
                            cacheEntry: nil,
                            specResolved: nil
                        )
                    } else {
                        let (st, newTracker, newAcc, newCache, newSpec) = await Self.pollOmlxInstance(
                            inst,
                            previous: prev,
                            tracker: omlxTr,
                            liveAcc: liveAcc,
                            cachedSize: cachedSize,
                            cachedSpec: cachedSpec
                        )
                        return PollOutcome(
                            key: inst.key,
                            state: st,
                            omlxTracker: newTracker,
                            llamaTracker: nil,
                            liveAcc: newAcc,
                            cacheEntry: newCache,
                            specResolved: newSpec
                        )
                    }
                }
            }

            var list: [PollOutcome] = []
            for await item in group {
                list.append(item)
            }
            return list
        }

        let collectedMem = await memTask
        self.sysInfo = collectedMem
        self.sysMemHistory = Self.appendHistory(self.sysMemHistory, value: collectedMem.wiredGb)

        var nextStates = self.states
        for out in outcomes {
            nextStates[out.key] = out.state
            self.liveTpsAccumulators[out.key] = out.liveAcc
            if let t = out.omlxTracker {
                self.omlxSessionTrackers[out.key] = t
            }
            if let t = out.llamaTracker {
                self.llamaLogTrackers[out.key] = t
            }
            if let c = out.cacheEntry {
                self.cacheSizeCache[c.dir] = c.entry
            }
            if let sp = out.specResolved {
                self.specTypeCache[sp.path] = sp.type
            }
        }
        self.states = nextStates
    }

    func rescanModels() {
        let cfg = config
        Task { [weak self] in
            let scanned = await Task.detached(priority: .utility) {
                ModelScanner.scanModels(config: cfg)
            }.value
            self?.discoveredModels = scanned
        }
    }

    func infoForInstance(_ inst: ModelInstance) -> DiscoveredModel? {
        if let mp = inst.modelPath, !mp.isEmpty {
            let std = URL(fileURLWithPath: mp).standardizedFileURL.path
            if let exact = discoveredModels.first(where: {
                URL(fileURLWithPath: $0.path).standardizedFileURL.path == std
            }) {
                return exact
            }
        }
        if let byId = discoveredModels.first(where: { $0.name == inst.modelId }) {
            return byId
        }
        let lowerId = inst.modelId.lowercased()
        if let byLower = discoveredModels.first(where: { $0.name.lowercased() == lowerId }) {
            return byLower
        }
        return discoveredModels.first(where: { $0.name == inst.name })
    }

    // MARK: - 实例启停与运维

    func startAndLoad(_ inst: ModelInstance) async {
        guard !busyKeys.contains(inst.key) else { return }
        busyKeys.insert(inst.key)
        defer { busyKeys.remove(inst.key) }

        await performStartAndLoad(inst)
        await refreshAll()
    }

    func unloadAndStop(_ inst: ModelInstance) async {
        guard !busyKeys.contains(inst.key) else { return }
        busyKeys.insert(inst.key)
        defer { busyKeys.remove(inst.key) }

        await performUnloadAndStop(inst)
        await refreshAll()
    }

    func restart(_ inst: ModelInstance) async {
        guard !busyKeys.contains(inst.key) else { return }
        busyKeys.insert(inst.key)
        defer { busyKeys.remove(inst.key) }

        await performUnloadAndStop(inst)
        try? await Task.sleep(nanoseconds: 800_000_000)
        await performStartAndLoad(inst)
        await refreshAll()
    }

    func clearCache(_ inst: ModelInstance) async {
        guard let cacheDir = inst.cacheDir, !cacheDir.isEmpty else {
            setNotice("\(inst.name) 未配置 SSD 缓存目录")
            return
        }
        guard !busyKeys.contains(inst.key) else { return }
        busyKeys.insert(inst.key)
        defer { busyKeys.remove(inst.key) }

        let errMsg: String? = await Task.detached(priority: .utility) {
            let fm = FileManager.default
            guard fm.fileExists(atPath: cacheDir) else { return nil }
            do {
                let items = try fm.contentsOfDirectory(atPath: cacheDir)
                for item in items {
                    let full = (cacheDir as NSString).appendingPathComponent(item)
                    try fm.removeItem(atPath: full)
                }
                return nil
            } catch {
                return error.localizedDescription
            }
        }.value

        cacheSizeCache.removeValue(forKey: cacheDir)
        if let errMsg {
            setNotice("清理缓存失败：\(errMsg)")
        } else {
            setNotice("已清理 \(inst.name) 的 SSD 缓存")
        }
        await refreshAll()
    }

    func removeInstance(_ inst: ModelInstance) {
        config.instances.removeAll { $0.key == inst.key }
        states.removeValue(forKey: inst.key)
        childPids.removeValue(forKey: inst.key)
        omlxSessionTrackers.removeValue(forKey: inst.key)
        llamaLogTrackers.removeValue(forKey: inst.key)
        liveTpsAccumulators.removeValue(forKey: inst.key)
        ConfigManager.save(config)
        setNotice("已移除实例：\(inst.name)")
    }

    func copyConnectionInfo(_ inst: ModelInstance) {
        let info = """
        API Base: \(inst.baseURLString)/v1
        API Key: \(inst.effectiveApiKey)
        Model: \(inst.modelId)
        """
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(info, forType: .string)
        setNotice("已复制 \(inst.name) 的连接信息")
    }

    // MARK: - 模型发现与配置

    func addModelDir(_ path: String) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let std = URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath).standardizedFileURL.path
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: std, isDirectory: &isDir), isDir.boolValue else {
            setNotice("目录不存在：\(std)")
            return
        }
        var dirs = config.modelDirs ?? []
        if dirs.contains(std) {
            setNotice("目录已在扫描列表中：\(std)")
            return
        }
        dirs.append(std)
        config.modelDirs = dirs
        ConfigManager.save(config)
        rescanModels()
        setNotice("已添加模型目录：\(std)")
    }

    func removeModelDir(_ path: String) {
        var dirs = config.modelDirs ?? []
        dirs.removeAll { $0 == path }
        config.modelDirs = dirs
        ConfigManager.save(config)
        rescanModels()
        setNotice("已移除模型目录：\(path)")
    }

    func addSingleModel(_ path: String) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let std = URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath).standardizedFileURL.path
        guard FileManager.default.fileExists(atPath: std) else {
            setNotice("模型路径不存在：\(std)")
            return
        }
        var regs = config.registeredModels ?? []
        if regs.contains(where: { URL(fileURLWithPath: $0.path).standardizedFileURL.path == std }) {
            setNotice("该模型路径已添加")
            return
        }
        regs.append(RegisteredModel(path: std, addedAt: Date().timeIntervalSince1970))
        config.registeredModels = regs
        ConfigManager.save(config)
        rescanModels()
        setNotice("已添加模型：\(URL(fileURLWithPath: std).lastPathComponent)")
    }

    func configureModel(_ model: DiscoveredModel) {
        do {
            let inst = try ConfigManager.configureInstance(modelPath: model.path, config: &config)
            setNotice("已创建实例 \(inst.name)（端口 \(inst.port)）")
            Task { [weak self] in
                await self?.refreshAll()
            }
        } catch {
            setNotice(error.localizedDescription)
        }
    }

    func importFromDsh() {
        let res = ConfigManager.importFromDsh(into: config)
        config = res.config
        if res.addedCount > 0 {
            setNotice("已从 DSH 导入 \(res.addedCount) 个实例")
            rescanModels()
            Task { [weak self] in
                await self?.refreshAll()
            }
        } else {
            setNotice("未发现可从 ~/.dsh/model-manager.json 导入的新实例")
        }
    }

    // MARK: - 完整参数编辑

    func readSettings(for inst: ModelInstance) -> InstanceEditableSettings {
        ConfigManager.readEditableSettings(for: inst)
    }

    func saveSettings(
        _ edited: InstanceEditableSettings,
        useCustomStartArgs: Bool,
        for inst: ModelInstance
    ) async -> (ok: Bool, message: String, restartRequired: Bool) {
        guard let idx = config.instances.firstIndex(where: { $0.key == inst.key }) else {
            return (false, "未找到实例：\(inst.key)", false)
        }

        if config.instances.contains(where: { $0.key != inst.key && $0.port == edited.port }) {
            return (false, "端口 \(edited.port) 已被其他实例占用", false)
        }

        var updated = config.instances[idx]
        let applyResult: (restartRequired: Bool, omlxHotPayload: [String: Any]?)
        do {
            applyResult = try ConfigManager.applyEditableSettings(
                edited,
                useCustomStartArgs: useCustomStartArgs,
                to: &updated
            )
        } catch {
            return (false, error.localizedDescription, false)
        }

        config.instances[idx] = updated
        ConfigManager.save(config)

        let currentStatus = states[inst.key]?.status ?? .offline
        let isRunning = (currentStatus == .loaded || currentStatus == .ready || currentStatus == .loading)

        // oMLX 运行中且未改动 CLI 参数时尝试热更新
        if !updated.isLlama, !applyResult.restartRequired, isRunning, let payload = applyResult.omlxHotPayload {
            let encodedId = Self.encodePathSegment(updated.modelId)
            let urlStr = "\(updated.baseURLString)/admin/api/models/\(encodedId)/settings"
            if let resp = await Self.httpJSON(
                method: "PUT",
                urlString: urlStr,
                apiKey: updated.effectiveApiKey,
                body: payload,
                timeout: 10
            ), (200..<300).contains(resp.statusCode) {
                setNotice("\(updated.name) 设置已热更新生效")
                Task { [weak self] in await self?.refreshAll() }
                return (true, "已热更新并立即生效", false)
            } else {
                setNotice("\(updated.name) 设置已保存，热更新未生效，请重启服务")
                return (true, "配置已保存，热更新失败，需重启服务生效", true)
            }
        }

        if !isRunning {
            setNotice("\(updated.name) 设置已保存，下次启动时生效")
            return (true, "设置已保存，将在下次启动时生效", false)
        }

        if applyResult.restartRequired {
            setNotice("\(updated.name) 设置已保存，需重启服务生效")
            return (true, "设置已保存，需重启服务生效", true)
        }

        setNotice("\(updated.name) 设置已保存")
        return (true, "设置已保存并生效", false)
    }

    // MARK: - 日志与环境报告

    func readLogs(for inst: ModelInstance, lines: Int = 200) -> String {
        guard let path = inst.logPath, !path.isEmpty else { return "" }
        return SystemMonitor.tailFile(path, lines: lines)
    }

    func generateEnvReport() async {
        let cfg = config
        let mem = sysInfo
        let modelsCount = discoveredModels.count
        let instStates = states

        async let swVers = ShellRunner.run("/usr/bin/sw_vers")
        async let chipOut = ShellRunner.run("/usr/sbin/sysctl", args: ["-n", "machdep.cpu.brand_string"])
        async let pyVer = ShellRunner.run("python3", args: ["--version"])

        let omlxPath = ConfigManager.omlxBin(config: cfg)
        let llamaPath = ConfigManager.llamaBin(config: cfg)

        async let omlxResolved = ShellRunner.which(omlxPath)
        async let llamaResolved = ShellRunner.which(llamaPath)
        async let omlxVer = ShellRunner.run(omlxPath, args: ["--version"])
        async let llamaVer = ShellRunner.run(llamaPath, args: ["--version"])

        let (sw, chip, py, omlxBin, llamaBin, oVer, lVer) = await (
            swVers, chipOut, pyVer, omlxResolved, llamaResolved, omlxVer, llamaVer
        )

        var lines: [String] = []
        lines.append("=== LocalModelManager 环境诊断报告 ===")
        lines.append("生成时间: \(ISO8601DateFormatter().string(from: Date()))")
        lines.append("")
        lines.append("[系统硬件]")
        lines.append("芯片: \(chip.trimmingCharacters(in: .whitespacesAndNewlines))")
        lines.append(sw.trimmingCharacters(in: .whitespacesAndNewlines))
        lines.append(String(
            format: "内存: 总计 %.1f GB | Wired %.1f GB | Metal 上限 %.1f GB | 余量 %.1f GB | Swap %.1f GB",
            mem.totalGb, mem.wiredGb, mem.metalCapGb, mem.headroomGb, mem.swapUsedGb
        ))
        for d in mem.disks {
            lines.append(String(format: "磁盘 %@: 可用 %.1f GB / 总计 %.1f GB", d.path, d.freeGb, d.totalGb))
        }
        lines.append("")
        lines.append("[推理引擎与工具链]")
        lines.append("oMLX 路径: \(omlxBin ?? "未找到 (\(omlxPath))")")
        let oVerTrim = oVer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !oVerTrim.isEmpty { lines.append("oMLX 版本: \(oVerTrim)") }
        lines.append("llama-server 路径: \(llamaBin ?? "未找到 (\(llamaPath))")")
        let lVerTrim = lVer.split(separator: "\n").prefix(2).joined(separator: " | ").trimmingCharacters(in: .whitespacesAndNewlines)
        if !lVerTrim.isEmpty { lines.append("llama-server 版本: \(lVerTrim)") }
        let pyTrim = py.trimmingCharacters(in: .whitespacesAndNewlines)
        lines.append("Python: \(pyTrim.isEmpty ? "未找到" : pyTrim)")
        lines.append("")
        lines.append("[配置与模型]")
        lines.append("配置文件: \(ConfigManager.configPath)")
        lines.append("扫描目录: \((cfg.modelDirs ?? []).joined(separator: ", "))")
        lines.append("已发现模型数: \(modelsCount)")
        lines.append("已配置实例数: \(cfg.instances.count)")
        for inst in cfg.instances {
            let st = instStates[inst.key]
            let statusLabel = st?.status.label ?? InstanceStatus.offline.label
            lines.append("  - \(inst.name) [\(inst.effectiveRunner)] \(inst.effectiveHost):\(inst.port) | 状态: \(statusLabel) | modelId: \(inst.modelId)")
        }

        self.envReportText = lines.joined(separator: "\n")
    }

    // MARK: - 内部启停逻辑

    private func performStartAndLoad(_ inst: ModelInstance) async {
        let currentStatus = states[inst.key]?.status ?? .offline
        if currentStatus == .loaded {
            setNotice("\(inst.name) 已在运行中")
            return
        }

        // idleForeign：先接管释放端口
        if currentStatus == .idleForeign {
            setNotice("正在接管端口 \(inst.port)...")
            await SystemMonitor.killByPort(inst.port)
            try? await Task.sleep(nanoseconds: 800_000_000)
        }

        var needsLaunch = (currentStatus != .ready)
        if currentStatus == .ready && inst.isLlama {
            needsLaunch = false
        }

        if needsLaunch {
            guard let startArgs = inst.start, !startArgs.isEmpty else {
                setNotice("启动失败：\(inst.name) 缺少启动命令")
                return
            }

            if let cacheDir = inst.cacheDir, !cacheDir.isEmpty {
                try? FileManager.default.createDirectory(atPath: cacheDir, withIntermediateDirectories: true)
            }
            if let logPath = inst.logPath, !logPath.isEmpty {
                let logDir = (logPath as NSString).deletingLastPathComponent
                try? FileManager.default.createDirectory(atPath: logDir, withIntermediateDirectories: true)
            }

            do {
                let pid = try launchProcess(args: startArgs, logPath: inst.isLlama ? inst.logPath : nil)
                childPids[inst.key] = pid
            } catch {
                setNotice("启动 \(inst.name) 进程失败：\(error.localizedDescription)")
                return
            }
        }

        // 标记为加载中，给 UI 即时反馈
        var tmpState = states[inst.key] ?? InstanceRuntimeState()
        tmpState.status = .loading
        states[inst.key] = tmpState

        if inst.isLlama {
            // llama.cpp 启动即开始加载模型，等待 /health 返回 200
            let ready = await waitForEndpoint(
                urlString: "\(inst.baseURLString)/health",
                apiKey: inst.effectiveApiKey,
                accept503AsLoading: true,
                timeoutSeconds: 120
            )
            if ready {
                setNotice("\(inst.name) 已启动就绪")
            } else {
                setNotice("\(inst.name) 启动超时，请查看日志")
            }
        } else {
            // oMLX：先等待 HTTP 服务就绪
            let serverUp = await waitForEndpoint(
                urlString: "\(inst.baseURLString)/health",
                apiKey: inst.effectiveApiKey,
                accept503AsLoading: false,
                timeoutSeconds: 30
            )
            guard serverUp else {
                setNotice("\(inst.name) 服务启动超时，请检查日志")
                return
            }

            // 调用 /admin/api/models/<id>/load 加载模型
            let encodedId = Self.encodePathSegment(inst.modelId)
            let loadURL = "\(inst.baseURLString)/admin/api/models/\(encodedId)/load"
            if let resp = await Self.httpJSON(
                method: "POST",
                urlString: loadURL,
                apiKey: inst.effectiveApiKey,
                body: nil,
                timeout: 180
            ), (200..<300).contains(resp.statusCode) {
                setNotice("\(inst.name) 已启动并加载完成")
            } else {
                setNotice("\(inst.name) 服务已启动，但加载模型请求失败")
            }
        }
    }

    private func performUnloadAndStop(_ inst: ModelInstance) async {
        // oMLX 先尝试优雅卸载模型
        if !inst.isLlama {
            let encodedId = Self.encodePathSegment(inst.modelId)
            let unloadURL = "\(inst.baseURLString)/admin/api/models/\(encodedId)/unload"
            _ = await Self.httpJSON(
                method: "POST",
                urlString: unloadURL,
                apiKey: inst.effectiveApiKey,
                body: nil,
                timeout: 15
            )
        }

        if let pid = childPids.removeValue(forKey: inst.key) {
            SystemMonitor.killProcessTree(pid)
        }
        await SystemMonitor.killByPort(inst.port)
        try? await Task.sleep(nanoseconds: 600_000_000)
        setNotice("已停止 \(inst.name)")
    }

    private func launchProcess(args: [String], logPath: String?) throws -> Int32 {
        let proc = Process()
        let first = args[0]
        if first.hasPrefix("/") {
            proc.executableURL = URL(fileURLWithPath: first)
            proc.arguments = Array(args.dropFirst())
        } else {
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            proc.arguments = args
        }

        var env = ProcessInfo.processInfo.environment
        let extraPath = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
        if let existing = env["PATH"], !existing.isEmpty {
            env["PATH"] = "\(existing):\(extraPath)"
        } else {
            env["PATH"] = extraPath
        }
        proc.environment = env

        if let logPath, !logPath.isEmpty {
            let fm = FileManager.default
            if !fm.fileExists(atPath: logPath) {
                fm.createFile(atPath: logPath, contents: nil)
            }
            if let fh = FileHandle(forWritingAtPath: logPath) {
                _ = try? fh.seekToEnd()
                proc.standardOutput = fh
                proc.standardError = fh
            } else {
                proc.standardOutput = FileHandle.nullDevice
                proc.standardError = FileHandle.nullDevice
            }
        } else {
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
        }

        try proc.run()
        return proc.processIdentifier
    }

    private func waitForEndpoint(
        urlString: String,
        apiKey: String,
        accept503AsLoading: Bool,
        timeoutSeconds: Double
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if let resp = await Self.httpJSON(method: "GET", urlString: urlString, apiKey: apiKey, body: nil, timeout: 2.0) {
                if (200..<300).contains(resp.statusCode) {
                    return true
                }
                if accept503AsLoading && resp.statusCode == 503 {
                    // llama-server 正在加载模型，继续等待
                }
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        return false
    }

    private func setNotice(_ text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled, let self else { return }
            if self.notice == text {
                self.notice = nil
            }
        }
    }

    // MARK: - oMLX 轮询

    private static func pollOmlxInstance(
        _ inst: ModelInstance,
        previous: InstanceRuntimeState,
        tracker: OmlxSessionTracker,
        liveAcc: LiveTpsAccumulator,
        cachedSize: CacheSizeEntry?,
        cachedSpec: String??
    ) async -> (
        state: InstanceRuntimeState,
        tracker: OmlxSessionTracker,
        liveAcc: LiveTpsAccumulator,
        cacheEntry: (dir: String, entry: CacheSizeEntry)?,
        specResolved: (path: String, type: String?)?
    ) {
        let base = inst.baseURLString
        let key = inst.effectiveApiKey

        async let modelsReq = httpJSON(method: "GET", urlString: "\(base)/admin/api/models", apiKey: key, body: nil, timeout: 2.5)
        async let healthReq = httpJSON(method: "GET", urlString: "\(base)/health", apiKey: key, body: nil, timeout: 2.5)
        async let activityReq = httpJSON(method: "GET", urlString: "\(base)/admin/api/activity", apiKey: key, body: nil, timeout: 2.5)
        async let statsReq = httpJSON(method: "GET", urlString: "\(base)/admin/api/stats?scope=session", apiKey: key, body: nil, timeout: 2.5)

        let (modelsResp, healthResp, activityResp, statsResp) = await (modelsReq, healthReq, activityReq, statsReq)

        var st = previous
        var nextTracker = tracker
        let nextAcc = liveAcc

        // 解析推测解码头类型（带缓存）
        var resolvedSpec: (path: String, type: String?)? = nil
        if let cachedSpec {
            st.specType = cachedSpec
        } else if let mp = inst.modelPath, !mp.isEmpty {
            let sp = ModelScanner.detectSpecHead(modelPath: mp)
            st.specType = sp.type
            resolvedSpec = (mp, sp.type)
        }

        // SSD 缓存大小（30s TTL 缓存）
        var newCacheEntry: (dir: String, entry: CacheSizeEntry)? = nil
        if let cacheDir = inst.cacheDir, !cacheDir.isEmpty {
            let now = Date()
            if let entry = cachedSize, now.timeIntervalSince(entry.updatedAt) < cacheSizeTTL {
                st.cacheUsedGb = entry.gb
            } else {
                let gb = SystemMonitor.directorySizeGb(cacheDir)
                st.cacheUsedGb = gb
                newCacheEntry = (cacheDir, CacheSizeEntry(gb: gb, updatedAt: now))
            }
            st.cacheMaxGb = inst.cacheMaxGb ?? 0
        } else {
            st.cacheUsedGb = 0
            st.cacheMaxGb = inst.cacheMaxGb ?? 0
        }
        st.cachePct = nil

        let modelsOK = modelsResp.map { (200..<300).contains($0.statusCode) } ?? false
        let healthOK = healthResp.map { (200..<300).contains($0.statusCode) } ?? false

        if !modelsOK && !healthOK {
            st.status = .offline
            st.memoryGb = 0
            st.ceilingGb = 0
            st.active = 0
            st.waiting = 0
            st.liveTps = 0
            st.liveTpsAvg = 0
            st.liveCount = 0
            st.memHistory = appendHistory(st.memHistory, value: 0)
            st.tpsHistory = appendHistory(st.tpsHistory, value: 0)
            st.prefillHistory = appendHistory(st.prefillHistory, value: 0)
            st.mtpHistory = appendHistory(st.mtpHistory, value: 0)
            return (st, nextTracker, nextAcc, newCacheEntry, resolvedSpec)
        }

        // 解析 /health 中的 engine_pool（final_ceiling / current_model_memory）
        var healthPoolMemoryGb: Double? = nil
        if healthOK, let hDict = healthResp?.json as? [String: Any],
           let hPool = hDict["engine_pool"] as? [String: Any] {
            if let ceil = parseGb(
                hPool["final_ceiling"] ?? hPool["memory_limit_gb"] ?? hPool["memory_ceiling_gb"] ?? hPool["max_memory_gb"] ?? hPool["memory_limit"]
            ) {
                st.ceilingGb = ceil
            }
            if let curMem = parseGb(hPool["current_model_memory"] ?? hPool["used_memory_gb"] ?? hPool["memory_used_bytes"]) {
                healthPoolMemoryGb = curMem
            }
        }

        // 解析 /admin/api/models
        var modelItems: [[String: Any]] = []
        if modelsOK, let json = modelsResp?.json {
            if let arr = json as? [[String: Any]] {
                modelItems = arr
            } else if let dict = json as? [String: Any] {
                if let arr = dict["models"] as? [[String: Any]] {
                    modelItems = arr
                } else if let arr = dict["data"] as? [[String: Any]] {
                    modelItems = arr
                }
                if let pool = dict["engine_pool"] as? [String: Any] {
                    if let ceil = parseGb(pool["final_ceiling"] ?? pool["memory_limit_gb"] ?? pool["memory_ceiling_gb"] ?? pool["max_memory_gb"] ?? pool["memory_limit"]) {
                        st.ceilingGb = ceil
                    }
                }
            }
        }

        let targetModel = modelItems.first { item in
            let id = (item["id"] as? String) ?? (item["model_id"] as? String) ?? (item["name"] as? String) ?? ""
            return id == inst.modelId
        }
        let anyOtherActive = modelItems.contains { item in
            let id = (item["id"] as? String) ?? (item["model_id"] as? String) ?? (item["name"] as? String) ?? ""
            guard id != inst.modelId else { return false }
            let loaded = boolValue(item["loaded"]) || boolValue(item["is_loaded"])
            let loading = boolValue(item["is_loading"]) || boolValue(item["loading"])
            return loaded || loading
        }

        if let m = targetModel {
            let isLoading = boolValue(m["is_loading"]) || boolValue(m["loading"])
            let isLoaded = boolValue(m["loaded"]) || boolValue(m["is_loaded"])
            if isLoading {
                st.status = .loading
            } else if isLoaded {
                st.status = .loaded
            } else if anyOtherActive {
                st.status = .other
            } else {
                st.status = .ready
            }

            if let memGb = parseGb(m["actual_size"] ?? m["memory_bytes"] ?? m["memory_gb"] ?? m["vram_gb"] ?? m["size_bytes"]),
               memGb > 0 {
                st.memoryGb = (isLoaded || isLoading) ? memGb : 0
            } else if isLoaded || isLoading, let hMem = healthPoolMemoryGb, hMem > 0 {
                st.memoryGb = hMem
            } else if !isLoaded && !isLoading {
                st.memoryGb = 0
            }
        } else if modelsOK {
            st.status = anyOtherActive ? .other : .idleForeign
            st.memoryGb = 0
        } else {
            // /health 通但 /admin/api/models 失败（如非 oMLX 服务或鉴权不匹配）
            st.status = .other
            st.memoryGb = 0
        }

        // 解析 /admin/api/activity（真实结构：active_models.models[].generating[].tokens_per_second）
        if let actResp = activityResp, (200..<300).contains(actResp.statusCode),
           let act = actResp.json as? [String: Any] {
            let pool = act["engine_pool"] as? [String: Any]
            let activeModelsObj = act["active_models"] as? [String: Any]

            if let ceil = parseGb(
                activeModelsObj?["model_memory_max"]
                ?? pool?["final_ceiling"] ?? pool?["memory_limit_gb"] ?? pool?["memory_ceiling_gb"] ?? pool?["max_memory_gb"]
                ?? act["memory_limit_gb"] ?? act["memory_ceiling_gb"] ?? act["metal_limit_gb"]
            ), ceil > 0 {
                st.ceilingGb = ceil
            }

            // 提取 active_models.models 数组，并兼容旧式 dict / array 结构
            var activeModelList: [[String: Any]] = []
            var matchedModelDict: [String: Any]? = nil
            if let modelsArr = activeModelsObj?["models"] as? [[String: Any]] {
                activeModelList = modelsArr
                matchedModelDict = modelsArr.first {
                    let id = ($0["id"] as? String) ?? ($0["model_id"] as? String) ?? ($0["name"] as? String) ?? ""
                    return id == inst.modelId
                } ?? (modelsArr.count == 1 && st.status == .loaded ? modelsArr.first : nil)
            } else if let directDict = activeModelsObj?[inst.modelId] as? [String: Any] {
                matchedModelDict = directDict
                activeModelList = [directDict]
            } else if let activeModelsArr = act["active_models"] as? [[String: Any]] {
                activeModelList = activeModelsArr
                matchedModelDict = activeModelsArr.first {
                    let id = ($0["id"] as? String) ?? ($0["model_id"] as? String) ?? ($0["name"] as? String) ?? ""
                    return id == inst.modelId
                } ?? (activeModelsArr.count == 1 && st.status == .loaded ? activeModelsArr.first : nil)
            }

            let targetModels: [[String: Any]] = matchedModelDict.map { [$0] } ?? activeModelList

            // 活跃请求数与排队数
            let sumActive = targetModels.reduce(0) { acc, item in
                acc + (intValue(item["active_requests"] ?? item["active"]) ?? 0)
            }
            let sumWaiting = targetModels.reduce(0) { acc, item in
                acc + (intValue(item["waiting_requests"] ?? item["waiting"]) ?? 0)
            }
            if !targetModels.isEmpty {
                st.active = sumActive
                st.waiting = sumWaiting
            } else {
                st.active = intValue(
                    activeModelsObj?["total_active_requests"]
                    ?? pool?["active_requests"] ?? act["active_requests"] ?? act["running_requests"] ?? act["active"]
                ) ?? 0
                st.waiting = intValue(
                    activeModelsObj?["total_waiting_requests"]
                    ?? pool?["waiting_requests"] ?? act["waiting_requests"] ?? act["queued_requests"] ?? act["waiting"]
                ) ?? 0
            }

            if let memFromAct = parseGb(
                matchedModelDict?["actual_size"] ?? matchedModelDict?["memory_bytes"] ?? matchedModelDict?["memory_gb"]
                ?? activeModelsObj?["model_memory_used"]
                ?? pool?["current_model_memory"] ?? pool?["used_memory_gb"] ?? pool?["memory_used_bytes"]
            ), st.memoryGb <= 0, st.status == .loaded {
                st.memoryGb = memFromAct
            }

            // 实时生成吞吐：汇总 generating 数组内每路请求的 tokens_per_second
            let generatingEntries: [[String: Any]] = targetModels.flatMap { item in
                (item["generating"] as? [[String: Any]]) ?? []
            }
            if !generatingEntries.isEmpty {
                let totalTps = generatingEntries.reduce(0.0) { acc, g in
                    let tps = doubleValue(g["tokens_per_second"] ?? g["tps"] ?? g["decode_tps"]) ?? 0
                    return acc + max(0, tps)
                }
                st.liveTps = totalTps
                st.liveCount = generatingEntries.count
                st.liveTpsAvg = totalTps / Double(generatingEntries.count)
            } else if let fallbackLive = doubleValue(
                matchedModelDict?["live_tps"] ?? matchedModelDict?["tps"] ?? matchedModelDict?["tokens_per_second"]
                ?? act["live_tps"] ?? act["current_tps"] ?? act["tokens_per_second"]
            ), fallbackLive > 0 {
                st.liveTps = fallbackLive
                let c = max(1, st.active)
                st.liveCount = c
                st.liveTpsAvg = fallbackLive / Double(c)
            } else {
                st.liveTps = 0
                st.liveCount = 0
                st.liveTpsAvg = 0
            }

            if let pt = doubleValue(matchedModelDict?["prefill_tps"] ?? act["prefill_tps"] ?? act["prompt_tps"]), pt > 0 {
                st.prefillTps = pt
            }
            if let gt = doubleValue(matchedModelDict?["gen_tps"] ?? matchedModelDict?["generation_tps"] ?? act["gen_tps"] ?? act["generation_tps"] ?? act["decode_tps"]), gt > 0 {
                st.genTps = gt
            }

            if let upMs = doubleValue(act["uptime_ms"]) {
                st.uptimeMs = upMs
            } else if let upSec = doubleValue(act["uptime_seconds"] ?? act["uptime"]) {
                st.uptimeMs = upSec * 1000.0
            }
        } else {
            st.active = 0
            st.waiting = 0
            st.liveTps = 0
            st.liveCount = 0
            st.liveTpsAvg = 0
        }

        // 解析 /admin/api/stats?scope=session
        if let stResp = statsResp, (200..<300).contains(stResp.statusCode),
           let root = stResp.json as? [String: Any] {
            let stats = (root["stats"] as? [String: Any])
                ?? (root["session"] as? [String: Any])
                ?? (root["summary"] as? [String: Any])
                ?? root

            let rawCached = doubleValue(
                stats["total_cached_tokens"] ?? stats["cached_tokens"] ?? stats["prompt_cache_hit_tokens"] ?? stats["cache_read_tokens"] ?? stats["cached_prompt_tokens"]
            ) ?? 0
            let rawPrompt = doubleValue(
                stats["total_prompt_tokens"] ?? stats["prompt_tokens"] ?? stats["input_tokens"]
            ) ?? 0
            let rawUncached = doubleValue(
                stats["uncached_prompt_tokens"] ?? stats["uncached_tokens"]
            ) ?? max(0, rawPrompt - rawCached)
            let rawOutput = doubleValue(
                stats["total_completion_tokens"] ?? stats["completion_tokens"] ?? stats["output_tokens"] ?? stats["generated_tokens"]
            ) ?? 0
            let rawTotal = doubleValue(
                stats["total_tokens_served"] ?? stats["total_tokens"]
            ) ?? (rawUncached + rawCached + rawOutput)

            let agg = nextTracker.update(
                rawUncached: rawUncached,
                rawCached: rawCached,
                rawOutput: rawOutput,
                rawTotal: rawTotal
            )
            st.sessTotal = agg.total
            st.sessUncached = agg.uncached
            st.sessCached = agg.cached
            st.sessOutput = agg.output

            if let eff = doubleValue(stats["cache_efficiency"]) {
                st.cachePct = eff
            }

            let promptTotal = agg.uncached + agg.cached
            if promptTotal > 0 {
                st.sessHitPct = (agg.cached / promptTotal) * 100.0
            } else if let eff = st.cachePct {
                st.sessHitPct = eff
            } else if let hitRate = doubleValue(stats["cache_hit_rate"] ?? stats["hit_rate"]) {
                st.sessHitPct = hitRate <= 1.0 ? hitRate * 100.0 : hitRate
            }

            if let pt = doubleValue(stats["avg_prefill_tps"] ?? stats["prefill_tps"] ?? stats["prompt_tps"]), pt > 0 {
                st.prefillTps = pt
            }
            if let gt = doubleValue(stats["avg_generation_tps"] ?? stats["avg_gen_tps"] ?? stats["generation_tps"] ?? stats["gen_tps"] ?? stats["decode_tps"]), gt > 0 {
                st.genTps = gt
            }
            if let upMs = doubleValue(stats["uptime_ms"]), upMs > 0 {
                st.uptimeMs = upMs
            } else if let upSec = doubleValue(stats["uptime_seconds"] ?? stats["uptime"]), upSec > 0 {
                st.uptimeMs = upSec * 1000.0
            }
        }

        if st.status != .loaded {
            st.active = 0
            st.waiting = 0
            st.liveTps = 0
            st.liveCount = 0
            st.liveTpsAvg = 0
        }

        // 解析 oMLX 日志中的 MTP / DFlash / DSpark 接受率
        if let logPath = inst.logPath, !logPath.isEmpty, st.status == .loaded {
            let parsedSpec = parseSpecAcceptance(logPath: logPath)
            if let acc = parsedSpec.acceptPct { st.mtpAccept = acc }
            if let tok = parsedSpec.avgTok { st.mtpTok = tok }
            if st.specType == nil, let detected = parsedSpec.specType {
                st.specType = detected
            }
        }

        st.memHistory = appendHistory(st.memHistory, value: st.memoryGb)
        st.tpsHistory = appendHistory(st.tpsHistory, value: st.liveTps)
        st.prefillHistory = appendHistory(st.prefillHistory, value: st.status == .loaded ? st.prefillTps : 0)
        st.mtpHistory = appendHistory(st.mtpHistory, value: st.status == .loaded ? (st.mtpAccept ?? 0) : 0)

        return (st, nextTracker, nextAcc, newCacheEntry, resolvedSpec)
    }

    // MARK: - llama.cpp 轮询

    private static func pollLlamaInstance(
        _ inst: ModelInstance,
        previous: InstanceRuntimeState,
        tracker: LlamaLogTracker,
        liveAcc: LiveTpsAccumulator
    ) async -> (
        state: InstanceRuntimeState,
        tracker: LlamaLogTracker,
        liveAcc: LiveTpsAccumulator
    ) {
        let base = inst.baseURLString
        let key = inst.effectiveApiKey

        async let healthReq = httpJSON(method: "GET", urlString: "\(base)/health", apiKey: key, body: nil, timeout: 2.5)
        async let modelsReq = httpJSON(method: "GET", urlString: "\(base)/v1/models", apiKey: key, body: nil, timeout: 2.5)
        let (healthResp, modelsResp) = await (healthReq, modelsReq)

        var st = previous
        var nextTracker = tracker
        var nextAcc = liveAcc

        if healthResp == nil && modelsResp == nil {
            st.status = .offline
            st.memoryGb = 0
            st.active = 0
            st.waiting = 0
            st.liveTps = 0
            st.memHistory = appendHistory(st.memHistory, value: 0)
            st.tpsHistory = appendHistory(st.tpsHistory, value: 0)
            st.prefillHistory = appendHistory(st.prefillHistory, value: 0)
            st.mtpHistory = appendHistory(st.mtpHistory, value: 0)
            return (st, nextTracker, nextAcc)
        }

        if let h = healthResp, h.statusCode == 503 {
            st.status = .loading
        } else if let h = healthResp, (200..<300).contains(h.statusCode) {
            if let dict = h.json as? [String: Any],
               let statusStr = dict["status"] as? String,
               statusStr.lowercased().contains("loading") {
                st.status = .loading
            } else {
                st.status = .loaded
            }
        } else if let m = modelsResp, (200..<300).contains(m.statusCode) {
            st.status = .loaded
        } else {
            st.status = .other
        }

        // 若 /v1/models 返回模型列表，校验是否为当前实例
        if st.status == .loaded, let m = modelsResp, (200..<300).contains(m.statusCode),
           let dict = m.json as? [String: Any],
           let dataArr = dict["data"] as? [[String: Any]], !dataArr.isEmpty {
            let ids = dataArr.compactMap { $0["id"] as? String }
            let matched = ids.contains { id in
                id == inst.modelId || id.hasSuffix("/\(inst.modelId)") || id.localizedCaseInsensitiveContains(inst.modelId)
            }
            if !matched && !ids.isEmpty {
                st.status = .other
            }
        }

        // 增量解析 llama.cpp 日志中的 prompt eval time 和 eval time
        var hadNewDecode = false
        if let logPath = inst.logPath, !logPath.isEmpty {
            hadNewDecode = parseLlamaLogIncremental(path: logPath, tracker: &nextTracker)
        }

        st.prefillTps = nextTracker.lastPrefillTps
        st.genTps = nextTracker.lastDecodeTps
        st.sessUncached = nextTracker.promptTokens
        st.sessOutput = nextTracker.genTokens
        st.sessTotal = nextTracker.promptTokens + nextTracker.genTokens

        if st.status == .loaded {
            if hadNewDecode && nextTracker.lastDecodeTps > 0 {
                st.liveTps = nextTracker.lastDecodeTps
                nextAcc.sum += nextTracker.lastDecodeTps
                nextAcc.count += 1
                st.liveCount = nextAcc.count
                st.liveTpsAvg = nextAcc.sum / Double(nextAcc.count)
            } else if let lastAt = nextTracker.lastActivityAt, Date().timeIntervalSince(lastAt) < 12 {
                st.liveTps = nextTracker.lastDecodeTps
            } else {
                st.liveTps = 0
            }

            // 通过监听端口查询进程 RSS 作为内存占用估算
            if let rssGb = await processMemoryGbForPort(inst.port) {
                st.memoryGb = rssGb
            }
        } else {
            st.liveTps = 0
            if st.status != .loading {
                st.memoryGb = 0
            }
        }

        st.memHistory = appendHistory(st.memHistory, value: st.memoryGb)
        st.tpsHistory = appendHistory(st.tpsHistory, value: st.liveTps)
        st.prefillHistory = appendHistory(st.prefillHistory, value: st.status == .loaded ? st.prefillTps : 0)
        st.mtpHistory = appendHistory(st.mtpHistory, value: st.status == .loaded ? (st.mtpAccept ?? 0) : 0)

        return (st, nextTracker, nextAcc)
    }

    // MARK: - 日志解析辅助

    private static func parseLlamaLogIncremental(path: String, tracker: inout LlamaLogTracker) -> Bool {
        guard let fh = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? fh.close() }

        let fileSize = (try? fh.seekToEnd()) ?? 0
        if fileSize < tracker.fileOffset {
            // 日志文件被轮转或截断，重置偏移量
            tracker.fileOffset = 0
        }
        guard fileSize > tracker.fileOffset else { return false }

        // 单次最多读取 2MB 尾部，避免超大历史日志阻塞
        let readStart: UInt64
        if tracker.fileOffset == 0 && fileSize > 2 * 1024 * 1024 {
            readStart = fileSize - 2 * 1024 * 1024
        } else {
            readStart = tracker.fileOffset
        }

        try? fh.seek(toOffset: readStart)
        let data = fh.readDataToEndOfFile()
        tracker.fileOffset = fileSize

        guard let text = String(data: data, encoding: .utf8), !text.isEmpty else { return false }

        var hadNewDecode = false
        let promptRegex = try? NSRegularExpression(
            pattern: #"prompt eval time\s*=\s*[\d.]+\s*ms\s*/\s*(\d+)\s*tokens.*?([\d.]+)\s*tokens per second"#,
            options: [.caseInsensitive]
        )
        let evalRegex = try? NSRegularExpression(
            pattern: #"(?<!prompt\s)eval time\s*=\s*[\d.]+\s*ms\s*/\s*(\d+)\s*(?:runs|tokens).*?([\d.]+)\s*tokens per second"#,
            options: [.caseInsensitive]
        )

        for line in text.components(separatedBy: .newlines) {
            let nsRange = NSRange(line.startIndex..., in: line)
            if let m = promptRegex?.firstMatch(in: line, range: nsRange),
               m.numberOfRanges >= 3,
               let rTok = Range(m.range(at: 1), in: line),
               let rTps = Range(m.range(at: 2), in: line),
               let toks = Double(line[rTok]),
               let tps = Double(line[rTps]) {
                tracker.promptTokens += toks
                tracker.lastPrefillTps = tps
                tracker.lastActivityAt = Date()
            } else if let m = evalRegex?.firstMatch(in: line, range: nsRange),
                      m.numberOfRanges >= 3,
                      let rTok = Range(m.range(at: 1), in: line),
                      let rTps = Range(m.range(at: 2), in: line),
                      let toks = Double(line[rTok]),
                      let tps = Double(line[rTps]) {
                tracker.genTokens += toks
                tracker.lastDecodeTps = tps
                tracker.lastActivityAt = Date()
                hadNewDecode = true
            }
        }

        return hadNewDecode
    }

    private static func parseSpecAcceptance(logPath: String) -> (specType: String?, acceptPct: Double?, avgTok: Double?) {
        let tail = SystemMonitor.tailFile(logPath, lines: 150)
        guard !tail.isEmpty else { return (nil, nil, nil) }

        var detectedType: String? = nil
        var acceptPct: Double? = nil
        var avgTok: Double? = nil

        // 优先匹配分数格式：accept=4133/4798 (86.1%) 或 accepted=123/456
        let fracRegex = try? NSRegularExpression(
            pattern: #"accept(?:ed)?\s*[=:]\s*(\d+)\s*/\s*(\d+)"#,
            options: [.caseInsensitive]
        )
        // 再匹配纯百分比/小数格式（排除紧跟 / 的分数分子）
        let rateRegex = try? NSRegularExpression(
            pattern: #"accept(?:ance)?[_\s]*(?:rate)?\s*[=:]\s*([\d.]+)\s*(%)?(?!\s*/)"#,
            options: [.caseInsensitive]
        )
        // 匹配 tok/cycle=2.65 或 avg_accepted=2.65 或 2.65 tok/step
        let tokRegex = try? NSRegularExpression(
            pattern: #"(?:tok(?:ens?)?/cyc(?:le)?\s*[=:]\s*([\d.]+)|avg[_\s]*(?:accepted|tok(?:ens?)?)\s*[=:]\s*([\d.]+)|([\d.]+)\s*tok(?:ens?)?/(?:step|cyc(?:le)?))"#,
            options: [.caseInsensitive]
        )

        // 从后往前扫，取最新一条匹配记录
        for line in tail.components(separatedBy: .newlines).reversed() {
            let lower = line.lowercased()
            guard lower.contains("mtp") || lower.contains("dflash") || lower.contains("dspark") || lower.contains("accept") else {
                continue
            }
            let nsRange = NSRange(line.startIndex..., in: line)

            if detectedType == nil {
                if lower.contains("dspark") { detectedType = "DSpark" }
                else if lower.contains("dflash") { detectedType = "DFlash" }
                else if lower.contains("mtp") { detectedType = "MTP" }
            }

            if acceptPct == nil {
                if let m = fracRegex?.firstMatch(in: line, range: nsRange),
                   m.numberOfRanges >= 3,
                   let rNum = Range(m.range(at: 1), in: line),
                   let rDen = Range(m.range(at: 2), in: line),
                   let num = Double(line[rNum]),
                   let den = Double(line[rDen]), den > 0 {
                    acceptPct = (num / den) * 100.0
                } else if let m = rateRegex?.firstMatch(in: line, range: nsRange),
                          m.numberOfRanges >= 2,
                          let rVal = Range(m.range(at: 1), in: line),
                          let val = Double(line[rVal]) {
                    let hasPercent = m.numberOfRanges >= 3 && m.range(at: 2).location != NSNotFound
                    let pct = (!hasPercent && val <= 1.0) ? (val * 100.0) : val
                    if pct <= 100.0 {
                        acceptPct = pct
                    }
                }
            }

            if avgTok == nil, let m = tokRegex?.firstMatch(in: line, range: nsRange) {
                for idx in 1..<m.numberOfRanges {
                    if m.range(at: idx).location != NSNotFound, let r = Range(m.range(at: idx), in: line) {
                        avgTok = Double(line[r])
                        break
                    }
                }
            }

            if acceptPct != nil && avgTok != nil { break }
        }

        return (detectedType, acceptPct, avgTok)
    }

    private static func processMemoryGbForPort(_ port: Int) async -> Double? {
        let out = await ShellRunner.run("/usr/sbin/lsof", args: ["-tiTCP:\(port)", "-sTCP:LISTEN"])
        guard let pidStr = out.split(whereSeparator: { $0.isWhitespace }).first.map(String.init), !pidStr.isEmpty else {
            return nil
        }
        let psOut = await ShellRunner.run("/bin/ps", args: ["-o", "rss=", "-p", pidStr])
        guard let kb = Double(psOut.trimmingCharacters(in: .whitespacesAndNewlines)), kb > 0 else {
            return nil
        }
        return (kb * 1024.0) / 1e9
    }

    // MARK: - 网络与数据解析辅助

    private static func httpJSON(
        method: String,
        urlString: String,
        apiKey: String,
        body: [String: Any]?,
        timeout: TimeInterval
    ) async -> (statusCode: Int, json: Any?)? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = method
        if !apiKey.isEmpty {
            req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            guard let http = response as? HTTPURLResponse else { return nil }
            let parsed = data.isEmpty ? nil : (try? JSONSerialization.jsonObject(with: data))
            return (http.statusCode, parsed)
        } catch {
            return nil
        }
    }

    private static func encodePathSegment(_ segment: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/")
        return segment.addingPercentEncoding(withAllowedCharacters: allowed) ?? segment
    }

    private static func appendHistory(_ history: [Double], value: Double) -> [Double] {
        var next = history
        next.append(value)
        if next.count > maxHistoryPoints {
            next.removeFirst(next.count - maxHistoryPoints)
        }
        return next
    }

    private static func doubleValue(_ any: Any?) -> Double? {
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s) }
        return nil
    }

    private static func intValue(_ any: Any?) -> Int? {
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s) }
        return nil
    }

    private static func boolValue(_ any: Any?) -> Bool {
        if let b = any as? Bool { return b }
        if let n = any as? NSNumber { return n.boolValue }
        if let s = any as? String { return s.lowercased() == "true" || s == "1" }
        return false
    }

    /// 兼容字节数或 GB 数值的显存字段解析
    private static func parseGb(_ any: Any?) -> Double? {
        guard let v = doubleValue(any), v >= 0 else { return nil }
        if v > 1_000_000 {
            return v / 1e9
        }
        return v
    }
}
