@testable import Moblin
import Testing

private func isClose(_ value: Double?, _ expected: Double) -> Bool {
    guard let value else {
        return false
    }
    return abs(value - expected) < 0.000001
}

struct AccsoonSeeMoClockSuite {
    @Test
    func firstVideoFrameIsPresentedAfterTheLatency() {
        var clock = AccsoonSeeMoClock(latency: 0.1)
        #expect(isClose(clock.videoPresentationTimeStamp(timestamp: 5_000_000, now: 20), 20.1))
    }

    @Test
    func laterVideoFramesFollowTheTimestampsOfTheAdapter() {
        var clock = AccsoonSeeMoClock(latency: 0.1)
        #expect(isClose(clock.videoPresentationTimeStamp(timestamp: 5_000_000, now: 20), 20.1))
        #expect(isClose(clock.videoPresentationTimeStamp(timestamp: 5_020_000, now: 20.02), 20.12))
        #expect(isClose(clock.videoPresentationTimeStamp(timestamp: 5_040_000, now: 20.05), 20.14))
        #expect(isClose(clock.videoPresentationTimeStamp(timestamp: 7_000_000, now: 22.2), 22.1))
    }

    @Test
    func videoFramesAfterADelayedFirstFrameAreNotDelayed() {
        var clock = AccsoonSeeMoClock(latency: 0.1)
        #expect(isClose(clock.videoPresentationTimeStamp(timestamp: 5_000_000, now: 20.5), 20.6))
        #expect(isClose(clock.videoPresentationTimeStamp(timestamp: 5_020_000, now: 20.5), 20.6))
        #expect(isClose(clock.videoPresentationTimeStamp(timestamp: 5_500_000, now: 20.5), 20.6))
        #expect(isClose(clock.videoPresentationTimeStamp(timestamp: 5_520_000, now: 20.52), 20.62))
    }

    @Test
    func timestampJumpForwardStartsOver() {
        var clock = AccsoonSeeMoClock(latency: 0.1)
        #expect(isClose(clock.videoPresentationTimeStamp(timestamp: 5_000_000, now: 20), 20.1))
        #expect(isClose(clock.videoPresentationTimeStamp(timestamp: 455_000_000, now: 20.02), 20.12))
        #expect(isClose(clock.videoPresentationTimeStamp(timestamp: 455_020_000, now: 20.04), 20.14))
    }

    @Test
    func timestampJumpBackStartsOver() {
        var clock = AccsoonSeeMoClock(latency: 0.1)
        #expect(isClose(clock.videoPresentationTimeStamp(timestamp: 455_000_000, now: 20), 20.1))
        #expect(isClose(clock.videoPresentationTimeStamp(timestamp: 5_000_000, now: 20.02), 20.12))
        #expect(isClose(clock.videoPresentationTimeStamp(timestamp: 5_020_000, now: 20.04), 20.14))
    }

    @Test
    func slightlyLateVideoFrameKeepsItsTimestamp() {
        var clock = AccsoonSeeMoClock(latency: 0.1)
        #expect(isClose(clock.videoPresentationTimeStamp(timestamp: 5_000_000, now: 20), 20.1))
        #expect(isClose(clock.videoPresentationTimeStamp(timestamp: 5_020_000, now: 20.2), 20.12))
        #expect(isClose(clock.videoPresentationTimeStamp(timestamp: 5_040_000, now: 20.21), 20.14))
    }

    @Test
    func frozenTimestampsAreNeverMoreThanTheMaximumLatenessLate() {
        var clock = AccsoonSeeMoClock(latency: 0.1)
        for index in 0 ..< 200 {
            let now = 20 + Double(index) * 0.02
            let presentationTimeStamp = clock.videoPresentationTimeStamp(timestamp: 5_000_000, now: now)
            #expect(presentationTimeStamp <= now + 0.1 + 0.000001)
            #expect(presentationTimeStamp >= now + 0.1 - 0.3 - 0.000001)
        }
    }

    @Test
    func audioIsNotPresentedBeforeVideo() {
        let clock = AccsoonSeeMoClock(latency: 0.1)
        #expect(clock.audioPresentationTimeStamp(timestamp: 5_000_000, now: 20) == nil)
    }

    @Test
    func audioFollowsVideo() {
        var clock = AccsoonSeeMoClock(latency: 0.1)
        #expect(isClose(clock.videoPresentationTimeStamp(timestamp: 5_000_000, now: 20), 20.1))
        #expect(isClose(clock.audioPresentationTimeStamp(timestamp: 5_010_000, now: 20.03), 20.11))
        #expect(isClose(clock.audioPresentationTimeStamp(timestamp: 4_990_000, now: 20.03), 20.09))
        #expect(isClose(clock.videoPresentationTimeStamp(timestamp: 5_020_000, now: 20.02), 20.12))
    }

    @Test
    func audioWithTimestampsFarFromVideoIsNotPresented() {
        var clock = AccsoonSeeMoClock(latency: 0.1)
        #expect(isClose(clock.videoPresentationTimeStamp(timestamp: 5_000_000, now: 20), 20.1))
        #expect(clock.audioPresentationTimeStamp(timestamp: 455_000_000, now: 20.02) == nil)
        #expect(clock.audioPresentationTimeStamp(timestamp: 1_000_000, now: 20.02) == nil)
        #expect(isClose(clock.audioPresentationTimeStamp(timestamp: 5_020_000, now: 20.02), 20.12))
    }

    @Test
    func largestTimestampDoesNotCrash() {
        var clock = AccsoonSeeMoClock(latency: 0.1)
        _ = clock.videoPresentationTimeStamp(timestamp: .max, now: 20)
        _ = clock.audioPresentationTimeStamp(timestamp: .max, now: 20)
        #expect(isClose(clock.videoPresentationTimeStamp(timestamp: 5_000_000, now: 20.02), 20.12))
    }
}
