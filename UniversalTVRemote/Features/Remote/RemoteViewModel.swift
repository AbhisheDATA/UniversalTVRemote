#if canImport(SwiftUI)
import Combine
import Foundation
import SwiftUI

/// Active center control surface displayed in the main remote screen.
public enum RemotePadMode: String, CaseIterable, Identifiable, Sendable {
    case dpad = "Pad"
    case trackpad = "Touch"
    case numpad = "123"

    public var id: String { rawValue }

    public var title: String { rawValue }

    public var systemImage: String {
        switch self {
        case .dpad: return "circle.grid.cross"
        case .trackpad: return "hand.draw"
        case .numpad: return "number"
        }
    }
}

/// View model driving the Mi-Remote-inspired main remote screen.
@MainActor
public final class RemoteViewModel: ObservableObject {
    public let session: TVSessionManager

    @Published public var padMode: RemotePadMode = .dpad
    @Published public var isKeyboardPresented: Bool = false
    @Published public var isPowerConfirmPresented: Bool = false
    @Published public var showColorKeys: Bool = false
    @Published public var lastPressedCommand: TVRemoteCommand?

    private var repeatTask: Task<Void, Never>?
    private var feedbackClearTask: Task<Void, Never>?
    private var sessionCancellable: AnyCancellable?
    private var isHolding: Bool = false
    private var pendingPowerCommand: TVRemoteCommand = .power

    private static let holdInitialDelayNanoseconds: UInt64 = 350_000_000 // 0.35s
    private static let holdRepeatIntervalNanoseconds: UInt64 = 140_000_000 // 0.14s
    private static let feedbackDisplayDurationNanoseconds: UInt64 = 180_000_000

    public init(session: TVSessionManager) {
        self.session = session

        // Forward nested ObservableObject updates so RemoteMainView refreshes cleanly.
        self.sessionCancellable = session.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
    }

    // MARK: - Derived UI State

    public var accentColor: Color {
        RemoteTheme.accent(
            useOrange: session.preferences.useAccentOrange,
            platform: session.activeDevice?.platform
        )
    }

    public var isConnected: Bool {
        session.connectionState.isConnected
    }

    public var isTVOn: Bool {
        session.isPowerOn
    }

    public var canWakeActiveDevice: Bool {
        guard let device = session.activeDevice else { return false }
        guard device.capabilities.supportsPowerOnViaWOL else { return false }
        guard let mac = device.macAddress?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return false
        }
        return !mac.isEmpty
    }

    public var supportsColorKeys: Bool {
        session.activeDevice?.capabilities.supportsColorKeys ?? true
    }

    public var supportsChannelKeys: Bool {
        session.activeDevice?.capabilities.supportsChannelKeys ?? true
    }

    public var supportsInputSelection: Bool {
        session.activeDevice?.capabilities.supportsInputSelection ?? true
    }

    public var supportsVoiceSearch: Bool {
        session.activeDevice?.capabilities.supportsVoiceSearchTrigger ?? true
    }

    public var supportsTextInput: Bool {
        session.activeDevice?.capabilities.supportsTextInput ?? true
    }

    // MARK: - Command Dispatch & Hold-to-Repeat

    /// Dispatches a single remote key tap, honoring power-off confirmation and Wake-on-LAN.
    public func tap(_ command: TVRemoteCommand) {
        if command == .power || command == .powerOff {
            if session.connectionState.isConnected && session.isPowerOn {
                if session.preferences.confirmPowerOff {
                    pendingPowerCommand = command
                    isPowerConfirmPresented = true
                    return
                }
            } else if command == .power && !session.isPowerOn && canWakeActiveDevice {
                recordPressVisual(command)
                session.wakeActiveDevice()
                return
            }
        }

        recordPressVisual(command)
        session.sendCommand(command, direction: .short)
    }

    /// Sends an immediate press and repeats every 0.14s after a 0.35s hold delay for repeatable keys.
    public func beginHold(command: TVRemoteCommand) {
        endHold()
        isHolding = true
        tap(command)

        guard command.isRepeatableOnHold else { return }

        repeatTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: Self.holdInitialDelayNanoseconds)
                while !Task.isCancelled {
                    guard let self, self.isHolding else { break }
                    self.recordPressVisual(command)
                    self.session.sendCommand(command, direction: .short)
                    try await Task.sleep(nanoseconds: Self.holdRepeatIntervalNanoseconds)
                }
            } catch {
                // Task cancelled cleanly on button release or disappearance.
            }
        }
    }

    /// Stops any active hold-to-repeat timer cleanly.
    public func endHold() {
        isHolding = false
        repeatTask?.cancel()
        repeatTask = nil
        scheduleClearPressVisual()
    }

    /// Executes the pending power command confirmed by the user.
    public func confirmPowerOff() {
        let command = pendingPowerCommand
        isPowerConfirmPresented = false
        recordPressVisual(command)
        session.sendCommand(command, direction: .short)
    }

    /// Dismisses the power-off confirmation alert without dispatching a command.
    public func cancelPowerOff() {
        isPowerConfirmPresented = false
    }

    /// Toggles the collapsible TV color keys strip.
    public func toggleColorKeys() {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
            showColorKeys.toggle()
        }
    }

    /// Opens the on-phone TV text input sheet.
    public func openKeyboard() {
        isKeyboardPresented = true
    }

    /// Connects to the built-in Demo TV for immediate exploration.
    public func activateDemoTV() {
        session.connect(to: .demoDevice)
    }

    /// Cleans up running timers when the remote view disappears.
    public func cleanup() {
        endHold()
        feedbackClearTask?.cancel()
        feedbackClearTask = nil
        lastPressedCommand = nil
    }

    // MARK: - Visual Press Feedback

    private func recordPressVisual(_ command: TVRemoteCommand) {
        feedbackClearTask?.cancel()
        feedbackClearTask = nil
        lastPressedCommand = command
    }

    private func scheduleClearPressVisual() {
        feedbackClearTask?.cancel()
        feedbackClearTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: Self.feedbackDisplayDurationNanoseconds)
                guard let self, !self.isHolding else { return }
                self.lastPressedCommand = nil
            } catch {
                // Replaced by a new press or cancelled during cleanup.
            }
        }
    }
}

// MARK: - Shared Tactile Hold-to-Repeat Button

/// Reusable hardware key wrapper supporting instant touch-down firing, hold-to-repeat, and VoiceOver taps.
struct HoldRepeatButton<Label: View, HitShape: Shape>: View {
    let command: TVRemoteCommand
    let accessibilityLabel: String
    let hitShape: HitShape
    let pressedScale: CGFloat
    let glowColor: Color?
    let onBeginHold: (TVRemoteCommand) -> Void
    let onEndHold: () -> Void
    let onAccessibilityTap: (TVRemoteCommand) -> Void
    let label: (_ isPressed: Bool) -> Label

    @State private var didFireFromPress: Bool = false
    @State private var resetPressFlagTask: Task<Void, Never>?

    init(
        command: TVRemoteCommand,
        accessibilityLabel: String,
        hitShape: HitShape,
        pressedScale: CGFloat = 0.92,
        glowColor: Color? = nil,
        onBeginHold: @escaping (TVRemoteCommand) -> Void,
        onEndHold: @escaping () -> Void,
        onAccessibilityTap: @escaping (TVRemoteCommand) -> Void,
        @ViewBuilder label: @escaping (_ isPressed: Bool) -> Label
    ) {
        self.command = command
        self.accessibilityLabel = accessibilityLabel
        self.hitShape = hitShape
        self.pressedScale = pressedScale
        self.glowColor = glowColor
        self.onBeginHold = onBeginHold
        self.onEndHold = onEndHold
        self.onAccessibilityTap = onAccessibilityTap
        self.label = label
    }

    var body: some View {
        Button {
            if didFireFromPress {
                didFireFromPress = false
                resetPressFlagTask?.cancel()
                resetPressFlagTask = nil
            } else {
                onAccessibilityTap(command)
            }
        } label: {
            EmptyView()
        }
        .buttonStyle(
            HoldRepeatButtonStyle(
                hitShape: hitShape,
                pressedScale: pressedScale,
                glowColor: glowColor,
                onPressChanged: { isPressed in
                    if isPressed {
                        resetPressFlagTask?.cancel()
                        resetPressFlagTask = nil
                        didFireFromPress = true
                        onBeginHold(command)
                    } else {
                        onEndHold()
                        resetPressFlagTask?.cancel()
                        resetPressFlagTask = Task { @MainActor in
                            do {
                                try await Task.sleep(nanoseconds: 120_000_000)
                                didFireFromPress = false
                            } catch {
                                // Cancelled by subsequent press.
                            }
                        }
                    }
                },
                content: label
            )
        )
        .accessibilityLabel(accessibilityLabel)
        .onDisappear {
            resetPressFlagTask?.cancel()
            resetPressFlagTask = nil
            if didFireFromPress {
                didFireFromPress = false
                onEndHold()
            }
        }
    }
}

extension HoldRepeatButton where HitShape == Rectangle {
    init(
        command: TVRemoteCommand,
        accessibilityLabel: String,
        pressedScale: CGFloat = 0.92,
        glowColor: Color? = nil,
        onBeginHold: @escaping (TVRemoteCommand) -> Void,
        onEndHold: @escaping () -> Void,
        onAccessibilityTap: @escaping (TVRemoteCommand) -> Void,
        @ViewBuilder label: @escaping (_ isPressed: Bool) -> Label
    ) {
        self.init(
            command: command,
            accessibilityLabel: accessibilityLabel,
            hitShape: Rectangle(),
            pressedScale: pressedScale,
            glowColor: glowColor,
            onBeginHold: onBeginHold,
            onEndHold: onEndHold,
            onAccessibilityTap: onAccessibilityTap,
            label: label
        )
    }
}

private struct HoldRepeatButtonStyle<Content: View, HitShape: Shape>: ButtonStyle {
    let hitShape: HitShape
    let pressedScale: CGFloat
    let glowColor: Color?
    let onPressChanged: (Bool) -> Void
    let content: (_ isPressed: Bool) -> Content

    func makeBody(configuration: Configuration) -> some View {
        content(configuration.isPressed)
            .contentShape(hitShape)
            .scaleEffect(configuration.isPressed ? pressedScale : 1.0)
            .brightness(configuration.isPressed ? 0.08 : 0.0)
            .shadow(
                color: (glowColor ?? .black).opacity(configuration.isPressed ? 0.42 : 0.18),
                radius: configuration.isPressed ? 8 : 4,
                x: 0,
                y: configuration.isPressed ? 1 : 3
            )
            .animation(.spring(response: 0.15, dampingFraction: 0.72), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { isPressed in
                onPressChanged(isPressed)
            }
    }
}
#endif
