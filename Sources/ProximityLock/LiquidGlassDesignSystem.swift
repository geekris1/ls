import AppKit
import SwiftUI

enum LiquidPalette {
    static func primaryText(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.95) : Color.black.opacity(0.90)
    }

    static func secondaryText(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.66) : Color.black.opacity(0.56)
    }

    static func tertiaryText(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.46) : Color.black.opacity(0.40)
    }

    static func divider(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.08)
    }
}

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
        view.isEmphasized = false
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}

struct LiquidPopoverSurface<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        ZStack {
            WindowGlassBackdrop(
                material: colorScheme == .dark ? .hudWindow : .popover,
                blendingMode: .behindWindow
            )
            .ignoresSafeArea()

            // Optical scrim keeps glass translucent while preventing bright/dark windows behind from washing out text contrast.
            (colorScheme == .dark
                ? Color(red: 0.08, green: 0.09, blue: 0.11).opacity(0.76)
                : Color(red: 0.96, green: 0.97, blue: 0.99).opacity(0.74))
                .allowsHitTesting(false)
                .ignoresSafeArea()

            LinearGradient(
                colors: [
                    Color.white.opacity(colorScheme == .dark ? 0.08 : 0.40),
                    Color.clear
                ],
                startPoint: .top,
                endPoint: UnitPoint(x: 0.5, y: 0.22)
            )
            .allowsHitTesting(false)
            .ignoresSafeArea()

            content
                .foregroundColor(LiquidPalette.primaryText(colorScheme))
        }
    }
}

struct LiquidSection<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    let padding: CGFloat
    let content: Content

    init(padding: CGFloat = 14, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                shape.fill(
                    colorScheme == .dark
                        ? Color.white.opacity(0.075)
                        : Color.white.opacity(0.76)
                )
            )
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(colorScheme == .dark ? 0.20 : 0.95),
                            Color.white.opacity(colorScheme == .dark ? 0.05 : 0.40)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.85
                )
            )
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.22 : 0.05),
                radius: 8,
                x: 0,
                y: 3
            )
    }
}

enum LiquidButtonRole {
    case primary
    case subtle
    case destructive
}

struct LiquidCapsuleButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled

    let role: LiquidButtonRole
    let compact: Bool

    init(role: LiquidButtonRole = .subtle, compact: Bool = true) {
        self.role = role
        self.compact = compact
    }

    func makeBody(configuration: Configuration) -> some View {
        LiquidCapsuleButtonView(
            configuration: configuration,
            role: role,
            compact: compact,
            colorScheme: colorScheme,
            isEnabled: isEnabled
        )
    }
}

private struct LiquidCapsuleButtonView: View {
    let configuration: ButtonStyle.Configuration
    let role: LiquidButtonRole
    let compact: Bool
    let colorScheme: ColorScheme
    let isEnabled: Bool

    @State private var isHovered = false

    var body: some View {
        let shape = Capsule(style: .continuous)
        configuration.label
            .font(.system(size: compact ? 11.5 : 12.5, weight: .medium))
            .foregroundColor(foreground)
            .padding(.horizontal, compact ? 11 : 14)
            .padding(.vertical, compact ? 5 : 7)
            .background(background(shape: shape))
            .overlay(shape.strokeBorder(border, lineWidth: 0.75))
            .opacity(isEnabled ? 1.0 : 0.42)
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.14), value: isHovered)
            .onHover { isHovered = $0 }
    }

    private var foreground: Color {
        switch role {
        case .primary: return .white
        case .subtle: return LiquidPalette.primaryText(colorScheme)
        case .destructive: return Color(red: 1.0, green: 0.36, blue: 0.36)
        }
    }

    @ViewBuilder
    private func background(shape: Capsule) -> some View {
        switch role {
        case .primary:
            shape.fill(
                LinearGradient(
                    colors: [
                        Color.accentColor.opacity(isHovered ? 1.0 : 0.94),
                        Color.accentColor.opacity(isHovered ? 0.88 : 0.82)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        case .subtle:
            shape.fill(
                colorScheme == .dark
                    ? Color.white.opacity(isHovered ? 0.18 : 0.11)
                    : Color.white.opacity(isHovered ? 0.96 : 0.80)
            )
        case .destructive:
            shape.fill(Color.red.opacity(isHovered ? 0.22 : 0.14))
        }
    }

    private var border: Color {
        switch role {
        case .primary:
            return Color.white.opacity(0.32)
        case .subtle:
            return colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.09)
        case .destructive:
            return Color.red.opacity(0.30)
        }
    }
}

struct LiquidCircleIconButton: View {
    @Environment(\.colorScheme) private var colorScheme
    let systemName: String
    let helpText: String
    let isActive: Bool
    let action: () -> Void

    @State private var isHovered = false

    init(
        systemName: String,
        helpText: String,
        isActive: Bool = false,
        action: @escaping () -> Void
    ) {
        self.systemName = systemName
        self.helpText = helpText
        self.isActive = isActive
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(isActive ? .white : LiquidPalette.primaryText(colorScheme))
                .frame(width: 28, height: 28)
                .background(
                    Circle().fill(
                        isActive
                            ? Color.accentColor
                            : (colorScheme == .dark
                                ? Color.white.opacity(isHovered ? 0.18 : 0.11)
                                : Color.white.opacity(isHovered ? 0.96 : 0.78))
                    )
                )
                .overlay(
                    Circle().strokeBorder(
                        isActive
                            ? Color.white.opacity(0.34)
                            : (colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.09)),
                        lineWidth: 0.75
                    )
                )
        }
        .buttonStyle(.plain)
        .help(helpText)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
        .overlay(alignment: .topTrailing) {
            if isHovered {
                Text(helpText)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(LiquidPalette.primaryText(colorScheme))
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        Capsule(style: .continuous)
                            .fill(colorScheme == .dark ? Color(red: 0.13, green: 0.14, blue: 0.17).opacity(0.95) : Color.white.opacity(0.96))
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(
                                colorScheme == .dark ? Color.white.opacity(0.20) : Color.black.opacity(0.10),
                                lineWidth: 0.75
                            )
                    )
                    .shadow(color: Color.black.opacity(0.24), radius: 8, x: 0, y: 3)
                    .offset(y: 34)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .topTrailing)))
            }
        }
        .zIndex(isHovered ? 30 : 0)
    }
}

struct LiquidSlider: View {
    @Environment(\.colorScheme) private var colorScheme
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double

    @State private var isDragging = false

    init(value: Binding<Double>, in range: ClosedRange<Double>, step: Double) {
        self._value = value
        self.range = range
        self.step = step
    }

    private var normalized: CGFloat {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        let ratio = (value - range.lowerBound) / span
        return CGFloat(min(max(ratio, 0), 1))
    }

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            let knobWidth: CGFloat = 22
            let knobHeight: CGFloat = 14
            let travel = max(width - knobWidth, 1)
            let knobX = travel * normalized
            let fillWidth = knobX + knobWidth * 0.5

            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(
                        colorScheme == .dark
                            ? Color.white.opacity(0.16)
                            : Color.black.opacity(0.12)
                    )
                    .frame(height: 6)

                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor.opacity(0.80), Color.accentColor],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: max(fillWidth, 6), height: 6)

                Capsule(style: .continuous)
                    .fill(Color.white)
                    .frame(width: knobWidth, height: knobHeight)
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(Color.black.opacity(0.12), lineWidth: 0.5)
                    )
                    .shadow(color: Color.black.opacity(isDragging ? 0.30 : 0.20), radius: isDragging ? 5 : 3, x: 0, y: 1.5)
                    .scaleEffect(isDragging ? 1.06 : 1.0)
                    .offset(x: knobX)
                    .animation(.easeOut(duration: 0.12), value: isDragging)
            }
            .frame(height: 18)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        isDragging = true
                        let x = min(max(gesture.location.x - knobWidth * 0.5, 0), travel)
                        let ratio = Double(x / travel)
                        let raw = range.lowerBound + ratio * (range.upperBound - range.lowerBound)
                        let stepped = (raw / step).rounded() * step
                        value = min(max(stepped, range.lowerBound), range.upperBound)
                    }
                    .onEnded { _ in
                        isDragging = false
                    }
            )
        }
        .frame(height: 18)
    }
}

struct ProximityDistanceBar: View {
    @Environment(\.colorScheme) private var colorScheme

    let currentMeters: Double?
    let unlockMeters: Double
    let lockMeters: Double

    private var maxMeters: Double {
        max(6.0, ceil((lockMeters + 1.5) * 2.0) / 2.0)
    }

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { proxy in
                let width = max(proxy.size.width, 1)
                let unlockX = width * CGFloat(min(max(unlockMeters / maxMeters, 0.05), 0.90))
                let lockX = width * CGFloat(min(max(lockMeters / maxMeters, 0.12), 0.96))
                let dotX: CGFloat? = currentMeters.map { m in
                    width * CGFloat(min(max(m / maxMeters, 0.02), 0.98))
                }

                ZStack(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(
                            colorScheme == .dark
                                ? Color.white.opacity(0.16)
                                : Color.black.opacity(0.10)
                        )
                        .frame(height: 6)

                    Capsule(style: .continuous)
                        .fill(Color.accentColor.opacity(0.65))
                        .frame(width: max(unlockX, 8), height: 6)

                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color.accentColor)
                        .frame(width: 2, height: 12)
                        .offset(x: unlockX - 1)

                    RoundedRectangle(cornerRadius: 1)
                        .fill(LiquidPalette.secondaryText(colorScheme))
                        .frame(width: 2, height: 12)
                        .offset(x: lockX - 1)

                    if let dotX {
                        Circle()
                            .fill(dotColor)
                            .frame(width: 13, height: 13)
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.white, lineWidth: 2)
                            )
                            .shadow(color: Color.black.opacity(0.26), radius: 3, x: 0, y: 1)
                            .offset(x: dotX - 6.5)
                            .animation(.spring(response: 0.30, dampingFraction: 0.84), value: dotX)
                    }
                }
                .frame(height: 16)
            }
            .frame(height: 16)

            HStack {
                Text(String(format: "坐下解锁 ≤ %.1fm", unlockMeters))
                    .foregroundColor(colorScheme == .dark ? Color(red: 0.42, green: 0.72, blue: 1.0) : .accentColor)
                Spacer()
                Text(String(format: "离开锁屏 ≥ %.1fm", lockMeters))
                    .foregroundColor(LiquidPalette.secondaryText(colorScheme))
            }
            .font(.system(size: 11, weight: .medium))
            .monospacedDigit()
        }
    }

    private var dotColor: Color {
        guard let meters = currentMeters else { return .secondary }
        return meters <= unlockMeters ? .green : .accentColor
    }
}
