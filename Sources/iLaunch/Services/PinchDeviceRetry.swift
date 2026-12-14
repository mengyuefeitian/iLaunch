import Foundation

/// Repeats a device lookup until it succeeds. Right after login or wake the
/// multitouch device list can be empty. Kept apart from `TrackpadPinchService`
/// so it is testable without the private framework. Main queue only.
final class PinchDeviceRetry {
    typealias Cancel = () -> Void
    typealias Scheduler = (TimeInterval, @escaping () -> Void) -> Cancel

    private let interval: TimeInterval
    private let schedule: Scheduler
    private var cancelPending: Cancel?

    init(interval: TimeInterval = 3, schedule: @escaping Scheduler = PinchDeviceRetry.mainQueue) {
        self.interval = interval
        self.schedule = schedule
    }

    /// Runs `attempt` now, then every `interval` for as long as it returns
    /// true ("try again"). Does nothing if a retry is already pending.
    func start(_ attempt: @escaping (_ isRetry: Bool) -> Bool) {
        guard cancelPending == nil else { return }
        run(attempt, isRetry: false)
    }

    func cancel() {
        cancelPending?()
        cancelPending = nil
    }

    private func run(_ attempt: @escaping (Bool) -> Bool, isRetry: Bool) {
        cancelPending = nil
        guard attempt(isRetry) else { return }
        cancelPending = schedule(interval) { [weak self] in
            self?.run(attempt, isRetry: true)
        }
    }

    private static func mainQueue(_ delay: TimeInterval, _ action: @escaping () -> Void) -> Cancel {
        nonisolated(unsafe) let action = action
        let item = DispatchWorkItem { action() }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return { item.cancel() }
    }
}
