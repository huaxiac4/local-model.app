import Foundation

enum ModelScanner {
    static func scanModels(config: AppConfig) -> [DiscoveredModel] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let dirs: [String]
        if let configured = config.modelDirs, !configured.isEmpty {
            dirs = configured
        } else {
            dirs = ["\(home)/models", "/Volumes/AI/models"]
        }

        var models: [DiscoveredModel] = []
        let fm = FileManager.default

        for d in dirs {
            guard let items = try? fm.contentsOfDirectory(atPath: d) else { continue }
            for name in items {
                if name.hasPrefix(".") { continue }
                let full = (d as NSString).appendingPathComponent(name)
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: full, isDirectory: &isDir), isDir.boolValue {
                    models.append(contentsOf: scanModelDir(full, depth: 1))
                }
            }
        }

        for reg in config.registeredModels ?? [] {
            let p = reg.path
            guard !p.isEmpty else { continue }
            if models.contains(where: { $0.path == p }) { continue }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: p, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                models.append(contentsOf: scanModelDir(p, depth: 1))
            } else if p.lowercased().hasSuffix(".gguf") {
                models.append(contentsOf: scanSingleGguf(p))
            }
        }

        return models
    }

    static func scanModelDir(_ dir: String, depth: Int) -> [DiscoveredModel] {
        let fm = FileManager.default
        let cfgPath = (dir as NSString).appendingPathComponent("config.json")
        if let cfg = readJSON(cfgPath) {
            let paramsB = estimateParamsB(modelDir: dir, config: cfg)
            let quant = quantLabel(modelDir: dir, config: cfg)
            let rawPrefix = (try? String(contentsOfFile: cfgPath, encoding: .utf8).prefix(4000)).map(String.init) ?? ""
            let isMlx = rawPrefix.range(of: #"omlx|quantization|mlx"#, options: [.regularExpression, .caseInsensitive]) != nil
            let arch = (cfg["model_type"] as? String)
                ?? ((cfg["architectures"] as? [String])?.first)
                ?? "unknown"
            return [
                DiscoveredModel(
                    name: (dir as NSString).lastPathComponent,
                    path: dir,
                    format: isMlx ? "MLX" : "HF",
                    arch: arch,
                    quant: quant,
                    paramsB: paramsB > 0 ? (paramsB * 10).rounded() / 10 : nil,
                    loader: "oMLX",
                    isLLM: isLLMConfig(cfg)
                )
            ]
        }

        guard let entries = try? fm.contentsOfDirectory(atPath: dir) else { return [] }
        let ggufs = entries.filter { $0.lowercased().hasSuffix(".gguf") }
        if !ggufs.isEmpty {
            return ggufs.flatMap { scanSingleGguf((dir as NSString).appendingPathComponent($0)) }
        }

        if depth > 1 { return [] }
        var out: [DiscoveredModel] = []
        for name in entries where !name.hasPrefix(".") {
            let sub = (dir as NSString).appendingPathComponent(name)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: sub, isDirectory: &isDir), isDir.boolValue {
                out.append(contentsOf: scanModelDir(sub, depth: depth + 1))
            }
        }
        return out
    }

    static func scanSingleGguf(_ filePath: String) -> [DiscoveredModel] {
        let fileName = (filePath as NSString).lastPathComponent
        let base = fileName.replacingOccurrences(of: #"\.gguf$"#, with: "", options: [.regularExpression, .caseInsensitive])
        let qm = firstMatch(in: base, pattern: #"(Q\d(?:_[A-Z0-9]+)*|IQ\d[A-Z0-9_]*|F16|BF16|F32)"#, caseInsensitive: true)
        let bitsTable: [String: Double] = [
            "Q2_K": 2.6, "Q3_K": 3.4, "Q4_0": 4.5, "Q4_K": 4.8,
            "Q5_K": 5.6, "Q6_K": 6.6, "Q8_0": 8.5, "F16": 16, "BF16": 16, "F32": 32
        ]
        var bits: Double? = nil
        if let q = qm {
            let upper = q.uppercased()
            let key = upper.split(separator: "_").first.map(String.init).map { $0 + (upper.contains("_") ? "_K" : "") } ?? upper
            bits = bitsTable[key] ?? bitsTable[upper]
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: filePath)[.size] as? NSNumber)?.doubleValue ?? 0
        let paramsB: Double? = (bits != nil && size > 0) ? (((size * 8.0 / bits!) / 1e9) * 10).rounded() / 10 : nil
        return [
            DiscoveredModel(
                name: base,
                path: filePath,
                format: "GGUF",
                arch: "unknown",
                quant: qm ?? "GGUF",
                paramsB: paramsB,
                loader: "llama.cpp",
                isLLM: isLLMGgufName(fileName)
            )
        ]
    }

    static func isLLMConfig(_ cfg: [String: Any]) -> Bool {
        let mt = (cfg["model_type"] as? String ?? "").lowercased()
        if mt.range(of: #"(tts|whisper|asr|embedding|bert|clip|vit|audio|speech|vocoder|wav2vec|hubert|speaker)"#, options: .regularExpression) != nil {
            return false
        }
        let arch = (cfg["architectures"] as? [String] ?? []).joined(separator: " ")
        if arch.range(of: #"ForCausalLM|ForConditionalGeneration|LMHeadModel"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return true
        }
        let t = (cfg["text_config"] as? [String: Any]) ?? cfg
        if let layers = number(t["num_hidden_layers"]), layers > 0,
           (number(t["vocab_size"]) ?? 0 > 0 || number(t["hidden_size"]) ?? 0 > 0) {
            return true
        }
        return false
    }

    static func isLLMGgufName(_ name: String) -> Bool {
        name.range(of: #"(whisper|bert|embed|bge|clip|speech|audio|tts|vocoder)"#, options: [.regularExpression, .caseInsensitive]) == nil
    }

    static func nativeContext(_ cfgPath: String) -> Int {
        guard let cfg = readJSON(cfgPath) else { return 0 }
        let t = (cfg["text_config"] as? [String: Any]) ?? cfg
        return Int(number(t["max_position_embeddings"]) ?? 0)
    }

    static func detectSpecHead(modelPath: String?) -> SpecHeadInfo {
        guard let dir = modelPath, !dir.isEmpty else {
            return SpecHeadInfo(type: nil, supported: false, reason: "no model path")
        }
        let cfg = readJSON((dir as NSString).appendingPathComponent("config.json")) ?? [:]
        let t = (cfg["text_config"] as? [String: Any]) ?? cfg

        if t.keys.contains(where: { $0.hasPrefix("dspark_") }) {
            return SpecHeadInfo(type: "DSpark", supported: true, reason: "dspark config found")
        }

        let idxPath = (dir as NSString).appendingPathComponent("model.safetensors.index.json")
        if let idx = readJSON(idxPath), let weightMap = idx["weight_map"] as? [String: Any] {
            let keys = Array(weightMap.keys)
            if keys.contains(where: { $0.range(of: "dspark", options: .caseInsensitive) != nil }) {
                return SpecHeadInfo(type: "DSpark", supported: true, reason: "dspark tensors")
            }
            if keys.contains(where: { $0.range(of: "dflash", options: .caseInsensitive) != nil }) {
                return SpecHeadInfo(type: "DFlash", supported: true, reason: "dflash tensors")
            }
            if keys.contains(where: { $0.range(of: #"(^|\.)(mtp|nextn)"#, options: [.regularExpression, .caseInsensitive]) != nil }) {
                return SpecHeadInfo(type: "MTP", supported: true, reason: "mtp tensors")
            }
            if (number(t["mtp_num_hidden_layers"]) ?? 0) > 0 || (number(t["num_nextn_predict_layers"]) ?? 0) > 0 {
                return SpecHeadInfo(type: nil, supported: false, reason: "config declares mtp but no mtp tensors in checkpoint")
            }
            if t.keys.contains(where: { $0.lowercased().contains("dflash") }) {
                return SpecHeadInfo(type: "DFlash", supported: true, reason: "dflash config found")
            }
        }
        return SpecHeadInfo(type: nil, supported: false, reason: "no speculative head")
    }

    // MARK: - 内部辅助函数

    static func readJSON(_ path: String) -> [String: Any]? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return obj
    }

    private static func number(_ val: Any?) -> Double? {
        if let n = val as? NSNumber { return n.doubleValue }
        if let s = val as? String { return Double(s) }
        return nil
    }

    private static func paramsFromConfig(_ cfg: [String: Any]) -> Double? {
        let t = (cfg["text_config"] as? [String: Any]) ?? cfg
        let L = number(t["num_hidden_layers"]) ?? 0
        let H = number(t["hidden_size"]) ?? 0
        guard L > 0, H > 0 else { return nil }

        let experts = number(t["n_routed_experts"]) ?? number(t["num_experts"]) ?? 0
        let moe = number(t["moe_intermediate_size"]) ?? 0
        let sharedInter = number(t["shared_expert_intermediate_size"]) ?? moe
        let shared = number(t["n_shared_experts"]) ?? ((experts > 0 && sharedInter > 0) ? 1 : 0)
        let dense = number(t["intermediate_size"]) ?? 0
        let vocab = number(t["vocab_size"]) ?? 0
        let heads = number(t["num_attention_heads"]) ?? 0
        let kvh = number(t["num_key_value_heads"]) ?? heads
        let hd = number(t["head_dim"]) ?? (heads > 0 ? H / heads : 0)

        let attn = heads * hd * H + 2 * kvh * hd * H + heads * hd * H
        let ffn = (experts > 0 && moe > 0)
            ? (experts * 3 * H * moe + shared * 3 * H * sharedInter)
            : (3 * H * dense)
        let mtpLayers = number(t["num_nextn_predict_layers"]) ?? number(t["mtp_num_hidden_layers"]) ?? 0
        let mtp = mtpLayers * (ffn + attn)
        let embed = vocab * H
        let ngram = (number(t["ngram_vocab_size_base"]) ?? 0) * H
        return (L * (attn + ffn) + embed + mtp + ngram) / 1e9
    }

    private static func quantBitsFromName(_ name: String) -> Double? {
        if let m = firstMatch(in: name, pattern: #"oQ(\d+(?:\.\d+)?)"#, caseInsensitive: true)
            ?? firstMatch(in: name, pattern: #"(\d+(?:\.\d+)?)\s*bit"#, caseInsensitive: true) {
            return Double(m)
        }
        if name.range(of: #"FP4|NVFP4"#, options: [.regularExpression, .caseInsensitive]) != nil { return 4.5 }
        if name.range(of: #"FP8|MXFP8"#, options: [.regularExpression, .caseInsensitive]) != nil { return 8 }
        if name.range(of: #"BF16"#, options: [.regularExpression, .caseInsensitive]) != nil { return 16 }
        return nil
    }

    private static func quantLabel(modelDir: String, config: [String: Any]) -> String {
        let base = (modelDir as NSString).lastPathComponent
        let parent = ((modelDir as NSString).deletingLastPathComponent as NSString).lastPathComponent
        for n in [base, parent] {
            if let full = firstMatch(in: n, pattern: #"(oQ\d+(?:\.\d+)?e?)"#, caseInsensitive: true) {
                return full + " 混合"
            }
            if n.range(of: #"FP4|NVFP4"#, options: [.regularExpression, .caseInsensitive]) != nil { return "FP4 混合" }
            if n.range(of: #"FP8|MXFP8"#, options: [.regularExpression, .caseInsensitive]) != nil { return "FP8" }
            if let b = firstMatch(in: n, pattern: #"(\d+)\s*bit"#, caseInsensitive: true) { return "\(b)bit" }
            if n.range(of: #"BF16"#, options: [.regularExpression, .caseInsensitive]) != nil { return "BF16" }
        }
        if let q = config["quantization"] as? [String: Any], let bits = number(q["bits"]) {
            return "\(Int(bits))bit"
        }
        return "BF16"
    }

    private static func estimateParamsB(modelDir: String, config: [String: Any]) -> Double {
        if let fromCfg = paramsFromConfig(config), fromCfg > 1 {
            return fromCfg
        }
        var bytes: Double = 0
        let idxPath = (modelDir as NSString).appendingPathComponent("model.safetensors.index.json")
        if let idx = readJSON(idxPath),
           let meta = idx["metadata"] as? [String: Any],
           let total = number(meta["total_size"]) {
            bytes = total
        }
        if bytes <= 0, let entries = try? FileManager.default.contentsOfDirectory(atPath: modelDir) {
            for e in entries where e.hasSuffix(".safetensors") {
                let p = (modelDir as NSString).appendingPathComponent(e)
                if let sz = (try? FileManager.default.attributesOfItem(atPath: p)[.size] as? NSNumber)?.doubleValue {
                    bytes += sz
                }
            }
        }
        let q = config["quantization"] as? [String: Any]
        let base = (modelDir as NSString).lastPathComponent
        let parent = ((modelDir as NSString).deletingLastPathComponent as NSString).lastPathComponent
        let bits = number(q?["bits"]) ?? quantBitsFromName(base) ?? quantBitsFromName(parent) ?? 16
        return bytes > 0 ? (bytes * 8.0 / bits) / 1e9 : 0
    }

    private static func firstMatch(in text: String, pattern: String, caseInsensitive: Bool = false) -> String? {
        let opts: NSRegularExpression.Options = caseInsensitive ? [.caseInsensitive] : []
        guard let regex = try? NSRegularExpression(pattern: pattern, options: opts),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges >= 2,
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}
