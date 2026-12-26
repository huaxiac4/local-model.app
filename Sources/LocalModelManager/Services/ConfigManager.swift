import Foundation

enum ConfigError: LocalizedError {
    case notFound(String)
    case invalidPath(String)
    case notLLM
    case alreadyConfigured
    case noFreePort
    case invalidParameter(String)

    var errorDescription: String? {
        switch self {
        case .notFound(let msg): return msg
        case .invalidPath(let msg): return msg
        case .notLLM: return "本模型不是 LLM（大语言模型），请重新选择正确的模型"
        case .alreadyConfigured: return "该模型已配置过实例"
        case .noFreePort: return "未找到可用空闲端口"
        case .invalidParameter(let msg): return msg
        }
    }
}

enum ConfigManager {
    static var homeDir: String {
        FileManager.default.homeDirectoryForCurrentUser.path
    }

    static var appSupportDir: String {
        "\(homeDir)/.local-model-manager"
    }

    static var configPath: String {
        "\(appSupportDir)/config.json"
    }

    static var dshConfigPath: String {
        "\(homeDir)/.dsh/model-manager.json"
    }

    static var defaultLogsDir: String {
        "\(appSupportDir)/logs"
    }

    static func loadOrMigrate() -> (config: AppConfig, migratedFromDsh: Bool) {
        let fm = FileManager.default
        if fm.fileExists(atPath: configPath), let cfg = readConfig(at: configPath) {
            return (mergeAutoDiscovered(cfg), false)
        }
        if fm.fileExists(atPath: dshConfigPath), let dshCfg = readConfig(at: dshConfigPath) {
            let merged = mergeAutoDiscovered(dshCfg)
            save(merged)
            return (merged, true)
        }
        let def = mergeAutoDiscovered(AppConfig.defaultConfig())
        save(def)
        return (def, false)
    }

    static func importFromDsh(into current: AppConfig) -> (config: AppConfig, addedCount: Int) {
        guard let dshCfg = readConfig(at: dshConfigPath) else {
            return (current, 0)
        }
        var updated = current
        var added = 0
        for d in dshCfg.modelDirs ?? [] {
            var dirs = updated.modelDirs ?? []
            if !dirs.contains(d) {
                dirs.append(d)
                updated.modelDirs = dirs
            }
        }
        for inst in dshCfg.instances {
            if !updated.instances.contains(where: { $0.key == inst.key || $0.modelId == inst.modelId }) {
                updated.instances.append(inst)
                added += 1
            }
        }
        save(updated)
        return (updated, added)
    }

    static func readConfig(at path: String) -> AppConfig? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return nil }
        return try? JSONDecoder().decode(AppConfig.self, from: data)
    }

    static func save(_ config: AppConfig) {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: appSupportDir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(config) {
            try? data.write(to: URL(fileURLWithPath: configPath), options: .atomic)
        }
    }

    static func mergeAutoDiscovered(_ config: AppConfig) -> AppConfig {
        var cfg = config
        guard cfg.autoDiscover != false else { return cfg }
        let discovered = discoverOmlxInstances()
        for inst in discovered {
            if !cfg.instances.contains(where: { $0.modelId == inst.modelId }) {
                cfg.instances.append(inst)
            }
        }
        return cfg
    }

    static func discoverOmlxInstances() -> [ModelInstance] {
        let dir = "\(homeDir)/omlx-instances"
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return [] }
        var out: [ModelInstance] = []
        for file in names where file.hasSuffix(".json") {
            let full = (dir as NSString).appendingPathComponent(file)
            guard let json = ModelScanner.readJSON(full),
                  let modelId = json["model_id"] as? String, !modelId.isEmpty else { continue }
            let slug = slugify(modelId)
            let state = "\(dir)/\(slug)/state"
            let maxStr = json["paged_ssd_cache_max_size"] as? String ?? ""
            let maxGb = Int(maxStr.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()) ?? 0
            out.append(ModelInstance(
                key: (json["key"] as? String) ?? slug,
                name: (json["display"] as? String) ?? modelId,
                desc: json["desc"] as? String,
                host: "127.0.0.1",
                port: (json["port_hint"] as? Int) ?? 8000,
                apiKey: "omlx-local-key",
                modelId: modelId,
                modelPath: nil,
                runner: "omlx",
                start: json["start"] as? [String],
                cacheDir: json["paged_ssd_cache_dir"] as? String,
                cacheMaxGb: maxGb,
                logPath: "\(state)/logs/server.log",
                stateDir: state,
                configured: true
            ))
        }
        return out
    }

    static func slugify(_ name: String) -> String {
        let replaced = name.replacingOccurrences(of: #"[^A-Za-z0-9._-]+"#, with: "-", options: .regularExpression)
        let collapsed = replaced.replacingOccurrences(of: #"-+"#, with: "-", options: .regularExpression)
        return collapsed.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    static func omlxBin(config: AppConfig) -> String {
        if let bin = config.omlxBin, !bin.isEmpty { return bin }
        let candidates = [
            "\(homeDir)/venvs/omlx-ds41/bin/omlx",
            "\(homeDir)/venvs/omlx/bin/omlx",
            "/opt/homebrew/bin/omlx",
            "/usr/local/bin/omlx"
        ]
        for c in candidates where FileManager.default.fileExists(atPath: c) {
            return c
        }
        return "omlx"
    }

    static func llamaBin(config: AppConfig) -> String {
        if let bin = config.llamaBin, !bin.isEmpty { return bin }
        let candidates = [
            "/opt/homebrew/bin/llama-server",
            "/usr/local/bin/llama-server",
            "\(homeDir)/llama.cpp/build/bin/llama-server"
        ]
        for c in candidates where FileManager.default.fileExists(atPath: c) {
            return c
        }
        return "llama-server"
    }

    // MARK: - 一键创建实例

    static func configureInstance(modelPath rawPath: String, preferredPort: Int = 0, config: inout AppConfig) throws -> ModelInstance {
        let modelPath = URL(fileURLWithPath: rawPath).standardizedFileURL.path
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: modelPath, isDirectory: &isDir) else {
            throw ConfigError.notFound("模型路径不存在：\(modelPath)")
        }

        let isGguf = !isDir.boolValue && modelPath.lowercased().hasSuffix(".gguf")
        let cfgFile = (modelPath as NSString).appendingPathComponent("config.json")
        let hasCfg = isDir.boolValue && fm.fileExists(atPath: cfgFile)

        guard isGguf || hasCfg else {
            throw ConfigError.invalidPath("请选择包含 config.json 的模型目录或 .gguf 文件")
        }

        if hasCfg, let json = ModelScanner.readJSON(cfgFile), !ModelScanner.isLLMConfig(json) {
            throw ConfigError.notLLM
        }
        if isGguf, !ModelScanner.isLLMGgufName((modelPath as NSString).lastPathComponent) {
            throw ConfigError.notLLM
        }
        if config.instances.contains(where: { $0.modelPath == modelPath }) {
            throw ConfigError.alreadyConfigured
        }

        let fileName = (modelPath as NSString).lastPathComponent
        let base = isGguf
            ? fileName.replacingOccurrences(of: #"\.gguf$"#, with: "", options: [.regularExpression, .caseInsensitive])
            : fileName

        var key = slugify(base)
        var suffix = 2
        while config.instances.contains(where: { $0.key == key }) {
            key = "\(slugify(base))-\(suffix)"
            suffix += 1
        }

        let usedPorts = Set(config.instances.map(\.port))
        guard let port = SystemMonitor.pickFreePort(preferred: preferredPort > 0 ? preferredPort : 8002, used: usedPorts) else {
            throw ConfigError.noFreePort
        }

        let apiKey = config.defaultApiKey ?? "omlx-local-key"
        let cacheRoot = config.cacheRoot ?? "\(appSupportDir)/cache"
        let cacheDir = (cacheRoot as NSString).appendingPathComponent(key)
        try fm.createDirectory(atPath: defaultLogsDir, withIntermediateDirectories: true)

        let inst: ModelInstance
        if isGguf {
            let ctxLen = config.llamaContext ?? 32768
            let verbosity = config.llamaVerbosity ?? 4
            let logPath = (defaultLogsDir as NSString).appendingPathComponent("\(key).log")
            let cmd = [
                llamaBin(config: config),
                "-m", modelPath,
                "--host", "127.0.0.1",
                "--port", "\(port)",
                "--alias", base,
                "-c", "\(ctxLen)",
                "-ngl", "999",
                "--parallel", "2",
                "-lv", "\(verbosity)",
                "--api-key", apiKey,
                "--jinja"
            ]
            inst = ModelInstance(
                key: key, name: base, desc: nil, host: "127.0.0.1", port: port, apiKey: apiKey,
                modelId: base, modelPath: modelPath, runner: "llamacpp", start: cmd,
                cacheDir: nil, cacheMaxGb: 0, logPath: logPath, stateDir: nil, configured: true
            )
        } else {
            let nativeCtx = ModelScanner.nativeContext(cfgFile)
            let maxCtx = config.maxContext ?? 131072
            let ctxLen = nativeCtx > 0 ? min(nativeCtx, maxCtx) : maxCtx
            let capGb = config.defaultCacheGb ?? 80
            let spec = ModelScanner.detectSpecHead(modelPath: modelPath)

            try fm.createDirectory(atPath: cacheDir, withIntermediateDirectories: true)
            let instDir = "\(homeDir)/omlx-instances/\(key)"
            let stateDir = "\(instDir)/state"
            let modelsDir = "\(instDir)/models"
            try fm.createDirectory(atPath: stateDir, withIntermediateDirectories: true)
            try fm.createDirectory(atPath: modelsDir, withIntermediateDirectories: true)

            let link = (modelsDir as NSString).appendingPathComponent(base)
            if !fm.fileExists(atPath: link) {
                try fm.createSymbolicLink(atPath: link, withDestinationPath: modelPath)
            }

            let modelSettings: [String: Any] = [
                "version": 1,
                "models": [
                    base: [
                        "max_context_window": ctxLen,
                        "max_tokens": 8192,
                        "mtp_enabled": spec.supported
                    ]
                ]
            ]
            if let data = try? JSONSerialization.data(withJSONObject: modelSettings, options: [.prettyPrinted]) {
                try? data.write(to: URL(fileURLWithPath: "\(stateDir)/model_settings.json"))
            }

            let cmd = [
                omlxBin(config: config),
                "serve",
                "--model-dir", modelsDir,
                "--base-path", stateDir,
                "--host", "127.0.0.1",
                "--port", "\(port)",
                "--api-key", apiKey,
                "--max-concurrent-requests", "2",
                "--paged-ssd-cache-dir", cacheDir,
                "--paged-ssd-cache-max-size", "\(capGb)GB",
                "--log-level", "info"
            ]
            inst = ModelInstance(
                key: key, name: base, desc: nil, host: "127.0.0.1", port: port, apiKey: apiKey,
                modelId: base, modelPath: modelPath, runner: "omlx", start: cmd,
                cacheDir: cacheDir, cacheMaxGb: capGb, logPath: "\(stateDir)/logs/server.log",
                stateDir: stateDir, configured: true
            )
        }

        config.instances.append(inst)
        save(config)
        return inst
    }

    // MARK: - 端口辅助

    static func pickNextFreePort(excluding used: Set<Int>, startingAt: Int = 8002) -> Int? {
        SystemMonitor.pickFreePort(preferred: startingAt, used: used)
    }

    // MARK: - 完整参数读写

    static func readModelSettingsJSON(for inst: ModelInstance) -> [String: Any]? {
        guard let stateDir = inst.effectiveStateDir else { return nil }
        let path = (stateDir as NSString).appendingPathComponent("model_settings.json")
        guard let root = ModelScanner.readJSON(path),
              let models = root["models"] as? [String: Any],
              let m = models[inst.modelId] as? [String: Any] else { return nil }
        return m
    }

    static func readEditableSettings(for inst: ModelInstance) -> InstanceEditableSettings {
        let args = inst.start ?? []
        let conc = readConcurrency(inst)

        if inst.isLlama {
            let ctx = argValue(in: args, flag: "-c").flatMap(Int.init)
                ?? argValue(in: args, flag: "--ctx-size").flatMap(Int.init)
            let lv = argValue(in: args, flag: "-lv")
                ?? argValue(in: args, flag: "--log-verbosity")
                ?? "4"
            let flashAttn = readFlashAttention(in: args)
            let cacheTypeK = argValue(in: args, flag: "--cache-type-k")
                ?? argValue(in: args, flag: "-ctk")
                ?? "f16"
            let cacheTypeV = argValue(in: args, flag: "--cache-type-v")
                ?? argValue(in: args, flag: "-ctv")
                ?? "f16"
            let gpuLayers = argValue(in: args, flag: "-ngl").flatMap(Int.init)
                ?? argValue(in: args, flag: "--n-gpu-layers").flatMap(Int.init)
            let threads = argValue(in: args, flag: "-t").flatMap(Int.init)
                ?? argValue(in: args, flag: "--threads").flatMap(Int.init)
            let batchSize = argValue(in: args, flag: "-b").flatMap(Int.init)
                ?? argValue(in: args, flag: "--batch-size").flatMap(Int.init)
            let mlock = args.contains("--mlock")
            let jinja = args.contains("--jinja")
            let temperature = argValue(in: args, flag: "--temp").flatMap(Double.init)
            let topP = argValue(in: args, flag: "--top-p").flatMap(Double.init)
            let topK = argValue(in: args, flag: "--top-k").flatMap(Int.init)
            let repeatPenalty = argValue(in: args, flag: "--repeat-penalty").flatMap(Double.init)

            return InstanceEditableSettings(
                key: inst.key,
                runner: "llamacpp",
                name: inst.name,
                port: inst.port,
                host: inst.effectiveHost,
                apiKey: inst.effectiveApiKey,
                context: ctx,
                maxTokens: nil,
                concurrency: conc,
                cacheMaxGb: nil,
                specEnabled: false,
                specType: nil,
                specSupported: false,
                specReason: "llama.cpp 不使用 oMLX 推测配置",
                logLevel: lv,
                startArgs: args,
                temperature: temperature,
                topP: topP,
                topK: topK,
                repeatPenalty: repeatPenalty,
                flashAttention: flashAttn,
                cacheTypeK: cacheTypeK,
                cacheTypeV: cacheTypeV,
                gpuLayers: gpuLayers,
                threads: threads,
                batchSize: batchSize,
                mlock: mlock,
                jinja: jinja
            )
        } else {
            let m = readModelSettingsJSON(for: inst) ?? [:]
            let sp = ModelScanner.detectSpecHead(modelPath: inst.modelPath)
            let ctx = jsonInt(m, "max_context_window")
            let maxTok = jsonInt(m, "max_tokens")
            let mtp = jsonBool(m, "mtp_enabled", default: false)
            let logLevel = argValue(in: args, flag: "--log-level") ?? "info"
            let ssdArg = argValue(in: args, flag: "--paged-ssd-cache-max-size")
            let ssdFromArg = ssdArg.flatMap { Int($0.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()) }
            let effectiveCacheGb = inst.cacheMaxGb ?? ssdFromArg ?? 64

            let turboquantKvEnabled = jsonBool(m, "turboquant_kv_enabled", default: false)
            let turboquantKvBits = jsonDouble(m, "turboquant_kv_bits") ?? 4.0
            let turboquantSkipLast = jsonBool(m, "turboquant_skip_last", default: true)
            let activationFp16Enabled = jsonBool(m, "activation_fp16_enabled", default: false)
            let mtpFixedDepth = jsonInt(m, "mtp_fixed_depth") ?? 2
            let specprefillEnabled = jsonBool(m, "specprefill_enabled", default: false)
            let thinkingBudgetEnabled = jsonBool(m, "thinking_budget_enabled", default: false)
            let guidedGrammarEnabled = jsonBool(m, "guided_grammar_enabled", default: false)
            let moeExpertOffloadEnabled = jsonBool(m, "moe_expert_offload_enabled", default: false)
            let moeExpertOffloadResidentFraction = jsonDouble(m, "moe_expert_offload_resident_fraction") ?? 0.25
            let trustRemoteCode = jsonBool(m, "trust_remote_code", default: true)
            let forceSampling = jsonBool(m, "force_sampling", default: false)

            let temperature = jsonDouble(m, "temperature")
            let topP = jsonDouble(m, "top_p")
            let topK = jsonInt(m, "top_k")
            let repeatPenalty = jsonDouble(m, "repetition_penalty") ?? jsonDouble(m, "repeat_penalty")

            return InstanceEditableSettings(
                key: inst.key,
                runner: "omlx",
                name: inst.name,
                port: inst.port,
                host: inst.effectiveHost,
                apiKey: inst.effectiveApiKey,
                context: ctx,
                maxTokens: maxTok,
                concurrency: conc,
                cacheMaxGb: effectiveCacheGb,
                specEnabled: mtp,
                specType: sp.type,
                specSupported: sp.supported,
                specReason: sp.reason,
                logLevel: logLevel,
                startArgs: args,
                turboquantKvEnabled: turboquantKvEnabled,
                turboquantKvBits: turboquantKvBits,
                turboquantSkipLast: turboquantSkipLast,
                activationFp16Enabled: activationFp16Enabled,
                mtpFixedDepth: mtpFixedDepth,
                specprefillEnabled: specprefillEnabled,
                thinkingBudgetEnabled: thinkingBudgetEnabled,
                guidedGrammarEnabled: guidedGrammarEnabled,
                moeExpertOffloadEnabled: moeExpertOffloadEnabled,
                moeExpertOffloadResidentFraction: moeExpertOffloadResidentFraction,
                trustRemoteCode: trustRemoteCode,
                forceSampling: forceSampling,
                temperature: temperature,
                topP: topP,
                topK: topK,
                repeatPenalty: repeatPenalty
            )
        }
    }

    static func applyEditableSettings(
        _ edited: InstanceEditableSettings,
        useCustomStartArgs: Bool,
        to inst: inout ModelInstance
    ) throws -> (restartRequired: Bool, omlxHotPayload: [String: Any]?) {
        guard edited.port >= 1024 && edited.port <= 65535 else {
            throw ConfigError.invalidParameter("端口必须在 1024 - 65535 之间")
        }
        if let ctx = edited.context, ctx < 1024 {
            throw ConfigError.invalidParameter("上下文长度不能小于 1024")
        }
        if let conc = edited.concurrency, (conc < 1 || conc > 64) {
            throw ConfigError.invalidParameter("最大并发必须在 1 - 64 之间")
        }
        if let temp = edited.temperature, temp < 0 {
            throw ConfigError.invalidParameter("Temperature 不能小于 0")
        }
        if let topP = edited.topP, (topP <= 0 || topP > 1) {
            throw ConfigError.invalidParameter("Top-P 必须在 (0, 1] 之间")
        }
        if let topK = edited.topK, topK < 0 {
            throw ConfigError.invalidParameter("Top-K 不能小于 0")
        }
        if let rp = edited.repeatPenalty, rp <= 0 {
            throw ConfigError.invalidParameter("Repeat Penalty 必须大于 0")
        }
        if !inst.isLlama {
            if edited.specEnabled && !edited.specSupported {
                throw ConfigError.invalidParameter("该模型无可用推测解码头（\(edited.specReason)）")
            }
            if edited.mtpFixedDepth < 1 || edited.mtpFixedDepth > 6 {
                throw ConfigError.invalidParameter("MTP 深度必须在 1 - 6 之间")
            }
            if edited.turboquantKvBits <= 0 || edited.turboquantKvBits > 16 {
                throw ConfigError.invalidParameter("TurboQuant KV 量化位数必须在 1 - 16 之间")
            }
            if edited.moeExpertOffloadResidentFraction < 0.1 || edited.moeExpertOffloadResidentFraction > 1.0 {
                throw ConfigError.invalidParameter("MoE 专家常驻比例必须在 0.1 - 1.0 之间")
            }
        } else {
            if let ngl = edited.gpuLayers, ngl < 0 {
                throw ConfigError.invalidParameter("GPU 层数 (-ngl) 不能小于 0")
            }
            if let t = edited.threads, t < 1 {
                throw ConfigError.invalidParameter("线程数 (-t) 不能小于 1")
            }
            if let b = edited.batchSize, b < 1 {
                throw ConfigError.invalidParameter("批大小 (-b) 不能小于 1")
            }
        }

        let oldPort = inst.port
        let oldHost = inst.effectiveHost
        let oldKey = inst.effectiveApiKey
        let oldConc = readConcurrency(inst)
        let oldCache = inst.cacheMaxGb ?? 0
        let oldArgs = inst.start ?? []

        inst.name = edited.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? inst.name : edited.name.trimmingCharacters(in: .whitespacesAndNewlines)
        inst.port = edited.port
        inst.host = edited.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "127.0.0.1" : edited.host.trimmingCharacters(in: .whitespacesAndNewlines)
        inst.apiKey = edited.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "omlx-local-key" : edited.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)

        var args = useCustomStartArgs ? edited.startArgs : (inst.start ?? [])
        if !useCustomStartArgs && !args.isEmpty {
            args = setArg(in: args, flag: "--port", value: "\(inst.port)")
            args = setArg(in: args, flag: "--host", value: inst.effectiveHost)
            args = setArg(in: args, flag: "--api-key", value: inst.effectiveApiKey)

            if inst.isLlama {
                if let ctx = edited.context {
                    if args.contains("--ctx-size") && !args.contains("-c") {
                        args = setArg(in: args, flag: "--ctx-size", value: "\(ctx)")
                    } else {
                        args = setArg(in: args, flag: "-c", value: "\(ctx)")
                    }
                }
                if let conc = edited.concurrency {
                    if args.contains("-np") {
                        args = setArg(in: args, flag: "-np", value: "\(conc)")
                    } else {
                        args = setArg(in: args, flag: "--parallel", value: "\(conc)")
                    }
                }
                if !edited.logLevel.isEmpty {
                    if args.contains("--log-verbosity") && !args.contains("-lv") {
                        args = setArg(in: args, flag: "--log-verbosity", value: edited.logLevel)
                    } else {
                        args = setArg(in: args, flag: "-lv", value: edited.logLevel)
                    }
                }

                // llama.cpp 硬件与性能参数
                if let ngl = edited.gpuLayers {
                    if args.contains("--n-gpu-layers") && !args.contains("-ngl") {
                        args = setArg(in: args, flag: "--n-gpu-layers", value: "\(ngl)")
                    } else {
                        args = setArg(in: args, flag: "-ngl", value: "\(ngl)")
                    }
                } else {
                    args = removeArgWithValue(in: args, flag: "-ngl")
                    args = removeArgWithValue(in: args, flag: "--n-gpu-layers")
                }

                if let threads = edited.threads {
                    if args.contains("--threads") && !args.contains("-t") {
                        args = setArg(in: args, flag: "--threads", value: "\(threads)")
                    } else {
                        args = setArg(in: args, flag: "-t", value: "\(threads)")
                    }
                } else {
                    args = removeArgWithValue(in: args, flag: "-t")
                    args = removeArgWithValue(in: args, flag: "--threads")
                }

                if let batchSize = edited.batchSize {
                    if args.contains("--batch-size") && !args.contains("-b") {
                        args = setArg(in: args, flag: "--batch-size", value: "\(batchSize)")
                    } else {
                        args = setArg(in: args, flag: "-b", value: "\(batchSize)")
                    }
                } else {
                    args = removeArgWithValue(in: args, flag: "-b")
                    args = removeArgWithValue(in: args, flag: "--batch-size")
                }

                let cacheK = edited.cacheTypeK.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cacheK.isEmpty {
                    if args.contains("-ctk") && !args.contains("--cache-type-k") {
                        args = setArg(in: args, flag: "-ctk", value: cacheK)
                    } else {
                        args = setArg(in: args, flag: "--cache-type-k", value: cacheK)
                    }
                } else {
                    args = removeArgWithValue(in: args, flag: "--cache-type-k")
                    args = removeArgWithValue(in: args, flag: "-ctk")
                }

                let cacheV = edited.cacheTypeV.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cacheV.isEmpty {
                    if args.contains("-ctv") && !args.contains("--cache-type-v") {
                        args = setArg(in: args, flag: "-ctv", value: cacheV)
                    } else {
                        args = setArg(in: args, flag: "--cache-type-v", value: cacheV)
                    }
                } else {
                    args = removeArgWithValue(in: args, flag: "--cache-type-v")
                    args = removeArgWithValue(in: args, flag: "-ctv")
                }

                // llama.cpp 默认采样参数
                if let temp = edited.temperature {
                    args = setArg(in: args, flag: "--temp", value: formatDoubleArg(temp))
                } else {
                    args = removeArgWithValue(in: args, flag: "--temp")
                }
                if let topP = edited.topP {
                    args = setArg(in: args, flag: "--top-p", value: formatDoubleArg(topP))
                } else {
                    args = removeArgWithValue(in: args, flag: "--top-p")
                }
                if let topK = edited.topK {
                    args = setArg(in: args, flag: "--top-k", value: "\(topK)")
                } else {
                    args = removeArgWithValue(in: args, flag: "--top-k")
                }
                if let rp = edited.repeatPenalty {
                    args = setArg(in: args, flag: "--repeat-penalty", value: formatDoubleArg(rp))
                } else {
                    args = removeArgWithValue(in: args, flag: "--repeat-penalty")
                }

                // llama.cpp 布尔开关
                args = setFlashAttention(in: args, enabled: edited.flashAttention)
                args = setBoolFlag(in: args, flag: "--mlock", enabled: edited.mlock)
                args = setBoolFlag(in: args, flag: "--jinja", enabled: edited.jinja)
            } else {
                if let conc = edited.concurrency {
                    args = setArg(in: args, flag: "--max-concurrent-requests", value: "\(conc)")
                }
                if let cacheGb = edited.cacheMaxGb, cacheGb > 0 {
                    inst.cacheMaxGb = cacheGb
                    if args.contains("--paged-ssd-cache-max-size") || args.contains("--paged-ssd-cache-dir") {
                        args = setArg(in: args, flag: "--paged-ssd-cache-max-size", value: "\(cacheGb)GB")
                    }
                }
                if !edited.logLevel.isEmpty {
                    args = setArg(in: args, flag: "--log-level", value: edited.logLevel)
                }
            }
        } else if useCustomStartArgs {
            if let cacheGb = edited.cacheMaxGb, cacheGb > 0 {
                inst.cacheMaxGb = cacheGb
            }
        }

        inst.start = args

        if inst.isLlama {
            return (true, nil)
        }

        // 同步写入 oMLX model_settings.json（保留原有未知键，绝不丢失数据）
        let ctxVal = edited.context ?? 32768
        let maxTokVal = edited.maxTokens ?? 8192
        var payload: [String: Any] = [
            "max_context_window": ctxVal,
            "max_tokens": maxTokVal,
            "mtp_enabled": edited.specEnabled,
            "turboquant_kv_enabled": edited.turboquantKvEnabled,
            "turboquant_kv_bits": edited.turboquantKvBits,
            "turboquant_skip_last": edited.turboquantSkipLast,
            "activation_fp16_enabled": edited.activationFp16Enabled,
            "mtp_fixed_depth": edited.mtpFixedDepth,
            "specprefill_enabled": edited.specprefillEnabled,
            "thinking_budget_enabled": edited.thinkingBudgetEnabled,
            "guided_grammar_enabled": edited.guidedGrammarEnabled,
            "moe_expert_offload_enabled": edited.moeExpertOffloadEnabled,
            "moe_expert_offload_resident_fraction": edited.moeExpertOffloadResidentFraction,
            "trust_remote_code": edited.trustRemoteCode,
            "force_sampling": edited.forceSampling
        ]

        if let temp = edited.temperature {
            payload["temperature"] = temp
        }
        if let topP = edited.topP {
            payload["top_p"] = topP
        }
        if let topK = edited.topK {
            payload["top_k"] = topK
        }
        if let rp = edited.repeatPenalty {
            payload["repetition_penalty"] = rp
        }

        if let stateDir = inst.effectiveStateDir {
            let file = (stateDir as NSString).appendingPathComponent("model_settings.json")
            var root = ModelScanner.readJSON(file) ?? ["version": 1, "models": [:]]
            var models = (root["models"] as? [String: Any]) ?? [:]
            var cur = (models[inst.modelId] as? [String: Any]) ?? [:]

            for (k, v) in payload {
                cur[k] = v
            }
            if edited.temperature == nil {
                if cur["temperature"] != nil { payload["temperature"] = NSNull() }
                cur.removeValue(forKey: "temperature")
            }
            if edited.topP == nil {
                if cur["top_p"] != nil { payload["top_p"] = NSNull() }
                cur.removeValue(forKey: "top_p")
            }
            if edited.topK == nil {
                if cur["top_k"] != nil { payload["top_k"] = NSNull() }
                cur.removeValue(forKey: "top_k")
            }
            if edited.repeatPenalty == nil {
                if cur["repetition_penalty"] != nil || cur["repeat_penalty"] != nil {
                    payload["repetition_penalty"] = NSNull()
                }
                cur.removeValue(forKey: "repetition_penalty")
                cur.removeValue(forKey: "repeat_penalty")
            }

            models[inst.modelId] = cur
            root["models"] = models
            try? FileManager.default.createDirectory(atPath: stateDir, withIntermediateDirectories: true)
            if let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted]) {
                try? data.write(to: URL(fileURLWithPath: file), options: .atomic)
            }
        }

        let cliChanged = (inst.port != oldPort)
            || (inst.effectiveHost != oldHost)
            || (inst.effectiveApiKey != oldKey)
            || (edited.concurrency != oldConc)
            || ((edited.cacheMaxGb ?? oldCache) != oldCache)
            || (args != oldArgs)

        return (cliChanged, payload)
    }

    // MARK: - JSON 与 CLI 参数解析辅助

    private static func jsonBool(_ dict: [String: Any], _ key: String, default fallback: Bool) -> Bool {
        if let b = dict[key] as? Bool { return b }
        if let n = dict[key] as? NSNumber { return n.boolValue }
        return fallback
    }

    private static func jsonInt(_ dict: [String: Any], _ key: String) -> Int? {
        if let n = dict[key] as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            return n.intValue
        }
        if let s = dict[key] as? String, let v = Int(s) { return v }
        return nil
    }

    private static func jsonDouble(_ dict: [String: Any], _ key: String) -> Double? {
        if let n = dict[key] as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            return n.doubleValue
        }
        if let s = dict[key] as? String, let v = Double(s) { return v }
        return nil
    }

    private static func formatDoubleArg(_ value: Double) -> String {
        let rounded = (value * 10000).rounded() / 10000
        if rounded == rounded.rounded() {
            return String(format: "%.1f", rounded)
        }
        var s = String(format: "%.4f", rounded)
        while s.hasSuffix("0") { s.removeLast() }
        if s.hasSuffix(".") { s.append("0") }
        return s
    }

    private static func readConcurrency(_ inst: ModelInstance) -> Int? {
        let args = inst.start ?? []
        if let v = argValue(in: args, flag: "--max-concurrent-requests").flatMap(Int.init) { return v }
        if let v = argValue(in: args, flag: "--parallel").flatMap(Int.init) { return v }
        if let v = argValue(in: args, flag: "-np").flatMap(Int.init) { return v }
        if let dir = inst.effectiveStateDir,
           let json = ModelScanner.readJSON((dir as NSString).appendingPathComponent("settings.json")) {
            if let sched = json["scheduler"] as? [String: Any], let v = (sched["max_concurrent_requests"] as? NSNumber)?.intValue {
                return v
            }
            if let v = (json["max_concurrent_requests"] as? NSNumber)?.intValue {
                return v
            }
        }
        return nil
    }

    private static func argValue(in args: [String], flag: String) -> String? {
        guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
        return args[idx + 1]
    }

    private static func setArg(in args: [String], flag: String, value: String) -> [String] {
        var copy = args
        if let idx = copy.firstIndex(of: flag) {
            if idx + 1 < copy.count {
                copy[idx + 1] = value
            } else {
                copy.append(value)
            }
        } else {
            copy.append(contentsOf: [flag, value])
        }
        return copy
    }

    private static func removeArgWithValue(in args: [String], flag: String) -> [String] {
        var out: [String] = []
        var i = 0
        while i < args.count {
            if args[i] == flag {
                i += (i + 1 < args.count && !args[i + 1].hasPrefix("-")) ? 2 : 1
            } else {
                out.append(args[i])
                i += 1
            }
        }
        return out
    }

    private static func setBoolFlag(in args: [String], flag: String, enabled: Bool) -> [String] {
        if enabled {
            return args.contains(flag) ? args : (args + [flag])
        } else {
            return args.filter { $0 != flag }
        }
    }

    private static func readFlashAttention(in args: [String]) -> Bool {
        let offValues: Set<String> = ["off", "false", "0"]
        for flag in ["-fa", "--flash-attn"] {
            if let idx = args.firstIndex(of: flag) {
                if idx + 1 < args.count {
                    let next = args[idx + 1].lowercased()
                    if offValues.contains(next) { return false }
                }
                return true
            }
        }
        return false
    }

    private static func setFlashAttention(in args: [String], enabled: Bool) -> [String] {
        let modeValues: Set<String> = ["on", "off", "auto", "true", "false", "0", "1"]
        let offValues: Set<String> = ["off", "false", "0"]
        if enabled {
            var copy = args
            for flag in ["-fa", "--flash-attn"] {
                if let idx = copy.firstIndex(of: flag) {
                    if idx + 1 < copy.count, offValues.contains(copy[idx + 1].lowercased()) {
                        copy[idx + 1] = "on"
                    }
                    return copy
                }
            }
            copy.append("-fa")
            return copy
        } else {
            var out: [String] = []
            var i = 0
            while i < args.count {
                if args[i] == "-fa" || args[i] == "--flash-attn" {
                    if i + 1 < args.count, modeValues.contains(args[i + 1].lowercased()) {
                        i += 2
                    } else {
                        i += 1
                    }
                } else {
                    out.append(args[i])
                    i += 1
                }
            }
            return out
        }
    }
}
