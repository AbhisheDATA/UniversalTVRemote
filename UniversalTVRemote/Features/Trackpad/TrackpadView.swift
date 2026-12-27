#if canImport(SwiftUI)
import SwiftUI

/// Dark glass touchpad supporting continuous pointer deltas, discrete swipe D-pad ticks,
/// single-tap OK selection, and quick Back/Home navigation buttons.
public struct TrackpadView: View {
    public let onMove: (Double, Double) -> Void
    public let onTap: () -> Void
    public let onSwipeDirection: (TVRemoteCommand) -> Void
    public let onBack: () -> Void
    public let onHome: () -> Void

    private let swipeThreshold: CGFloat = 42
    private let tapMaxDistance: CGFloat = 10

    @State private var touchLocation: CGPoint?
    @State private var previousDragLocation: CGPoint?
    @State private var swipeAnchorLocation: CGPoint?
    @State private var didFireSwipe = false

    @State private var rippleLocation: CGPoint?
    @State private var rippleScale: CGFloat = 0.25
    @State private var rippleOpacity: Double = 0.0

    @State private var activeSwipeHint: TVRemoteCommand?
    @State private var showTapBadge = false
    @State private var hintClearTask: Task<Void, Never>?
    @State private var tapBadgeTask: Task<Void, Never>?

    public init(
        onMove: @escaping (Double, Double) -> Void,
        onTap: @escaping () -> Void,
        onSwipeDirection: @escaping (TVRemoteCommand) -> Void,
        onBack: @escaping () -> Void,
        onHome: @escaping () -> Void
    ) {
        self.onMove = onMove
        self.onTap = onTap
        self.onSwipeDirection = onSwipeDirection
        self.onBack = onBack
        self.onHome = onHome
    }

    public var body: some View {
        VStack(spacing: 14) {
            touchSurface
                .frame(maxWidth: .infinity, minHeight: 280, maxHeight: .infinity)

            footerButtons
        }
        .padding(.horizontal, RemoteTheme.screenPadding)
        .padding(.vertical, 10)
        .onDisappear {
            hintClearTask?.cancel()
            tapBadgeTask?.cancel()
        }
    }

    // MARK: - Touch Surface

    private var touchSurface: some View {
        GeometryReader { geometry in
            let size = geometry.size

            ZStack {
                // Dark glass base
                RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusLarge, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(hex: "#191C26"),
                                Color(hex: "#101219")
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                // Subtle grid dot pattern
                Canvas { context, canvasSize in
                    let spacing: CGFloat = 24
                    let dotRadius: CGFloat = 1.25
                    let cols = Int(canvasSize.width / spacing)
                    let rows = Int(canvasSize.height / spacing)

                    let xOffset = (canvasSize.width - CGFloat(max(cols - 1, 0)) * spacing) / 2
                    let yOffset = (canvasSize.height - CGFloat(max(rows - 1, 0)) * spacing) / 2

                    for row in 0..<rows {
                        for col in 0..<cols {
                            let x = xOffset + CGFloat(col) * spacing
                            let y = yOffset + CGFloat(row) * spacing
                            let rect = CGRect(
                                x: x - dotRadius,
                                y: y - dotRadius,
                                width: dotRadius * 2,
                                height: dotRadius * 2
                            )
                            let dx = x - canvasSize.width / 2
                            let dy = y - canvasSize.height / 2
                            let normalizedDist = min(1.0, hypot(dx, dy) / max(canvasSize.width, canvasSize.height) * 1.45)
                            let alpha = max(0.03, 0.14 * (1.0 - normalizedDist))
                            context.fill(
                                Path(ellipseIn: rect),
                                with: .color(Color.white.opacity(alpha))
                            )
                        }
                    }
                }
                .allowsHitTesting(false)

                // Subtle ambient glow trailing finger
                if let loc = touchLocation {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    RemoteTheme.miOrange.opacity(0.32),
                                    RemoteTheme.miOrange.opacity(0.08),
                                    .clear
                                ],
                                center: .center,
                                startRadius: 4,
                                endRadius: 88
                            )
                        )
                        .frame(width: 176, height: 176)
                        .position(loc)
                        .allowsHitTesting(false)

                    Circle()
                        .strokeBorder(RemoteTheme.miOrange.opacity(0.65), lineWidth: 1.5)
                        .background(Circle().fill(RemoteTheme.miOrange.opacity(0.18)))
                        .frame(width: 34, height: 34)
                        .position(loc)
                        .allowsHitTesting(false)
                }

                // Expanding tap/swipe ripple
                if let rippleLoc = rippleLocation, rippleOpacity > 0.01 {
                    Circle()
                        .stroke(RemoteTheme.miOrange.opacity(rippleOpacity), lineWidth: 2)
                        .frame(width: 96, height: 96)
                        .scaleEffect(rippleScale)
                        .position(rippleLoc)
                        .allowsHitTesting(false)
                }

                // Directional edge arrow hints
                directionalHints(in: size)
                    .allowsHitTesting(false)

                // Center OK feedback pill on tap
                if showTapBadge {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                        Text("OK")
                            .font(.caption.weight(.bold))
                    }
                    .foregroundColor(RemoteTheme.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(
                        Capsule()
                            .fill(RemoteTheme.miOrange.opacity(0.28))
                            .overlay(Capsule().stroke(RemoteTheme.miOrange.opacity(0.65), lineWidth: 1))
                    )
                    .transition(.scale(scale: 0.85).combined(with: .opacity))
                    .allowsHitTesting(false)
                }

                // Bottom legend
                VStack {
                    HStack(spacing: 6) {
                        Image(systemName: "hand.draw")
                            .font(.caption2)
                        Text("Touchpad")
                            .font(.caption2.weight(.semibold))
                            .textCase(.uppercase)
                            .tracking(1.1)
                    }
                    .foregroundColor(RemoteTheme.textTertiary)
                    .padding(.top, 16)

                    Spacer()

                    Text("Swipe to navigate • Tap to select")
                        .font(.caption.weight(.medium))
                        .foregroundColor(RemoteTheme.textTertiary)
                        .padding(.bottom, 16)
                }
                .allowsHitTesting(false)
            }
            .clipShape(RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusLarge, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusLarge, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [
                                RemoteTheme.surfaceHighlight,
                                RemoteTheme.surfaceStroke,
                                Color.white.opacity(0.03)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.2
                    )
            )
            .shadow(color: Color.black.opacity(0.45), radius: 14, x: 0, y: 8)
            .contentShape(RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusLarge, style: .continuous))
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        handleDragChanged(value, bounds: size)
                    }
                    .onEnded { value in
                        handleDragEnded(value, bounds: size)
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("TV Touchpad")
            .accessibilityHint("Swipe in any direction to navigate, or double tap to select OK")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                triggerTap(at: CGPoint(x: size.width / 2, y: size.height / 2))
            }
        }
    }

    private func directionalHints(in size: CGSize) -> some View {
        ZStack {
            hintChevron(systemName: "chevron.up", command: .up)
                .position(x: size.width / 2, y: 52)
            hintChevron(systemName: "chevron.down", command: .down)
                .position(x: size.width / 2, y: max(52, size.height - 50))
            hintChevron(systemName: "chevron.left", command: .left)
                .position(x: 28, y: size.height / 2)
            hintChevron(systemName: "chevron.right", command: .right)
                .position(x: max(28, size.width - 28), y: size.height / 2)
        }
    }

    private func hintChevron(systemName: String, command: TVRemoteCommand) -> some View {
        let isActive = activeSwipeHint == command
        return Image(systemName: systemName)
            .font(.system(size: isActive ? 20 : 14, weight: isActive ? .bold : .medium))
            .foregroundColor(isActive ? RemoteTheme.miOrange : RemoteTheme.textTertiary.opacity(0.45))
            .shadow(color: isActive ? RemoteTheme.miOrange.opacity(0.75) : .clear, radius: 8)
            .scaleEffect(isActive ? 1.18 : 1.0)
            .animation(.spring(response: 0.2, dampingFraction: 0.7), value: isActive)
    }

    // MARK: - Footer Controls

    private var footerButtons: some View {
        HStack(spacing: 12) {
            Button(action: onBack) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.subheadline.weight(.semibold))
                    Text("Back")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundColor(RemoteTheme.textPrimary)
                .frame(maxWidth: .infinity, minHeight: RemoteTheme.buttonMinTapSize)
                .remoteCard(cornerRadius: RemoteTheme.cornerRadiusMedium)
            }
            .buttonStyle(TactileButtonStyle(glowColor: RemoteTheme.miOrange))
            .accessibilityLabel("Back")

            Button {
                triggerTap(at: nil)
            } label: {
                Text("OK")
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(RemoteTheme.textPrimary)
                    .frame(width: 72, height: RemoteTheme.buttonMinTapSize)
                    .background(
                        RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusMedium, style: .continuous)
                            .fill(RemoteTheme.miOrange.opacity(0.22))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: RemoteTheme.cornerRadiusMedium, style: .continuous)
                            .stroke(RemoteTheme.miOrange.opacity(0.55), lineWidth: 1)
                    )
            }
            .buttonStyle(TactileButtonStyle(pressedScale: 0.91, glowColor: RemoteTheme.miOrange))
            .accessibilityLabel("Select OK")

            Button(action: onHome) {
                HStack(spacing: 8) {
                    Image(systemName: "house.fill")
                        .font(.subheadline.weight(.semibold))
                    Text("Home")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundColor(RemoteTheme.textPrimary)
                .frame(maxWidth: .infinity, minHeight: RemoteTheme.buttonMinTapSize)
                .remoteCard(cornerRadius: RemoteTheme.cornerRadiusMedium)
            }
            .buttonStyle(TactileButtonStyle(glowColor: RemoteTheme.miOrange))
            .accessibilityLabel("Home")
        }
    }

    // MARK: - Gesture Handling

    private func clamped(_ point: CGPoint, in bounds: CGSize) -> CGPoint {
        CGPoint(
            x: min(max(point.x, 12), max(12, bounds.width - 12)),
            y: min(max(point.y, 12), max(12, bounds.height - 12))
        )
    }

    private func handleDragChanged(_ value: DragGesture.Value, bounds: CGSize) {
        let current = clamped(value.location, in: bounds)
        touchLocation = current

        if let prev = previousDragLocation {
            let dx = Double(current.x - prev.x)
            let dy = Double(current.y - prev.y)
            if (abs(dx) > 0.25 || abs(dy) > 0.25), dx.isFinite, dy.isFinite {
                onMove(dx, dy)
            }
        } else {
            swipeAnchorLocation = current
            emitRipple(at: current)
        }
        previousDragLocation = current

        let anchor = swipeAnchorLocation ?? clamped(value.startLocation, in: bounds)
        let deltaX = current.x - anchor.x
        let deltaY = current.y - anchor.y

        if hypot(deltaX, deltaY) >= swipeThreshold {
            let direction: TVRemoteCommand
            if abs(deltaX) >= abs(deltaY) {
                direction = deltaX > 0 ? .right : .left
            } else {
                direction = deltaY > 0 ? .down : .up
            }

            didFireSwipe = true
            swipeAnchorLocation = current
            showSwipeHint(direction)
            emitRipple(at: current)
            onSwipeDirection(direction)
        }
    }

    private func handleDragEnded(_ value: DragGesture.Value, bounds: CGSize) {
        let totalDistance = hypot(value.translation.width, value.translation.height)
        let releasePoint = clamped(value.location, in: bounds)

        if !didFireSwipe && totalDistance < tapMaxDistance {
            triggerTap(at: releasePoint)
        }

        withAnimation(.easeOut(duration: 0.22)) {
            touchLocation = nil
        }
        previousDragLocation = nil
        swipeAnchorLocation = nil
        didFireSwipe = false
    }

    private func triggerTap(at point: CGPoint?) {
        if let point {
            emitRipple(at: point)
        }
        onTap()

        tapBadgeTask?.cancel()
        withAnimation(.spring(response: 0.2, dampingFraction: 0.72)) {
            showTapBadge = true
        }
        tapBadgeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 550_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                showTapBadge = false
            }
        }
    }

    private func showSwipeHint(_ direction: TVRemoteCommand) {
        hintClearTask?.cancel()
        withAnimation(.spring(response: 0.18, dampingFraction: 0.72)) {
            activeSwipeHint = direction
        }
        hintClearTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.22)) {
                activeSwipeHint = nil
            }
        }
    }

    private func emitRipple(at point: CGPoint) {
        rippleLocation = point
        rippleScale = 0.25
        rippleOpacity = 0.85
        withAnimation(.easeOut(duration: 0.42)) {
            rippleScale = 1.45
            rippleOpacity = 0.0
        }
    }
}

struct TrackpadView_Previews: PreviewProvider {
    static var previews: some View {
        ZStack {
            RemoteTheme.backgroundGradient.ignoresSafeArea()
            TrackpadView(
                onMove: { _, _ in },
                onTap: {},
                onSwipeDirection: { _ in },
                onBack: {},
                onHome: {}
            )
            .frame(height: 400)
        }
        .preferredColorScheme(.dark)
    }
}
#endif
