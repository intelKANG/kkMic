import Foundation

/// Relay for a single configured toggle/hold shortcut. Mutate on the same serial
/// queue as VoiceSession. `keyboardDelivered` is true ONLY when the exact
/// original keyboard event was allowed through to the target input app.
public struct ShortcutRelay {
    public enum DeliveryMode: String, Equatable, Codable, Sendable { case toggle, hold }
    public enum Origin { case remote, keyboardConsumed, keyboardDelivered }
    public enum Action: Equatable {
        case capture(VoiceSession.Effect)
        case sendToggle(UUID)
        case holdDown(UUID)
        case holdUp(UUID)
        /// A physical shortcut reached the input app while a start was still
        /// pending, or capture failed. Input-app state must be checked manually.
        case synchronizationUncertain(UUID)
    }
    private enum TargetState {
        case waiting(DeliveryMode)
        case passthroughActive(DeliveryMode)
        case relayActive(DeliveryMode)
    }
    private var sessions: [UUID: TargetState] = [:]
    public var deliveryMode: DeliveryMode
    public init(deliveryMode: DeliveryMode = .toggle) {
        self.deliveryMode = deliveryMode
    }

    /// Supply only effects from a user press/release or explicit cancel.
    /// Do not pass effects generated for a stale didStart to this method.
    public mutating func handle(_ effects: [VoiceSession.Effect], origin: Origin) -> [Action] {
        var result: [Action] = []
        for effect in effects {
            switch effect {
            case .begin(let id):
                // Physical key already passed through; never duplicate it.
                sessions[id] = origin == .keyboardDelivered
                    ? .passthroughActive(deliveryMode)
                    : .waiting(deliveryMode)
                result.append(.capture(effect))
            case .end(let id):
                result.append(.capture(effect))
                guard let state = sessions.removeValue(forKey: id) else { continue }
                switch state {
                case .waiting:
                    if origin == .keyboardDelivered {
                        result.append(.synchronizationUncertain(id))
                    }
                case .passthroughActive(let mode):
                    if origin != .keyboardDelivered, mode == .toggle {
                        result.append(.sendToggle(id))
                    }
                case .relayActive(let mode):
                    switch mode {
                    case .hold:
                        // Relay itself pressed the key down; always release it even on
                        // cross-origin keyboardDelivered stop or mid-session deliveryMode change.
                        result.append(.holdUp(id))
                    case .toggle:
                        if origin != .keyboardDelivered {
                            result.append(.sendToggle(id))
                        }
                    }
                }
            }
        }
        return result
    }

    /// Call after VoiceSession.didStart succeeds for the *current* session.
    /// The send is queued only after audio capture is ready; a cancellation
    /// during startup therefore cannot turn on the target input app late.
    public mutating func audioReady(_ id: UUID) -> [Action] {
        guard case .waiting(let mode)? = sessions[id] else { return [] }
        sessions[id] = .relayActive(mode)
        return [mode == .hold ? .holdDown(id) : .sendToggle(id)]
    }

    /// An injected shortcut has no delivery acknowledgement. On a failed send,
    /// capture failure, device loss or target-app termination, never guess or
    /// send a second toggle: surface the uncertain state for user recovery.
    public mutating func failed(_ id: UUID) -> [Action] {
        let state = sessions.removeValue(forKey: id)
        if case .relayActive(.hold)? = state {
            return [.holdUp(id), .synchronizationUncertain(id)]
        }
        return [.synchronizationUncertain(id)]
    }

    /// The target has already been cancelled; in hold mode release any held
    /// shortcut without emitting a toggle.
    @discardableResult
    public mutating func cancelAndRelease(_ id: UUID) -> [Action] {
        let state = sessions.removeValue(forKey: id)
        if case .relayActive(.hold)? = state {
            return [.holdUp(id)]
        }
        return []
    }

    /// The target has already been cancelled; close capture without another toggle.
    public mutating func cancelled(_ id: UUID) {
        _ = cancelAndRelease(id)
    }
}
