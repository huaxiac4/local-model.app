import SwiftUI

// MARK: - Ambient Glass Background

/// 自适应浅/深色模式的柔和环境微光底色，为上层 Liquid Glass 材质提供真实的透光与折射层次。
struct AmbientGlassBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    var intensity: Double

    init(intensity: Double = 1.0) {
        self.intensity = intensity
    }

    var body: some View {
        let clamped = max(0, min(intensity, 1.5))
        ZStack {
            baseColor

            // 左上冷靛蓝微光
            RadialGradient(
                colors: [
                    primaryGlow.opacity((colorScheme == .dark ? 0.22 : 0.16) * clamped),
                    .clear
                ],
                center: .topLeading,
                startRadius: 20,
                endRadius: 520
            )

            // 右下青紫柔光
            RadialGradient(
                colors: [
                    secondaryGlow.opacity((colorScheme == .dark ? 0.18 : 0.13) * clamped),
                    .clear
                ],
                center: .bottomTrailing,
                startRadius: 30,
                endRadius: 560
            )

            // 中上部银白/柔青环境漫反射
            RadialGradient(
                colors: [
                    tertiaryGlow.opacity((colorScheme == .dark ? 0.12 : 0.14) * clamped),
                    .clear
                ],
                center: UnitPoint(x: 0.72, y: 0.18),
                startRadius: 10,
                endRadius: 380
            )
        }
        .ignoresSafeArea()
    }

    private var baseColor: Color {
        if colorScheme == .dark {
            return Color(red: 0.08, green: 0.09, blue: 0.12)
        } else {
            return Color(red: 0.94, green: 0.955, blue: 0.98)
        }
    }

    private var primaryGlow: Color {
        colorScheme == .dark
            ? Color(red: 0.26, green: 0.48, blue: 0.92)
            : Color(red: 0.42, green: 0.64, blue: 0.98)
    }

    private var secondaryGlow: Color {
        colorScheme == .dark
            ? Color(red: 0.46, green: 0.34, blue: 0.86)
            : Color(red: 0.62, green: 0.56, blue: 0.96)
    }

    private var tertiaryGlow: Color {
        colorScheme == .dark
            ? Color(red: 0.22, green: 0.68, blue: 0.78)
            : Color(red: 0.46, green: 0.82, blue: 0.92)
    }
}

// MARK: - Glass Group Container

/// 在 macOS 26+ 使用原生 `GlassEffectContainer` 融合相邻玻璃形态，低版本透明透传。
struct GlassGroupContainer<Content: View>: View {
    private let spacing: CGFloat?
    private let content: Content

    init(spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content
            }
        } else {
            content
        }
    }
}

// MARK: - Liquid Glass Surface Modifiers

private struct LiquidGlassCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    let cornerRadius: CGFloat
    let tint: Color?
    let interactive: Bool

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .glassEffect(
                    resolvedGlass(tint: tint, interactive: interactive),
                    in: .rect(cornerRadius: cornerRadius, style: .continuous)
                )
        } else {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            content
                .background {
                    shape
                        .fill(.ultraThinMaterial)
                        .overlay {
                            if let tint {
                                shape.fill(tint.opacity(colorScheme == .dark ? 0.14 : 0.08))
                            }
                        }
                }
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.24 : 0.72),
                                Color.white.opacity(colorScheme == .dark ? 0.06 : 0.22)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.8
                    )
                }
                .clipShape(shape)
                .shadow(
                    color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.07),
                    radius: 14,
                    x: 0,
                    y: 6
                )
        }
    }
}

private struct LiquidGlassCapsuleModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    let tint: Color?
    let interactive: Bool

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .glassEffect(
                    resolvedGlass(tint: tint, interactive: interactive),
                    in: .capsule
                )
        } else {
            let shape = Capsule()
            content
                .background {
                    shape
                        .fill(.ultraThinMaterial)
                        .overlay {
                            if let tint {
                                shape.fill(tint.opacity(colorScheme == .dark ? 0.18 : 0.11))
                            }
                        }
                }
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.26 : 0.78),
                                Color.white.opacity(colorScheme == .dark ? 0.07 : 0.25)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
                }
                .clipShape(shape)
                .shadow(
                    color: Color.black.opacity(colorScheme == .dark ? 0.20 : 0.05),
                    radius: 6,
                    x: 0,
                    y: 2
                )
        }
    }
}

private struct LiquidGlassButtonModifier: ViewModifier {
    let prominent: Bool
    let tint: Color?

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                if let tint {
                    content
                        .buttonStyle(.glassProminent)
                        .tint(tint)
                } else {
                    content
                        .buttonStyle(.glassProminent)
                }
            } else {
                if let tint {
                    content
                        .buttonStyle(.glass)
                        .tint(tint)
                } else {
                    content
                        .buttonStyle(.glass)
                }
            }
        } else {
            content
                .buttonStyle(FallbackLiquidGlassButtonStyle(prominent: prominent, tint: tint))
        }
    }
}

private struct FallbackLiquidGlassButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled

    let prominent: Bool
    let tint: Color?

    func makeBody(configuration: Configuration) -> some View {
        let accent = tint ?? Color.accentColor
        let shape = Capsule()

        configuration.label
            .font(.system(size: 12.5, weight: prominent ? .semibold : .medium))
            .foregroundStyle(prominent ? Color.white : (tint ?? Color.primary))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background {
                if prominent {
                    shape.fill(
                        LinearGradient(
                            colors: [accent.opacity(0.95), accent.opacity(0.78)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                } else {
                    shape
                        .fill(.ultraThinMaterial)
                        .overlay {
                            if let tint {
                                shape.fill(tint.opacity(colorScheme == .dark ? 0.16 : 0.10))
                            }
                        }
                }
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(prominent ? 0.42 : (colorScheme == .dark ? 0.25 : 0.72)),
                            Color.white.opacity(prominent ? 0.10 : (colorScheme == .dark ? 0.06 : 0.20))
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
            }
            .clipShape(shape)
            .shadow(
                color: (prominent ? accent : Color.black).opacity(
                    prominent ? 0.25 : (colorScheme == .dark ? 0.18 : 0.06)
                ),
                radius: prominent ? 8 : 5,
                x: 0,
                y: prominent ? 3 : 2
            )
            .opacity(isEnabled ? (configuration.isPressed ? 0.86 : 1.0) : 0.45)
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

@available(macOS 26.0, *)
private func resolvedGlass(tint: Color?, interactive: Bool) -> Glass {
    var glass = Glass.regular
    if let tint {
        glass = glass.tint(tint)
    }
    if interactive {
        glass = glass.interactive()
    }
    return glass
}

// MARK: - View Extensions

extension View {
    /// 应用 Liquid Glass 卡片表面材质（macOS 26+ 原生 `.glassEffect`，低版本 `.ultraThinMaterial` 降级）。
    func liquidGlassCard(
        cornerRadius: CGFloat = 20,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        modifier(
            LiquidGlassCardModifier(
                cornerRadius: cornerRadius,
                tint: tint,
                interactive: interactive
            )
        )
    }

    /// 应用 Liquid Glass 胶囊表面材质（用于状态徽章、工具栏胶囊、预设标签）。
    func liquidGlassCapsule(
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        modifier(
            LiquidGlassCapsuleModifier(
                tint: tint,
                interactive: interactive
            )
        )
    }

    /// 应用 Liquid Glass 按钮样式（macOS 26+ 原生 `.buttonStyle(.glass)` / `.glassProminent`，低版本胶囊玻璃按钮降级）。
    func liquidGlassButton(
        prominent: Bool = false,
        tint: Color? = nil
    ) -> some View {
        modifier(
            LiquidGlassButtonModifier(
                prominent: prominent,
                tint: tint
            )
        )
    }
}

// MARK: - Glass Badge

/// 精致的玻璃状态/规格胶囊，支持可选发光圆点、SF Symbol 图标与色调。
struct GlassBadge: View {
    let text: String
    var systemImage: String?
    var tint: Color?
    var dotColor: Color?
    var isGlowing: Bool
    var compact: Bool

    init(
        _ text: String,
        systemImage: String? = nil,
        tint: Color? = nil,
        dotColor: Color? = nil,
        isGlowing: Bool = false,
        compact: Bool = false
    ) {
        self.text = text
        self.systemImage = systemImage
        self.tint = tint
        self.dotColor = dotColor
        self.isGlowing = isGlowing
        self.compact = compact
    }

    var body: some View {
        HStack(spacing: compact ? 4 : 5) {
            if let dotColor {
                Circle()
                    .fill(dotColor)
                    .frame(width: compact ? 6 : 7, height: compact ? 6 : 7)
                    .shadow(
                        color: isGlowing ? dotColor.opacity(0.7) : .clear,
                        radius: isGlowing ? 4 : 0
                    )
            }

            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: compact ? 9.5 : 10.5, weight: .semibold))
                    .foregroundStyle(tint ?? .secondary)
            }

            Text(text)
                .font(.system(size: compact ? 10.5 : 11.5, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, compact ? 8 : 10)
        .padding(.vertical, compact ? 3.5 : 5)
        .liquidGlassCapsule(tint: tint?.opacity(0.22))
    }
}

// MARK: - Glass Metric Tile

/// 卡片内嵌核心指标块（标题、大号等宽数字、单位、可选副标题）。
struct GlassMetricTile: View {
    @Environment(\.colorScheme) private var colorScheme

    let title: String
    let value: String
    var unit: String?
    var subtitle: String?
    var tint: Color?
    var systemImage: String?

    init(
        title: String,
        value: String,
        unit: String? = nil,
        subtitle: String? = nil,
        tint: Color? = nil,
        systemImage: String? = nil
    ) {
        self.title = title
        self.value = value
        self.unit = unit
        self.subtitle = subtitle
        self.tint = tint
        self.systemImage = systemImage
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(tint ?? .secondary)
                }
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value)
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                if let unit, !unit.isEmpty {
                    Text(unit)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background {
            shape
                .fill(
                    colorScheme == .dark
                        ? Color.white.opacity(0.05)
                        : Color.white.opacity(0.45)
                )
                .overlay {
                    if let tint {
                        shape.fill(tint.opacity(colorScheme == .dark ? 0.10 : 0.06))
                    }
                }
        }
        .overlay {
            shape.strokeBorder(
                Color.white.opacity(colorScheme == .dark ? 0.12 : 0.55),
                lineWidth: 0.6
            )
        }
    }
}

// MARK: - Glass Progress Bar

/// 带柔和光泽的胶囊进度条，用于内存、显存与缓存盘用量展示。
struct GlassProgressBar: View {
    @Environment(\.colorScheme) private var colorScheme

    let progress: Double
    var tint: Color
    var height: CGFloat
    var showGloss: Bool

    init(
        progress: Double,
        tint: Color = .accentColor,
        height: CGFloat = 8,
        showGloss: Bool = true
    ) {
        self.progress = progress
        self.tint = tint
        self.height = height
        self.showGloss = showGloss
    }

    private var clampedProgress: Double {
        max(0, min(progress, 1))
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let fillWidth = clampedProgress > 0
                ? max(height, width * clampedProgress)
                : 0

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(
                        colorScheme == .dark
                            ? Color.white.opacity(0.10)
                            : Color.black.opacity(0.07)
                    )
                    .overlay {
                        Capsule().strokeBorder(
                            Color.white.opacity(colorScheme == .dark ? 0.14 : 0.45),
                            lineWidth: 0.6
                        )
                    }

                if fillWidth > 0 {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [tint.opacity(0.82), tint],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .overlay(alignment: .top) {
                            if showGloss {
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            colors: [Color.white.opacity(0.45), .clear],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                                    .frame(height: max(2, height * 0.45))
                                    .padding(.horizontal, 1.5)
                                    .padding(.top, 0.75)
                            }
                        }
                        .frame(width: min(width, fillWidth))
                        .shadow(color: tint.opacity(0.32), radius: 4, x: 0, y: 1)
                }
            }
            .animation(.easeInOut(duration: 0.35), value: clampedProgress)
        }
        .frame(height: height)
    }
}
