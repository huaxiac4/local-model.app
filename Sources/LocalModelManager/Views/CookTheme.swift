import SwiftUI

// MARK: - 十六进制颜色辅助

private extension Color {
    init(cookHex hex: UInt32, opacity: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: opacity)
    }
}

// MARK: - CookLLM 色彩 Token 系统

/// 现代克制工程桌面风 + Apple macOS 26 Liquid Glass 融合调色板（自适应浅/深色模式）。
struct CookPalette {
    let colorScheme: ColorScheme

    init(_ colorScheme: ColorScheme) {
        self.colorScheme = colorScheme
    }

    static func `for`(_ colorScheme: ColorScheme) -> CookPalette {
        CookPalette(colorScheme)
    }

    var isDark: Bool {
        colorScheme == .dark
    }

    // 基础表面层级
    var bg: Color {
        isDark ? Color(cookHex: 0x181818) : Color(cookHex: 0xF7F8FA)
    }

    var sidebar: Color {
        isDark ? Color(cookHex: 0x1C1C1E) : Color(cookHex: 0xF8F9FC)
    }

    var panel: Color {
        isDark ? Color(cookHex: 0x222224) : Color(cookHex: 0xFFFFFF)
    }

    var panel2: Color {
        isDark ? Color(cookHex: 0x28282B) : Color(cookHex: 0xF6F7FB)
    }

    var panel3: Color {
        isDark ? Color(cookHex: 0x202022) : Color(cookHex: 0xEEF1F6)
    }

    var line: Color {
        isDark ? Color(cookHex: 0x333336) : Color(cookHex: 0xDFE4ED)
    }

    // 文本层级
    var text: Color {
        isDark ? Color(cookHex: 0xEEF2F8) : Color(cookHex: 0x141A24)
    }

    var muted: Color {
        isDark ? Color(cookHex: 0x7F8A9D) : Color(cookHex: 0x5C6575)
    }

    // 品牌暖橙主行动色
    var accent: Color {
        isDark ? Color(cookHex: 0xF2A260) : Color(cookHex: 0xD96B27)
    }

    var accentSoft: Color {
        isDark
            ? Color(.sRGB, red: 242.0 / 255.0, green: 162.0 / 255.0, blue: 96.0 / 255.0, opacity: 0.16)
            : Color(.sRGB, red: 1.0, green: 107.0 / 255.0, blue: 40.0 / 255.0, opacity: 0.12)
    }

    var accentBorder: Color {
        isDark
            ? Color(.sRGB, red: 242.0 / 255.0, green: 162.0 / 255.0, blue: 96.0 / 255.0, opacity: 0.36)
            : Color(cookHex: 0xEED8B0)
    }

    // 语义色
    var green: Color {
        isDark ? Color(cookHex: 0x39D98A) : Color(cookHex: 0x1E9E63)
    }

    var greenSoft: Color {
        isDark
            ? Color(cookHex: 0x39D98A, opacity: 0.14)
            : Color(cookHex: 0x1E9E63, opacity: 0.11)
    }

    var greenBorder: Color {
        isDark
            ? Color(cookHex: 0x39D98A, opacity: 0.36)
            : Color(cookHex: 0x1E9E63, opacity: 0.30)
    }

    var amber: Color {
        isDark ? Color(cookHex: 0xF4B454) : Color(cookHex: 0xD88A1D)
    }

    var cyan: Color {
        isDark ? Color(cookHex: 0x19C8D1) : Color(cookHex: 0x0EA5B0)
    }

    var violet: Color {
        isDark ? Color(cookHex: 0x8B5CF6) : Color(cookHex: 0x7C4DF1)
    }

    var rose: Color {
        isDark ? Color(cookHex: 0xF0648D) : Color(cookHex: 0xD34F78)
    }
}

// MARK: - 卡片与玻璃表面修饰器

private struct CookCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    let cornerRadius: CGFloat
    let highlighted: Bool
    let tint: Color?

    func body(content: Content) -> some View {
        let p = CookPalette(colorScheme)
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let activeTint = tint ?? p.green

        content
            .background {
                shape
                    .fill(p.panel)
                    .overlay {
                        if highlighted {
                            shape.fill(activeTint.opacity(p.isDark ? 0.08 : 0.045))
                        } else if let tint {
                            shape.fill(tint.opacity(p.isDark ? 0.055 : 0.03))
                        }
                    }
            }
            .overlay {
                shape.strokeBorder(
                    highlighted
                        ? activeTint.opacity(p.isDark ? 0.42 : 0.34)
                        : (tint != nil ? activeTint.opacity(p.isDark ? 0.28 : 0.22) : p.line),
                    lineWidth: 1
                )
            }
            .clipShape(shape)
            .shadow(
                color: Color.black.opacity(p.isDark ? (highlighted ? 0.28 : 0.20) : (highlighted ? 0.06 : 0.035)),
                radius: highlighted ? 10 : 6,
                x: 0,
                y: highlighted ? 3 : 2
            )
    }
}

private struct CookGlassSurfaceModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .glassEffect(.regular, in: .rect(cornerRadius: cornerRadius, style: .continuous))
        } else {
            let p = CookPalette(colorScheme)
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            content
                .background {
                    shape
                        .fill(.ultraThinMaterial)
                        .overlay {
                            shape.fill(p.panel.opacity(p.isDark ? 0.35 : 0.42))
                        }
                }
                .overlay {
                    shape.strokeBorder(p.line.opacity(p.isDark ? 0.85 : 0.9), lineWidth: 0.9)
                }
                .clipShape(shape)
                .shadow(
                    color: Color.black.opacity(p.isDark ? 0.24 : 0.05),
                    radius: 8,
                    x: 0,
                    y: 3
                )
        }
    }
}

// MARK: - 按钮样式与修饰器

private struct CookPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        CookPrimaryButtonBody(configuration: configuration)
    }
}

private struct CookPrimaryButtonBody: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    let configuration: ButtonStyle.Configuration

    var body: some View {
        let p = CookPalette(colorScheme)
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let fillTop = p.isDark ? Color(cookHex: 0xE6853C) : Color(cookHex: 0xE1742E)
        let fillBottom = p.isDark ? Color(cookHex: 0xCF6E26) : Color(cookHex: 0xC85D1B)

        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background {
                shape.fill(
                    LinearGradient(
                        colors: [fillTop, fillBottom],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay {
                    if isHovered {
                        shape.fill(Color.white.opacity(0.08))
                    }
                }
            }
            .overlay {
                shape.strokeBorder(Color.white.opacity(p.isDark ? 0.22 : 0.28), lineWidth: 0.75)
            }
            .clipShape(shape)
            .shadow(
                color: p.accent.opacity(p.isDark ? 0.26 : 0.22),
                radius: configuration.isPressed ? 2 : 5,
                x: 0,
                y: configuration.isPressed ? 1 : 2
            )
            .opacity(isEnabled ? (configuration.isPressed ? 0.88 : 1.0) : 0.45)
            .scaleEffect(configuration.isPressed ? 0.975 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .onHover { isHovered = $0 }
    }
}

private struct CookSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        CookSecondaryButtonBody(configuration: configuration)
    }
}

private struct CookSecondaryButtonBody: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    let configuration: ButtonStyle.Configuration

    var body: some View {
        let p = CookPalette(colorScheme)
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)

        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(p.text)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background {
                shape.fill(isHovered ? p.panel3 : p.panel2)
            }
            .overlay {
                shape.strokeBorder(p.line, lineWidth: 1)
            }
            .clipShape(shape)
            .opacity(isEnabled ? (configuration.isPressed ? 0.82 : 1.0) : 0.45)
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .onHover { isHovered = $0 }
    }
}

private struct CookGreenButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        CookGreenButtonBody(configuration: configuration)
    }
}

private struct CookGreenButtonBody: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    let configuration: ButtonStyle.Configuration

    var body: some View {
        let p = CookPalette(colorScheme)
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        let fillTop = p.isDark ? Color(cookHex: 0x2DC57B) : Color(cookHex: 0x22AB6B)
        let fillBottom = p.isDark ? Color(cookHex: 0x21A765) : Color(cookHex: 0x198F58)

        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundStyle(Color.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background {
                shape.fill(
                    LinearGradient(
                        colors: [fillTop, fillBottom],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay {
                    if isHovered {
                        shape.fill(Color.white.opacity(0.08))
                    }
                }
            }
            .overlay {
                shape.strokeBorder(Color.white.opacity(p.isDark ? 0.22 : 0.28), lineWidth: 0.75)
            }
            .clipShape(shape)
            .shadow(
                color: p.green.opacity(p.isDark ? 0.25 : 0.20),
                radius: configuration.isPressed ? 2 : 5,
                x: 0,
                y: configuration.isPressed ? 1 : 2
            )
            .opacity(isEnabled ? (configuration.isPressed ? 0.88 : 1.0) : 0.45)
            .scaleEffect(configuration.isPressed ? 0.975 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .onHover { isHovered = $0 }
    }
}

// MARK: - View 扩展修饰器

extension View {
    /// CookLLM 干净工程卡片：1px 细描边（运行态可带翡翠绿柔边与极淡绿底）、10–12pt 圆角与极克制阴影。
    func cookCard(
        cornerRadius: CGFloat = 12,
        highlighted: Bool = false,
        tint: Color? = nil
    ) -> some View {
        modifier(
            CookCardModifier(
                cornerRadius: cornerRadius,
                highlighted: highlighted,
                tint: tint
            )
        )
    }

    /// 融合 macOS 26 Liquid Glass 的悬浮/顶栏/胶囊玻璃材质，低版本平滑降级为 `.ultraThinMaterial`。
    func cookGlassSurface(cornerRadius: CGFloat = 14) -> some View {
        modifier(CookGlassSurfaceModifier(cornerRadius: cornerRadius))
    }

    /// 暖橙主行动按钮。
    func cookPrimaryButton() -> some View {
        buttonStyle(CookPrimaryButtonStyle())
    }

    /// 克制细描边次按钮。
    func cookSecondaryButton() -> some View {
        buttonStyle(CookSecondaryButtonStyle())
    }

    /// 运行态翡翠绿按钮。
    func cookGreenButton() -> some View {
        buttonStyle(CookGreenButtonStyle())
    }
}

// MARK: - 格式角标 CookFormatBadge

/// 左侧圆角方形格式角标（oMLX 蓝紫/暖橙渐变、GGUF 琥珀橙、MLX 青蓝）。
struct CookFormatBadge: View {
    let runner: String
    let format: String?
    var size: CGFloat

    init(runner: String, format: String? = nil, size: CGFloat = 34) {
        self.runner = runner
        self.format = format
        self.size = size
    }

    private var kind: (label: String, colors: [Color]) {
        let lowerRunner = runner.lowercased()
        let upperFormat = format?.uppercased() ?? ""

        if upperFormat == "GGUF" || lowerRunner.contains("llama") {
            return (
                "GGUF",
                [Color(cookHex: 0xF59E0B), Color(cookHex: 0xD96B27)]
            )
        }
        if lowerRunner.contains("omlx") {
            return (
                "oMLX",
                [Color(cookHex: 0x6C5CE7), Color(cookHex: 0xD96B27)]
            )
        }
        if upperFormat == "MLX" {
            return (
                "MLX",
                [Color(cookHex: 0x0EA5B0), Color(cookHex: 0x2563EB)]
            )
        }
        return (
            upperFormat.isEmpty ? "oMLX" : String(upperFormat.prefix(4)),
            [Color(cookHex: 0x7C4DF1), Color(cookHex: 0x4F46E5)]
        )
    }

    var body: some View {
        let info = kind
        let corner = max(7, size * 0.25)
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)

        ZStack {
            shape.fill(
                LinearGradient(
                    colors: info.colors,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            shape.strokeBorder(Color.white.opacity(0.28), lineWidth: 0.75)

            Text(info.label)
                .font(.system(size: size * 0.28, weight: .bold, design: .rounded))
                .foregroundStyle(Color.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 2)
        }
        .frame(width: size, height: size)
        .shadow(color: (info.colors.first ?? .clear).opacity(0.24), radius: 4, x: 0, y: 2)
    }
}

// MARK: - 状态指示点 CookStatusDot

/// 带微呼吸光晕的实例运行状态点。
struct CookStatusDot: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var pulse = false

    let status: InstanceStatus
    var size: CGFloat

    init(status: InstanceStatus, size: CGFloat = 8) {
        self.status = status
        self.size = size
    }

    private func dotColor(_ p: CookPalette) -> Color {
        switch status {
        case .loaded:
            return p.green
        case .loading:
            return p.amber
        case .ready:
            return p.cyan
        case .other:
            return p.rose
        case .idleForeign:
            return p.amber.opacity(0.75)
        case .offline:
            return p.muted.opacity(0.5)
        }
    }

    private var shouldPulse: Bool {
        status == .loaded || status == .loading
    }

    var body: some View {
        let p = CookPalette(colorScheme)
        let color = dotColor(p)
        let haloSize: CGFloat = size * (pulse ? 2.15 : 1.35)
        let haloOpacity: Double = pulse ? 0.14 : 0.36
        let animDuration: Double = status == .loading ? 0.9 : 1.8

        ZStack {
            if shouldPulse {
                Circle()
                    .fill(color.opacity(haloOpacity))
                    .frame(width: haloSize, height: haloSize)
                    .animation(
                        .easeInOut(duration: animDuration)
                            .repeatForever(autoreverses: true),
                        value: pulse
                    )
            }

            Circle()
                .fill(color)
                .frame(width: size, height: size)
                .shadow(color: shouldPulse ? color.opacity(0.55) : .clear, radius: 3)
        }
        .frame(width: size * 2.2, height: size * 2.2)
        .task(id: status) {
            pulse = (status == .loaded || status == .loading)
        }
    }
}

// MARK: - LIVE 呼吸灯徽章 CookLiveBadge

/// 绿色 LIVE 呼吸灯徽章，点击即可复制 `/v1` API 地址并给出短暂已复制反馈。
struct CookLiveBadge: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var pulsing = false
    @State private var copied = false

    let urlText: String
    let onCopy: () -> Void

    init(urlText: String, onCopy: @escaping () -> Void) {
        self.urlText = urlText
        self.onCopy = onCopy
    }

    var body: some View {
        let p = CookPalette(colorScheme)

        Button {
            onCopy()
            withAnimation(.easeOut(duration: 0.16)) {
                copied = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) {
                withAnimation(.easeInOut(duration: 0.2)) {
                    copied = false
                }
            }
        } label: {
            HStack(spacing: 5) {
                ZStack {
                    Circle()
                        .fill(p.green.opacity(pulsing ? 0.16 : 0.42))
                        .frame(width: pulsing ? 13 : 9, height: pulsing ? 13 : 9)
                        .animation(
                            .easeInOut(duration: 1.6).repeatForever(autoreverses: true),
                            value: pulsing
                        )
                    Circle()
                        .fill(p.green)
                        .frame(width: 6.5, height: 6.5)
                }
                .frame(width: 13, height: 13)

                Text("LIVE")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .tracking(0.5)
                    .foregroundStyle(p.green)

                if !urlText.isEmpty {
                    Text(copied ? "已复制" : urlText)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(copied ? p.green : p.muted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(copied ? p.green : p.muted)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background {
                Capsule().fill(p.greenSoft)
            }
            .overlay {
                Capsule().strokeBorder(p.greenBorder, lineWidth: 0.9)
            }
        }
        .buttonStyle(.plain)
        .help("点击复制 API 地址：\(urlText)")
        .onAppear {
            pulsing = true
        }
    }
}

// MARK: - 紧凑参数胶囊 CookParamPill

/// 紧凑 5pt 圆角参数胶囊（如 `128K 上下文`、`8 并发`、`MTP`）。
struct CookParamPill: View {
    @Environment(\.colorScheme) private var colorScheme

    let text: String
    var tint: Color?

    init(_ text: String, tint: Color? = nil) {
        self.text = text
        self.tint = tint
    }

    var body: some View {
        let p = CookPalette(colorScheme)
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)

        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(tint ?? p.muted)
            .lineLimit(1)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2.5)
            .background {
                if let tint {
                    shape.fill(tint.opacity(p.isDark ? 0.16 : 0.11))
                } else {
                    shape.fill(p.panel3)
                }
            }
            .overlay {
                shape.strokeBorder(
                    tint != nil ? tint!.opacity(p.isDark ? 0.32 : 0.25) : p.line.opacity(0.85),
                    lineWidth: 0.75
                )
            }
    }
}

// MARK: - 曲线路径构建辅助

private func cookSmoothLinePath(points: [CGPoint]) -> Path {
    var path = Path()
    guard let first = points.first else { return path }
    path.move(to: first)

    if points.count == 1 {
        return path
    }
    if points.count == 2 {
        path.addLine(to: points[1])
        return path
    }

    for i in 0..<(points.count - 1) {
        let p0 = points[max(0, i - 1)]
        let p1 = points[i]
        let p2 = points[i + 1]
        let p3 = points[min(points.count - 1, i + 2)]

        let cp1 = CGPoint(
            x: p1.x + (p2.x - p0.x) / 6.0,
            y: p1.y + (p2.y - p0.y) / 6.0
        )
        let cp2 = CGPoint(
            x: p2.x - (p3.x - p1.x) / 6.0,
            y: p2.y - (p3.y - p1.y) / 6.0
        )
        path.addCurve(to: p2, control1: cp1, control2: cp2)
    }

    return path
}

private func cookNormalizedPoints(
    values: [Double],
    in size: CGSize,
    maxValue: Double,
    topInset: CGFloat = 4,
    bottomInset: CGFloat = 3
) -> [CGPoint] {
    guard !values.isEmpty, size.width > 0, size.height > 0 else { return [] }
    let usableHeight = max(1, size.height - topInset - bottomInset)
    let safeMax = max(maxValue, 0.0001)

    if values.count == 1 {
        let clamped = max(0, min(values[0], safeMax))
        let y = topInset + usableHeight * (1.0 - CGFloat(clamped / safeMax))
        return [
            CGPoint(x: 0, y: y),
            CGPoint(x: size.width, y: y)
        ]
    }

    let stepX = size.width / CGFloat(values.count - 1)
    return values.enumerated().map { idx, raw in
        let val = raw.isFinite ? max(0, raw) : 0
        let ratio = min(val / safeMax, 1.0)
        let x = CGFloat(idx) * stepX
        let y = topInset + usableHeight * (1.0 - CGFloat(ratio))
        return CGPoint(x: x, y: y)
    }
}

// MARK: - 单曲线面积微图 CookSparkChart

/// 带淡淡水平背景网格线的平滑面积折线图（用于左下角 GPU/内存监控卡与实时四连监控卡）。
struct CookSparkChart: View {
    @Environment(\.colorScheme) private var colorScheme

    let points: [Double]
    let color: Color
    var height: CGFloat
    var showGrid: Bool

    init(
        points: [Double],
        color: Color,
        height: CGFloat = 52,
        showGrid: Bool = true
    ) {
        self.points = points
        self.color = color
        self.height = height
        self.showGrid = showGrid
    }

    var body: some View {
        let p = CookPalette(colorScheme)

        GeometryReader { proxy in
            let size = proxy.size
            let clean = points.map { $0.isFinite ? max(0, $0) : 0 }
            let peak = max(clean.max() ?? 0, 1.0)
            let coords = cookNormalizedPoints(values: clean, in: size, maxValue: peak * 1.12)

            ZStack {
                if showGrid {
                    Path { path in
                        let rows = 3
                        for idx in 0...rows {
                            let y = size.height * CGFloat(idx) / CGFloat(rows)
                            path.move(to: CGPoint(x: 0, y: y))
                            path.addLine(to: CGPoint(x: size.width, y: y))
                        }
                    }
                    .stroke(
                        p.line.opacity(p.isDark ? 0.55 : 0.7),
                        style: StrokeStyle(lineWidth: 0.6, dash: [3, 3])
                    )
                }

                if coords.count >= 2 {
                    let linePath = cookSmoothLinePath(points: coords)
                    let areaPath: Path = {
                        var area = linePath
                        if let last = coords.last, let first = coords.first {
                            area.addLine(to: CGPoint(x: last.x, y: size.height))
                            area.addLine(to: CGPoint(x: first.x, y: size.height))
                            area.closeSubpath()
                        }
                        return area
                    }()

                    areaPath.fill(
                        LinearGradient(
                            colors: [
                                color.opacity(p.isDark ? 0.28 : 0.20),
                                color.opacity(0.01)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    linePath.stroke(
                        color,
                        style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round)
                    )

                    if let last = coords.last, (clean.last ?? 0) > 0 {
                        Circle()
                            .fill(color)
                            .frame(width: 5, height: 5)
                            .shadow(color: color.opacity(0.6), radius: 3)
                            .position(last)
                    }
                } else {
                    // 空数据时显示淡淡的底线，保持视觉稳定
                    Path { path in
                        let y = size.height - 3
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: size.width, y: y))
                    }
                    .stroke(color.opacity(0.32), lineWidth: 1)
                }
            }
            .clipped()
        }
        .frame(height: height)
    }
}

// MARK: - 双曲线对比趋势图 CookDualTrendChart

/// 网格底纹双面积曲线图（Decode 橙线 + Prefill 蓝线同屏对比）。
struct CookDualTrendChart: View {
    @Environment(\.colorScheme) private var colorScheme

    let primary: [Double]
    let secondary: [Double]
    let primaryColor: Color
    let secondaryColor: Color
    let primaryLabel: String
    let secondaryLabel: String
    var height: CGFloat

    init(
        primary: [Double],
        secondary: [Double],
        primaryColor: Color,
        secondaryColor: Color,
        primaryLabel: String,
        secondaryLabel: String,
        height: CGFloat = 130
    ) {
        self.primary = primary
        self.secondary = secondary
        self.primaryColor = primaryColor
        self.secondaryColor = secondaryColor
        self.primaryLabel = primaryLabel
        self.secondaryLabel = secondaryLabel
        self.height = height
    }

    private func formattedLatest(_ values: [Double]) -> String {
        guard let last = values.last, last.isFinite else { return "0.0" }
        if last >= 100 {
            return String(format: "%.0f", last)
        }
        return String(format: "%.1f", last)
    }

    var body: some View {
        let p = CookPalette(colorScheme)
        let cleanPrimary = primary.map { $0.isFinite ? max(0, $0) : 0 }
        let cleanSecondary = secondary.map { $0.isFinite ? max(0, $0) : 0 }
        let sharedPeak = max(cleanPrimary.max() ?? 0, cleanSecondary.max() ?? 0, 1.0)
        let chartMax = sharedPeak * 1.15

        VStack(alignment: .leading, spacing: 8) {
            // 图例与当前值
            HStack(spacing: 14) {
                legendItem(
                    label: primaryLabel,
                    value: formattedLatest(cleanPrimary),
                    color: primaryColor,
                    palette: p
                )
                legendItem(
                    label: secondaryLabel,
                    value: formattedLatest(cleanSecondary),
                    color: secondaryColor,
                    palette: p
                )
                Spacer(minLength: 4)
                Text(String(format: "峰值 %.0f tok/s", sharedPeak))
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(p.muted)
            }

            // 网格底纹双面积曲线画布
            GeometryReader { proxy in
                let size = proxy.size
                let primaryCoords = cookNormalizedPoints(
                    values: cleanPrimary,
                    in: size,
                    maxValue: chartMax,
                    topInset: 6,
                    bottomInset: 4
                )
                let secondaryCoords = cookNormalizedPoints(
                    values: cleanSecondary,
                    in: size,
                    maxValue: chartMax,
                    topInset: 6,
                    bottomInset: 4
                )

                ZStack {
                    // 水平与垂直细网格底纹
                    Path { path in
                        let rows = 4
                        for r in 0...rows {
                            let y = size.height * CGFloat(r) / CGFloat(rows)
                            path.move(to: CGPoint(x: 0, y: y))
                            path.addLine(to: CGPoint(x: size.width, y: y))
                        }
                        let cols = 6
                        for c in 1..<cols {
                            let x = size.width * CGFloat(c) / CGFloat(cols)
                            path.move(to: CGPoint(x: x, y: 0))
                            path.addLine(to: CGPoint(x: x, y: size.height))
                        }
                    }
                    .stroke(
                        p.line.opacity(p.isDark ? 0.50 : 0.72),
                        style: StrokeStyle(lineWidth: 0.65, dash: [3, 3])
                    )

                    // 次曲线（如 Prefill）先绘制在底层
                    if secondaryCoords.count >= 2 {
                        let secLine = cookSmoothLinePath(points: secondaryCoords)
                        let secArea: Path = {
                            var a = secLine
                            if let last = secondaryCoords.last, let first = secondaryCoords.first {
                                a.addLine(to: CGPoint(x: last.x, y: size.height))
                                a.addLine(to: CGPoint(x: first.x, y: size.height))
                                a.closeSubpath()
                            }
                            return a
                        }()

                        secArea.fill(
                            LinearGradient(
                                colors: [
                                    secondaryColor.opacity(p.isDark ? 0.22 : 0.16),
                                    secondaryColor.opacity(0.01)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                        secLine.stroke(
                            secondaryColor,
                            style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round)
                        )
                    }

                    // 主曲线（如 Decode）绘制在上层
                    if primaryCoords.count >= 2 {
                        let priLine = cookSmoothLinePath(points: primaryCoords)
                        let priArea: Path = {
                            var a = priLine
                            if let last = primaryCoords.last, let first = primaryCoords.first {
                                a.addLine(to: CGPoint(x: last.x, y: size.height))
                                a.addLine(to: CGPoint(x: first.x, y: size.height))
                                a.closeSubpath()
                            }
                            return a
                        }()

                        priArea.fill(
                            LinearGradient(
                                colors: [
                                    primaryColor.opacity(p.isDark ? 0.26 : 0.20),
                                    primaryColor.opacity(0.01)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                        priLine.stroke(
                            primaryColor,
                            style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round)
                        )

                        if let last = primaryCoords.last, (cleanPrimary.last ?? 0) > 0 {
                            Circle()
                                .fill(primaryColor)
                                .frame(width: 6, height: 6)
                                .shadow(color: primaryColor.opacity(0.65), radius: 3)
                                .position(last)
                        }
                    }
                }
                .clipped()
            }
            .frame(height: max(48, height - 24))
        }
    }

    private func legendItem(label: String, value: String, color: Color, palette p: CookPalette) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(p.muted)
            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(p.text)
        }
    }
}
