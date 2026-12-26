import Foundation

// MARK: - 持久化配置模型

struct RegisteredModel: Codable, Hashable, Identifiable {
    var id: String { path }
    var path: String
    var addedAt: Double?
}

struct ModelInstance: Codable, Identifiable, Hashable {
    var id: String { key }
    var key: String
    var name: String
    var desc: String?
    var host: String?
    var port: Int
    var apiKey: String?
    var modelId: String
    var modelPath: String?
    var runner: String? // "omlx" | "llamacpp"
    var start: [String]?
    var cacheDir: String?
    var cacheMaxGb: Int?
    var logPath: String?
    var stateDir: String?
    var configured: Bool?

    var effectiveRunner: String {
        runner ?? "omlx"
    }

    var isLlama: Bool {
        effectiveRunner == "llamacpp"
    }

    var effectiveHost: String {
        if let h = host, !h.isEmpty { return h }
        if let args = start, let idx = args.firstIndex(of: "--host"), idx + 1 < args.count {
            return args[idx + 1]
        }
        return "127.0.0.1"
    }

    var connectHost: String {
        let h = effectiveHost
        return (h == "0.0.0.0" || h == "::") ? "127.0.0.1" : h
    }

    var effectiveApiKey: String {
        if let k = apiKey, !k.isEmpty { return k }
        if let args = start, let idx = args.firstIndex(of: "--api-key"), idx + 1 < args.count {
            return args[idx + 1]
        }
        return "omlx-local-key"
    }

    var baseURLString: String {
        "http://\(connectHost):\(port)"
    }

    var effectiveStateDir: String? {
        if let stateDir, !stateDir.isEmpty { return stateDir }
        guard let logPath, !logPath.isEmpty else { return nil }
        return URL(fileURLWithPath: logPath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .path
    }
}

struct AppConfig: Codable {
    var autoDiscover: Bool?
    var modelDirs: [String]?
    var registeredModels: [RegisteredModel]?
    var cacheRoot: String?
    var defaultCacheGb: Int?
    var maxContext: Int?
    var llamaContext: Int?
    var llamaBin: String?
    var omlxBin: String?
    var llamaVerbosity: Int?
    var defaultApiKey: String?
    var instances: [ModelInstance]

    static func defaultConfig() -> AppConfig {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return AppConfig(
            autoDiscover: true,
            modelDirs: ["\(home)/models"],
            registeredModels: [],
            cacheRoot: "\(home)/.local-model-manager/cache",
            defaultCacheGb: 80,
            maxContext: 131072,
            llamaContext: 32768,
            llamaBin: nil,
            omlxBin: nil,
            llamaVerbosity: 4,
            defaultApiKey: "omlx-local-key",
            instances: []
        )
    }
}

// MARK: - 扫描到的本地模型元信息

struct DiscoveredModel: Identifiable, Hashable {
    var id: String { path }
    var name: String
    var path: String
    var format: String // MLX / HF / GGUF
    var arch: String
    var quant: String
    var paramsB: Double?
    var loader: String // oMLX / llama.cpp
    var isLLM: Bool

    var summaryText: String {
        var parts: [String] = []
        if let p = paramsB, p > 0 {
            parts.append("≈\(Int(p.rounded()))B")
        }
        if !quant.isEmpty { parts.append(quant) }
        if !format.isEmpty { parts.append(format) }
        if !loader.isEmpty { parts.append(loader) }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }
}

// MARK: - 实例可调参数

struct SpecHeadInfo: Hashable {
    var type: String?
    var supported: Bool
    var reason: String
}

struct InstanceEditableSettings: Hashable {
    var key: String
    var runner: String
    var name: String
    var port: Int
    var host: String
    var apiKey: String
    var context: Int?
    var maxTokens: Int?
    var concurrency: Int?
    var cacheMaxGb: Int?
    var specEnabled: Bool
    var specType: String?
    var specSupported: Bool
    var specReason: String
    var logLevel: String
    var startArgs: [String]

    // oMLX model_settings.json 实用字段
    var turboquantKvEnabled: Bool = false
    var turboquantKvBits: Double = 4.0
    var turboquantSkipLast: Bool = true
    var activationFp16Enabled: Bool = false
    var mtpFixedDepth: Int = 2
    var specprefillEnabled: Bool = false
    var thinkingBudgetEnabled: Bool = false
    var guidedGrammarEnabled: Bool = false
    var moeExpertOffloadEnabled: Bool = false
    var moeExpertOffloadResidentFraction: Double = 0.25
    var trustRemoteCode: Bool = true
    var forceSampling: Bool = false

    // 通用默认采样参数（oMLX 写入 model_settings.json，llama.cpp 写入 CLI 参数）
    var temperature: Double? = nil
    var topP: Double? = nil
    var topK: Int? = nil
    var repeatPenalty: Double? = nil

    // llama.cpp 实用硬件与性能字段
    var flashAttention: Bool = true
    var cacheTypeK: String = "f16"
    var cacheTypeV: String = "f16"
    var gpuLayers: Int? = 999
    var threads: Int? = nil
    var batchSize: Int? = nil
    var mlock: Bool = false
    var jinja: Bool = true
}

// MARK: - 运行时监控状态

enum InstanceStatus: String, Hashable {
    case loaded
    case loading
    case ready
    case other
    case idleForeign = "idle-foreign"
    case offline

    var label: String {
        switch self {
        case .loaded: return "运行中"
        case .loading: return "加载中"
        case .ready: return "模型未加载"
        case .other: return "端口被占用"
        case .idleForeign: return "端口空闲"
        case .offline: return "服务未启动"
        }
    }

    var sortRank: Int {
        switch self {
        case .loaded: return 0
        case .loading: return 1
        case .ready: return 2
        case .other: return 3
        case .idleForeign: return 4
        case .offline: return 5
        }
    }

    var canStart: Bool {
        self == .offline || self == .ready || self == .idleForeign
    }
}

struct InstanceRuntimeState: Hashable {
    var status: InstanceStatus = .offline
    var memoryGb: Double = 0
    var ceilingGb: Double = 0
    var active: Int = 0
    var waiting: Int = 0
    var liveTps: Double = 0
    var liveTpsAvg: Double = 0
    var liveCount: Int = 0
    var prefillTps: Double = 0
    var genTps: Double = 0
    var cacheUsedGb: Double = 0
    var cacheMaxGb: Int = 0
    var cachePct: Double? = nil
    var specType: String? = nil
    var mtpAccept: Double? = nil
    var mtpTok: Double? = nil
    var uptimeMs: Double = 0
    var sessTotal: Double = 0
    var sessUncached: Double = 0
    var sessCached: Double = 0
    var sessOutput: Double = 0
    var sessHitPct: Double? = nil
    var memHistory: [Double] = []
    var tpsHistory: [Double] = []
    var prefillHistory: [Double] = []
    var mtpHistory: [Double] = []
}

// MARK: - 系统监控

struct DiskSpaceInfo: Identifiable, Hashable {
    var id: String { path }
    var path: String
    var freeGb: Double
    var totalGb: Double
}

struct SystemMemoryInfo: Hashable {
    var totalGb: Double = 0
    var wiredGb: Double = 0
    var freeGb: Double = 0
    var compressedGb: Double = 0
    var swapUsedGb: Double = 0
    var metalCapGb: Double = 0
    var wiredLimitMb: Double = 0
    var disks: [DiskSpaceInfo] = []

    var headroomGb: Double {
        max(0, metalCapGb - wiredGb)
    }
}

// MARK: - UI 偏好

enum LayoutMode: String, CaseIterable, Identifiable {
    case cards = "cards"
    case compact = "compact"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .cards: return "大卡片"
        case .compact: return "缩略"
        }
    }
}

enum ThemeMode: String, CaseIterable, Identifiable {
    case auto = "auto"
    case light = "light"
    case dark = "dark"

    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
}

// MARK: - 格式化工具

enum Formatters {
    static func tok(_ n: Double) -> String {
        if n >= 1e6 { return String(format: "%.2fM", n / 1e6) }
        if n >= 1e3 { return String(format: "%.1fK", n / 1e3) }
        return "\(Int(n.rounded()))"
    }

    static func duration(_ ms: Double) -> String {
        let s = max(0, Int(ms / 1000))
        let h = s / 3600
        let m = (s % 3600) / 60
        if h > 0 { return "\(h)h\(m)m" }
        if m > 0 { return "\(m)m\(s % 60)s" }
        return "\(s % 60)s"
    }

    static func gb(_ n: Double) -> String {
        String(format: "%.1f", n)
    }
}
