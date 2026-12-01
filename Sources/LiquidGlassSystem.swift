import AppKit
import SwiftUI

/// Property-wrapper alias for `SwiftUI.State` so macOS 27 Command Line Tools
/// (which omits the Xcode `SwiftUIMacros` plugin) compiles cleanly with zero Xcode dependency.
typealias ViewState<Value> = SwiftUI.State<Value>

// MARK: - Minimalist Status Accent (Single Focused Brand Hue)

extension AppStatus {
    var stageAccent: Color {
        if !exists {
            return Color(red: 0.96, green: 0.56, blue: 0.18)
        }
        if isLocalized {
            return Color(red: 0.12, green: 0.72, blue: 0.52)
        }
        return Color(red: 0.20, green: 0.48, blue: 0.98)
    }
}

// MARK: - Dual-Track macOS 26/27 Liquid Glass Control Primitives

struct LiquidGlassGroup<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    init(spacing: CGFloat = 8, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
        #else
        content()
        #endif
    }
}

extension View {
    @ViewBuilder
    func liquidGlassCapsule(
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let base = Glass.regular
            let tinted = tint.map { base.tint($0) } ?? base
            let finalGlass = interactive ? tinted.interactive() : tinted
            self.glassEffect(finalGlass, in: .capsule)
        } else {
            self.legacyGlassCapsule(tint: tint)
        }
        #else
        self.legacyGlassCapsule(tint: tint)
        #endif
    }

    @ViewBuilder
    func liquidGlassSurface(
        tint: Color? = nil,
        interactive: Bool = false,
        cornerRadius: CGFloat = 20
    ) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let base = Glass.regular
            let tinted = tint.map { base.tint($0) } ?? base
            let finalGlass = interactive ? tinted.interactive() : tinted
            self.glassEffect(finalGlass, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            self.hairlinePanel(cornerRadius: cornerRadius)
        }
        #else
        self.hairlinePanel(cornerRadius: cornerRadius)
        #endif
    }

    @ViewBuilder
    func liquidProminentButtonStyle(tint: Color) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self
                .buttonStyle(.glassProminent)
                .tint(tint)
        } else {
            self
                .buttonStyle(.borderedProminent)
                .tint(tint)
        }
        #else
        self
            .buttonStyle(.borderedProminent)
            .tint(tint)
        #endif
    }

    @ViewBuilder
    func liquidSecondaryButtonStyle(tint: Color? = nil) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            if let tint {
                self
                    .buttonStyle(.glass)
                    .tint(tint)
            } else {
                self.buttonStyle(.glass)
            }
        } else {
            if let tint {
                self
                    .buttonStyle(.bordered)
                    .tint(tint)
            } else {
                self.buttonStyle(.bordered)
            }
        }
        #else
        if let tint {
            self
                .buttonStyle(.bordered)
                .tint(tint)
        } else {
            self.buttonStyle(.bordered)
        }
        #endif
    }

    @ViewBuilder
    func liquidWindowBackground() -> some View {
        if #available(macOS 15.0, *) {
            self.containerBackground(.ultraThinMaterial, for: .window)
        } else {
            self
        }
    }

    /// Raycast-style ultra-clean recessed monochrome surface (0.5pt hairline border, zero heavy blur or shadow).
    func hairlinePanel(cornerRadius: CGFloat = 14) -> some View {
        modifier(HairlinePanelModifier(cornerRadius: cornerRadius))
    }

    private func legacyGlassCapsule(tint: Color?) -> some View {
        self
            .background {
                ZStack {
                    Capsule().fill(.regularMaterial)
                    if let tint {
                        Capsule().fill(tint.opacity(0.14))
                    }
                }
            }
            .overlay {
                Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.8)
            }
    }
}

private struct HairlinePanelModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let isDark = colorScheme == .dark
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(
                isDark ? Color.white.opacity(0.05) : Color.black.opacity(0.032),
                in: shape
            )
            .overlay {
                shape.strokeBorder(
                    isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.075),
                    lineWidth: 0.75
                )
            }
    }
}

// MARK: - Raycast Minimalist Glass Backdrop (Static Cached Surface, Zero Tab-Switch Re-Rasterization)

struct MinimalistGlassCanvas: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        (isDark
            ? Color(red: 0.075, green: 0.082, blue: 0.105).opacity(0.76)
            : Color(red: 0.965, green: 0.970, blue: 0.980).opacity(0.68))
            .ignoresSafeArea()
    }
}

/// Prevents AppKit's `isMovableByWindowBackground` / titlebar drag recognizer from
/// hijacking or delaying clicks on interactive top-bar pills and icon buttons.
struct WindowDragBlocker: NSViewRepresentable {
    final class BlockingNSView: NSView {
        override var mouseDownCanMoveWindow: Bool { false }
    }

    func makeNSView(context: Context) -> NSView {
        BlockingNSView()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// Instant-response button style for top-bar pills (zero drag hesitation + crisp press feedback).
struct InstantPillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.68 : 1.0)
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeOut(duration: 0.08), value: configuration.isPressed)
    }
}

// MARK: - CleanMyMac Hero Emblem (Antigravity Rainbow Mark + Liquid Glass "中" Jewel)

struct AntigravityHeroEmblem: View {
    let status: AppStatus
    let isBusy: Bool
    var size: CGFloat = 86

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var pulse = false

    private static let antigravityMarkImage: NSImage? = {
        if let url = Bundle.main.url(forResource: "antigravity_mark", withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        return nil
    }()

    var body: some View {
        let accent = status.stageAccent
        let corner = size * 0.24
        let badgeSize = size * 0.40

        ZStack {
            // Localized subtle status halo directly behind the emblem (no full-window redraw on tab switch)
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            accent.opacity(colorScheme == .dark ? 0.20 : 0.14),
                            accent.opacity(colorScheme == .dark ? 0.05 : 0.03),
                            Color.clear,
                        ],
                        center: .center,
                        startRadius: size * 0.18,
                        endRadius: size * 1.45
                    )
                )
                .frame(width: size * 2.6, height: size * 2.6)
                .allowsHitTesting(false)

            // Delicate status aura ring (animates gently ONLY while busy)
            RoundedRectangle(cornerRadius: corner + 8, style: .continuous)
                .strokeBorder(
                    accent.opacity(isBusy ? (pulse ? 0.55 : 0.18) : (colorScheme == .dark ? 0.22 : 0.18)),
                    lineWidth: isBusy ? 1.8 : 1.0
                )
                .frame(width: size + 16, height: size + 16)
                .scaleEffect(isBusy && pulse ? 1.045 : 1.0)

            // Main Deep Obsidian-Sapphire Liquid Glass squircle
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.048, green: 0.072, blue: 0.155),
                        Color(red: 0.080, green: 0.128, blue: 0.265),
                        Color(red: 0.112, green: 0.195, blue: 0.390),
                    ],
                    startPoint: .bottomLeading,
                    endPoint: .topTrailing
                )

                // Top-left specular sheen
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.24),
                        Color.white.opacity(0.04),
                        Color.clear,
                    ],
                    startPoint: .topLeading,
                    endPoint: .center
                )

                // Official Antigravity rainbow "A" mark
                if let markImg = Self.antigravityMarkImage {
                    Image(nsImage: markImg)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: size * 0.65, height: size * 0.65)
                        .offset(x: -size * 0.035, y: -size * 0.035)
                        .shadow(color: Color(red: 0.16, green: 0.48, blue: 1.0).opacity(0.45), radius: 6, y: 2)
                } else {
                    Text("A")
                        .font(.system(size: size * 0.50, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                }

                // Subtle 4-point sparkle top-right
                Image(systemName: "sparkle")
                    .font(.system(size: size * 0.12, weight: .bold))
                    .foregroundStyle(.white.opacity(0.86))
                    .offset(x: size * 0.30, y: -size * 0.30)

                // Bottom-right Liquid Glass "中" lens badge
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.10, green: 0.72, blue: 0.92),
                                    Color(red: 0.16, green: 0.44, blue: 0.96),
                                    Color(red: 0.24, green: 0.26, blue: 0.82),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.86), Color.cyan.opacity(0.38)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: max(1.0, size * 0.018)
                        )
                    Text("中")
                        .font(.system(size: badgeSize * 0.56, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.32), radius: 1.5, y: 0.8)
                }
                .frame(width: badgeSize, height: badgeSize)
                .shadow(color: .black.opacity(0.42), radius: 4, y: 2)
                .offset(x: size * 0.22, y: size * 0.22)
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.54), Color.white.opacity(0.12)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.0
                    )
            }
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.40 : 0.14), radius: 14, y: 7)
        }
        .frame(width: size + 18, height: size + 18)
        .onChange(of: isBusy) { _, busy in
            guard !reduceMotion else {
                pulse = false
                return
            }
            if busy {
                withAnimation(.easeInOut(duration: 1.3).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            } else {
                withAnimation(.easeOut(duration: 0.2)) {
                    pulse = false
                }
            }
        }
    }
}

// MARK: - Idempotent macOS Window Chrome Configurator

struct WindowStyleConfigurator: NSViewRepresentable {
    final class Coordinator {
        var configuredWindowNumber: Int?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            configureOnce(window: view.window, coordinator: context.coordinator)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard context.coordinator.configuredWindowNumber == nil else { return }
        DispatchQueue.main.async {
            configureOnce(window: nsView.window, coordinator: context.coordinator)
        }
    }

    private func configureOnce(window: NSWindow?, coordinator: Coordinator) {
        guard let window else { return }
        guard coordinator.configuredWindowNumber != window.windowNumber else { return }
        coordinator.configuredWindowNumber = window.windowNumber
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        if !window.styleMask.contains(.fullSizeContentView) {
            window.styleMask.insert(.fullSizeContentView)
        }
    }
}
