import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// UIKit-backed haptic feedback manager that safely dispatches to the main thread
/// and becomes a lightweight no-op on non-UIKit platforms.
public final class HapticManager: HapticProviding, @unchecked Sendable {
    public static let shared = HapticManager()

    private let lock = NSLock()
    private var _isEnabled: Bool

    public var isEnabled: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _isEnabled
        }
        set {
            lock.lock()
            _isEnabled = newValue
            lock.unlock()
        }
    }

    #if canImport(UIKit) && !os(tvOS)
    private var lightImpact: UIImpactFeedbackGenerator?
    private var softImpact: UIImpactFeedbackGenerator?
    private var mediumImpact: UIImpactFeedbackGenerator?
    private var rigidImpact: UIImpactFeedbackGenerator?
    private var selectionGenerator: UISelectionFeedbackGenerator?
    private var notificationGenerator: UINotificationFeedbackGenerator?
    #endif

    public init(isEnabled: Bool = true) {
        self._isEnabled = isEnabled
    }

    public func keyTap() {
        #if canImport(UIKit) && !os(tvOS)
        performOnMain { [weak self] in
            guard let self, self.isEnabled else { return }
            let generator = self.lightImpact ?? UIImpactFeedbackGenerator(style: .light)
            self.lightImpact = generator
            generator.prepare()
            generator.impactOccurred()
        }
        #endif
    }

    public func navigationTick() {
        #if canImport(UIKit) && !os(tvOS)
        performOnMain { [weak self] in
            guard let self, self.isEnabled else { return }
            let generator = self.selectionGenerator ?? UISelectionFeedbackGenerator()
            self.selectionGenerator = generator
            generator.prepare()
            generator.selectionChanged()
        }
        #endif
    }

    /// Subtle soft impact suitable for continuous repeats or touchpad nudges.
    public func softTick() {
        #if canImport(UIKit) && !os(tvOS)
        performOnMain { [weak self] in
            guard let self, self.isEnabled else { return }
            let generator = self.softImpact ?? UIImpactFeedbackGenerator(style: .soft)
            self.softImpact = generator
            generator.prepare()
            generator.impactOccurred()
        }
        #endif
    }

    public func confirmTap() {
        #if canImport(UIKit) && !os(tvOS)
        performOnMain { [weak self] in
            guard let self, self.isEnabled else { return }
            let generator = self.mediumImpact ?? UIImpactFeedbackGenerator(style: .medium)
            self.mediumImpact = generator
            generator.prepare()
            generator.impactOccurred()
        }
        #endif
    }

    public func powerImpact() {
        #if canImport(UIKit) && !os(tvOS)
        performOnMain { [weak self] in
            guard let self, self.isEnabled else { return }
            let generator = self.rigidImpact ?? UIImpactFeedbackGenerator(style: .rigid)
            self.rigidImpact = generator
            generator.prepare()
            generator.impactOccurred()
        }
        #endif
    }

    public func successNotification() {
        #if canImport(UIKit) && !os(tvOS)
        triggerNotification(.success)
        #endif
    }

    public func errorNotification() {
        #if canImport(UIKit) && !os(tvOS)
        triggerNotification(.error)
        #endif
    }

    public func warningNotification() {
        #if canImport(UIKit) && !os(tvOS)
        triggerNotification(.warning)
        #endif
    }

    #if canImport(UIKit) && !os(tvOS)
    private func triggerNotification(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        performOnMain { [weak self] in
            guard let self, self.isEnabled else { return }
            let generator = self.notificationGenerator ?? UINotificationFeedbackGenerator()
            self.notificationGenerator = generator
            generator.prepare()
            generator.notificationOccurred(type)
        }
    }

    private func performOnMain(_ action: @escaping () -> Void) {
        guard isEnabled else { return }
        if Thread.isMainThread {
            action()
        } else {
            DispatchQueue.main.async(execute: action)
        }
    }
    #endif
}
