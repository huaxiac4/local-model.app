import Foundation
import Darwin

enum ShellRunner {
    static func run(_ executable: String, args: [String] = []) async -> String {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let proc = Process()
                if executable.hasPrefix("/") {
                    proc.executableURL = URL(fileURLWithPath: executable)
                    proc.arguments = args
                } else {
                    proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
                    proc.arguments = [executable] + args
                }
                let pipe = Pipe()
                proc.standardOutput = pipe
                proc.standardError = FileHandle.nullDevice
                do {
                    try proc.run()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    proc.waitUntilExit()
                    let out = String(data: data, encoding: .utf8) ?? ""
                    continuation.resume(returning: out)
                } catch {
                    continuation.resume(returning: "")
                }
            }
        }
    }

    static func which(_ bin: String) async -> String? {
        if bin.hasPrefix("/") {
            return FileManager.default.isExecutableFile(atPath: bin) ? bin : nil
        }
        let out = await run("/usr/bin/which", args: [bin])
        let first = out.split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return first.isEmpty ? nil : first
    }
}

enum SystemMonitor {
    static func collectMemoryInfo(cacheDirs: [String]) async -> SystemMemoryInfo {
        async let vmOut = ShellRunner.run("/usr/bin/vm_stat")
        async let memOut = ShellRunner.run("/usr/sbin/sysctl", args: ["-n", "hw.memsize"])
        async let limitOut = ShellRunner.run("/usr/sbin/sysctl", args: ["-n", "iogpu.wired_limit_mb"])
        async let swapOut = ShellRunner.run("/usr/sbin/sysctl", args: ["-n", "vm.swapusage"])

        let (vm, memStr, limitStr, swapStr) = await (vmOut, memOut, limitOut, swapOut)

        // 解析页大小（Apple Silicon 默认 16384）
        var pageSize: Double = 16384
        if let m = firstMatch(in: vm, pattern: #"page size of (\d+) bytes"#), let v = Double(m) {
            pageSize = v
        }

        func vmPages(_ label: String) -> Double {
            guard let m = firstMatch(in: vm, pattern: NSRegularExpression.escapedPattern(for: label) + #":\s+(\d+)"#),
                  let v = Double(m) else { return 0 }
            return v
        }

        let totalBytes = Double(memStr.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        let limitMb = Double(limitStr.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        let metalCapGb = limitMb > 0 ? (limitMb * 1024 * 1024) / 1e9 : (totalBytes * 0.81) / 1e9

        // 解析 vm.swapusage: "total = 2048.00M  used = 512.00M  free = 1536.00M  (encrypted)"
        var swapUsedGb: Double = 0
        if let usedMatch = firstMatch(in: swapStr, pattern: #"used\s*=\s*([\d.]+)([MGK])"#),
           let unitMatch = secondMatch(in: swapStr, pattern: #"used\s*=\s*([\d.]+)([MGK])"#),
           let val = Double(usedMatch) {
            switch unitMatch {
            case "G": swapUsedGb = val
            case "M": swapUsedGb = val / 1024.0
            case "K": swapUsedGb = val / (1024.0 * 1024.0)
            default: swapUsedGb = 0
            }
        }

        // 磁盘余量
        var mountRoots: [String] = []
        for dir in cacheDirs where !dir.isEmpty {
            let comps = URL(fileURLWithPath: dir).pathComponents
            let root: String
            if comps.count >= 3 && comps[1] == "Volumes" {
                root = "/Volumes/\(comps[2])"
            } else {
                root = "/"
            }
            if !mountRoots.contains(root) { mountRoots.append(root) }
        }
        if mountRoots.isEmpty { mountRoots = ["/"] }

        var disks: [DiskSpaceInfo] = []
        for root in mountRoots {
            if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: root),
               let free = attrs[.systemFreeSize] as? NSNumber,
               let total = attrs[.systemSize] as? NSNumber {
                disks.append(DiskSpaceInfo(
                    path: root,
                    freeGb: free.doubleValue / 1e9,
                    totalGb: total.doubleValue / 1e9
                ))
            }
        }

        return SystemMemoryInfo(
            totalGb: totalBytes / 1e9,
            wiredGb: (vmPages("Pages wired down") * pageSize) / 1e9,
            freeGb: (vmPages("Pages free") * pageSize) / 1e9,
            compressedGb: (vmPages("Pages occupied by compressor") * pageSize) / 1e9,
            swapUsedGb: swapUsedGb,
            metalCapGb: metalCapGb,
            wiredLimitMb: limitMb,
            disks: disks
        )
    }

    static func directorySizeGb(_ path: String) -> Double {
        let fm = FileManager.default
        let url = URL(fileURLWithPath: path)
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey, .isSymbolicLinkKey, .isRegularFileKey],
            options: []
        ) else { return 0 }

        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let vals = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey, .isRegularFileKey]) else {
                continue
            }
            if vals.isSymbolicLink == true { continue }
            if vals.isRegularFile == true, let sz = vals.fileSize {
                total += Int64(sz)
            }
        }
        return Double(total) / 1e9
    }

    static func tailFile(_ path: String, lines: Int = 200) -> String {
        guard !path.isEmpty, let fh = FileHandle(forReadingAtPath: path) else { return "" }
        defer { try? fh.close() }
        let fileSize = (try? fh.seekToEnd()) ?? 0
        let maxBytes: UInt64 = 512 * 1024
        let start = fileSize > maxBytes ? fileSize - maxBytes : 0
        try? fh.seek(toOffset: start)
        let data = fh.readDataToEndOfFile()
        guard let str = String(data: data, encoding: .utf8) else { return "" }
        let all = str.components(separatedBy: "\n")
        return all.suffix(lines).joined(separator: "\n")
    }

    static func isPortFree(_ port: Int) -> Bool {
        let sock = socket(AF_INET, SOCK_STREAM, 0)
        guard sock >= 0 else { return false }
        defer { close(sock) }

        var reuse: Int32 = 1
        setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(port).bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")

        let res = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        return res == 0
    }

    static func pickFreePort(preferred: Int = 8002, used: Set<Int>) -> Int? {
        let start = preferred > 0 ? preferred : 8002
        for p in start..<(start + 40) {
            if used.contains(p) { continue }
            if isPortFree(p) { return p }
        }
        return nil
    }

    static func killByPort(_ port: Int) async {
        let out = await ShellRunner.run("/usr/sbin/lsof", args: ["-tiTCP:\(port)", "-sTCP:LISTEN"])
        let pids = out.split(whereSeparator: { $0.isWhitespace }).compactMap { Int32($0) }
        for pid in pids {
            kill(pid, SIGTERM)
        }
    }

    static func killProcessTree(_ pid: Int32) {
        guard pid > 0 else { return }
        if kill(-pid, SIGTERM) != 0 {
            kill(pid, SIGTERM)
        }
    }

    private static func firstMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges >= 2,
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    private static func secondMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges >= 3,
              let range = Range(match.range(at: 2), in: text) else { return nil }
        return String(text[range])
    }
}
