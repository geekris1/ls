import AppKit
import SwiftUI

struct WindowGlassBackdrop: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    init(
        material: NSVisualEffectView.Material = .hudWindow,
        blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    ) {
        self.material = material
        self.blendingMode = blendingMode
    }

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.isEmphasized = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}

struct LiquidWindowCanvas<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    let accentTint: Color
    let content: Content

    init(accentTint: Color = .accentColor, @ViewBuilder content: () -> Content) {
        self.accentTint = accentTint
        self.content = content()
    }

    var body: some View {
        ZStack {
            WindowGlassBackdrop(material: .hudWindow, blendingMode: .behindWindow)
                .ignoresSafeArea()

            ambientRefractionLayer
                .ignoresSafeArea()

            content
        }
    }

    private var ambientRefractionLayer: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            let tintOpacity = colorScheme == .dark ? 0.14 : 0.10
            let sheenOpacity = colorScheme == .dark ? 0.08 : 0.30

            ZStack {
                RadialGradient(
                    colors: [accentTint.opacity(tintOpacity), .clear],
                    center: .topLeading,
                    startRadius: 10,
                    endRadius: max(w, h) * 0.72
                )

                RadialGradient(
                    colors: [Color.white.opacity(sheenOpacity), .clear],
                    center: .topTrailing,
                    startRadius: 8,
                    endRadius: max(w, h) * 0.55
                )

                LinearGradient(
                    colors: [
                        Color.white.opacity(colorScheme == .dark ? 0.05 : 0.18),
                        .clear,
                        Color.black.opacity(colorScheme == .dark ? 0.16 : 0.03)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .allowsHitTesting(false)
        }
    }
}

struct GlassSurface<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    let cornerRadius: CGFloat
    let padding: CGFloat
    let content: Content

    init(
        cornerRadius: CGFloat = 16,
        padding: CGFloat = 18,
        @ViewBuilder content: () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .padding(padding)
            .background(
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.10 : 0.42),
                                Color.white.opacity(colorScheme == .dark ? 0.03 : 0.14)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                }
            )
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(colorScheme == .dark ? 0.36 : 0.78),
                            Color.white.opacity(colorScheme == .dark ? 0.08 : 0.22),
                            Color.white.opacity(colorScheme == .dark ? 0.18 : 0.46)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
            )
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.26 : 0.08),
                radius: 16,
                x: 0,
                y: 8
            )
    }
}

enum GlassButtonVariant {
    case primary
    case secondary
    case destructive
}

struct GlassPillButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled

    let variant: GlassButtonVariant
    let compact: Bool

    init(variant: GlassButtonVariant = .secondary, compact: Bool = false) {
        self.variant = variant
        self.compact = compact
    }

    func makeBody(configuration: Configuration) -> some View {
        GlassPillButtonBody(
            configuration: configuration,
            variant: variant,
            compact: compact,
            colorScheme: colorScheme,
            isEnabled: isEnabled
        )
    }
}

private struct GlassPillButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let variant: GlassButtonVariant
    let compact: Bool
    let colorScheme: ColorScheme
    let isEnabled: Bool

    @State private var isHovered = false

    var body: some View {
        let capsule = Capsule(style: .continuous)
        configuration.label
            .font(compact ? .system(size: 12, weight: .medium) : .system(size: 13, weight: .medium))
            .foregroundColor(foregroundColor)
            .padding(.horizontal, compact ? 12 : 16)
            .padding(.vertical, compact ? 6 : 8)
            .background(backgroundView(shape: capsule))
            .overlay(
                capsule.strokeBorder(borderGradient, lineWidth: 1)
            )
            .opacity(isEnabled ? 1.0 : 0.45)
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.78), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.15), value: isHovered)
            .onHover { hovering in
                isHovered = hovering
            }
    }

    private var foregroundColor: Color {
        switch variant {
        case .primary:
            return .white
        case .secondary:
            return .primary
        case .destructive:
            return Color.red
        }
    }

    @ViewBuilder
    private func backgroundView(shape: Capsule) -> some View {
        switch variant {
        case .primary:
            ZStack {
                shape.fill(
                    LinearGradient(
                        colors: [
                            Color.accentColor.opacity(isHovered ? 0.96 : 0.88),
                            Color.accentColor.opacity(isHovered ? 0.80 : 0.72)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                shape.fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.28), .clear],
                        startPoint: .top,
                        endPoint: .center
                    )
                )
            }
        case .secondary:
            ZStack {
                shape.fill(.thinMaterial)
                shape.fill(
                    Color.white.opacity(
                        colorScheme == .dark
                            ? (isHovered ? 0.14 : 0.08)
                            : (isHovered ? 0.65 : 0.42)
                    )
                )
            }
        case .destructive:
            ZStack {
                shape.fill(.thinMaterial)
                shape.fill(Color.red.opacity(isHovered ? 0.20 : 0.12))
            }
        }
    }

    private var borderGradient: LinearGradient {
        switch variant {
        case .primary:
            return LinearGradient(
                colors: [Color.white.opacity(0.55), Color.white.opacity(0.14)],
                startPoint: .top,
                endPoint: .bottom
            )
        case .secondary:
            return LinearGradient(
                colors: [
                    Color.white.opacity(colorScheme == .dark ? 0.30 : 0.75),
                    Color.white.opacity(colorScheme == .dark ? 0.10 : 0.28)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        case .destructive:
            return LinearGradient(
                colors: [Color.red.opacity(0.45), Color.red.opacity(0.18)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }
}

struct LiquidSegmentedControl<Option: Hashable & Identifiable>: View {
    @Environment(\.colorScheme) private var colorScheme
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> String
    let icon: (Option) -> String

    @Namespace private var pillNamespace

    var body: some View {
        let trackShape = Capsule(style: .continuous)
        HStack(spacing: 3) {
            ForEach(options) { option in
                let isSelected = option == selection
                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        selection = option
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: icon(option))
                            .font(.system(size: 11, weight: .semibold))
                        Text(title(option))
                            .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    }
                    .foregroundColor(isSelected ? .primary : .secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        Group {
                            if isSelected {
                                Capsule(style: .continuous)
                                    .fill(.regularMaterial)
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .fill(Color.white.opacity(colorScheme == .dark ? 0.14 : 0.62))
                                    )
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .strokeBorder(
                                                Color.white.opacity(colorScheme == .dark ? 0.34 : 0.82),
                                                lineWidth: 0.9
                                            )
                                    )
                                    .shadow(
                                        color: Color.black.opacity(colorScheme == .dark ? 0.24 : 0.08),
                                        radius: 6,
                                        x: 0,
                                        y: 2
                                    )
                                    .matchedGeometryEffect(id: "liquid-tab-pill", in: pillNamespace)
                            }
                        }
                    )
                    .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            ZStack {
                trackShape.fill(.ultraThinMaterial)
                trackShape.fill(Color.black.opacity(colorScheme == .dark ? 0.22 : 0.05))
            }
        )
        .overlay(
            trackShape.strokeBorder(
                Color.white.opacity(colorScheme == .dark ? 0.18 : 0.55),
                lineWidth: 0.8
            )
        )
    }
}

struct StatusIndicatorBadge: View {
    let text: String
    let tint: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(tint)
                .frame(width: 7, height: 7)
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule(style: .continuous)
                .fill(tint.opacity(0.14))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(tint.opacity(0.32), lineWidth: 0.8)
        )
    }
}

struct ProximityRangeTrack: View {
    @Environment(\.colorScheme) private var colorScheme

    let currentMeters: Double?
    let unlockMeters: Double
    let lockMeters: Double

    private var maxScaleMeters: Double {
        max(6.0, ceil((lockMeters + 1.5) * 2.0) / 2.0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { proxy in
                let width = max(proxy.size.width, 1)
                let unlockRatio = CGFloat(min(max(unlockMeters / maxScaleMeters, 0.04), 0.92))
                let lockRatio = CGFloat(min(max(lockMeters / maxScaleMeters, unlockRatio + 0.06), 0.96))

                let unlockX = width * unlockRatio
                let lockX = width * lockRatio
                let markerX: CGFloat? = currentMeters.map { meters in
                    let clamped = min(max(meters / maxScaleMeters, 0.015), 0.985)
                    return width * CGFloat(clamped)
                }

                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.08))
                        .frame(height: 10)

                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.green.opacity(0.65), Color.accentColor.opacity(0.55)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(unlockX, 12), height: 10)

                    Rectangle()
                        .fill(Color.orange.opacity(0.22))
                        .frame(width: max(width - lockX, 0), height: 10)
                        .offset(x: lockX)
                        .clipShape(Capsule(style: .continuous))

                    thresholdTick(color: .accentColor)
                        .offset(x: unlockX - 1)

                    thresholdTick(color: .orange)
                        .offset(x: lockX - 1)

                    if let markerX {
                        Circle()
                            .fill(markerColor)
                            .frame(width: 16, height: 16)
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.white.opacity(0.9), lineWidth: 2)
                            )
                            .shadow(color: markerColor.opacity(0.45), radius: 6, x: 0, y: 2)
                            .offset(x: markerX - 8)
                            .animation(.spring(response: 0.35, dampingFraction: 0.82), value: markerX)
                    }
                }
                .frame(height: 20)
            }
            .frame(height: 20)

            HStack {
                Text("桌前 0m")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                Spacer()
                Text(String(format: "解锁线 %.1fm", unlockMeters))
                    .font(.caption2)
                    .foregroundColor(.accentColor)
                Spacer()
                Text(String(format: "锁屏线 %.1fm", lockMeters))
                    .font(.caption2)
                    .foregroundColor(.orange)
                Spacer()
                Text(String(format: "%.0fm+", maxScaleMeters))
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            .monospacedDigit()
        }
    }

    private var markerColor: Color {
        guard let meters = currentMeters else { return .secondary }
        if meters <= unlockMeters {
            return .green
        }
        if meters >= lockMeters {
            return .orange
        }
        return .accentColor
    }

    private func thresholdTick(color: Color) -> some View {
        RoundedRectangle(cornerRadius: 1)
            .fill(color)
            .frame(width: 2, height: 16)
    }
}
