import Foundation
import Testing
@testable import iLaunch

private final class FakeScheduler {
    private(set) var scheduled: [(delay: TimeInterval, action: () -> Void, cancelled: Bool)] = []

    var pendingCount: Int { scheduled.filter { !$0.cancelled }.count }

    var scheduler: PinchDeviceRetry.Scheduler {
        { [self] delay, action in
            let index = scheduled.count
            scheduled.append((delay, action, false))
            return { [self] in scheduled[index].cancelled = true }
        }
    }

    /// Fires the newest timer the way a run loop would: once, unless cancelled.
    func fire() {
        guard let last = scheduled.indices.last, !scheduled[last].cancelled else { return }
        scheduled[last].cancelled = true
        scheduled[last].action()
    }
}

@Test func retriesUntilADeviceAppears() {
    let timers = FakeScheduler()
    let retry = PinchDeviceRetry(interval: 3, schedule: timers.scheduler)
    var deviceCounts = [0, 0, 1]
    var retryFlags: [Bool] = []

    retry.start { isRetry in
        retryFlags.append(isRetry)
        return deviceCounts.removeFirst() == 0
    }
    #expect(timers.scheduled.map(\.delay) == [3])
    timers.fire()
    timers.fire()

    #expect(retryFlags == [false, true, true])
    #expect(timers.scheduled.count == 2)
    #expect(timers.pendingCount == 0)
}

@Test func doesNotScheduleWhenADeviceIsFoundImmediately() {
    let timers = FakeScheduler()
    PinchDeviceRetry(schedule: timers.scheduler).start { _ in false }
    #expect(timers.scheduled.isEmpty)
}

@Test func startingAgainWhilePendingDoesNotAddATimer() {
    let timers = FakeScheduler()
    let retry = PinchDeviceRetry(schedule: timers.scheduler)
    var attempts = 0

    retry.start { _ in attempts += 1; return true }
    retry.start { _ in attempts += 1; return true }

    #expect(attempts == 1)
    #expect(timers.pendingCount == 1)
}

@Test func cancelStopsTheRetryAndAllowsRestart() {
    let timers = FakeScheduler()
    let retry = PinchDeviceRetry(schedule: timers.scheduler)
    var attempts = 0
    let attempt: (Bool) -> Bool = { _ in attempts += 1; return true }

    retry.start(attempt)
    retry.cancel()
    timers.fire()
    #expect(attempts == 1)
    #expect(timers.pendingCount == 0)

    retry.start(attempt)
    #expect(attempts == 2)
    #expect(timers.pendingCount == 1)
}
