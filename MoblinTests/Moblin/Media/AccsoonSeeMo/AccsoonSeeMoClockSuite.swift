@testable import Moblin
import Testing

struct AccsoonSeeMoClockSuite {
    @Test
    func firstTimestampIsPresentedAfterTheLatency() {
        var clock = AccsoonSeeMoClock(latency: 0.1)
        #expect(clock.presentationTimeStamp(timestamp: 5_000_000, now: 20) == 20.1)
    }

    @Test
    func laterTimestampsFollowTheTimestampsOfTheAdapter() {
        var clock = AccsoonSeeMoClock(latency: 0.1)
        #expect(clock.presentationTimeStamp(timestamp: 5_000_000, now: 20) == 20.1)
        #expect(clock.presentationTimeStamp(timestamp: 5_020_000, now: 20.5) == 20.12)
        #expect(clock.presentationTimeStamp(timestamp: 7_000_000, now: 20.6) == 22.1)
    }

    @Test
    func timestampSlightlyBeforeTheFirstIsDropped() {
        var clock = AccsoonSeeMoClock(latency: 0.1)
        #expect(clock.presentationTimeStamp(timestamp: 5_000_000, now: 20) == 20.1)
        #expect(clock.presentationTimeStamp(timestamp: 4_990_000, now: 20.01) == nil)
        #expect(clock.presentationTimeStamp(timestamp: 5_020_000, now: 20.02) == 20.12)
    }

    @Test
    func timestampFarBeforeTheFirstStartsOver() {
        var clock = AccsoonSeeMoClock(latency: 0.1)
        #expect(clock.presentationTimeStamp(timestamp: 5_000_000_000, now: 20) == 20.1)
        #expect(clock.presentationTimeStamp(timestamp: 1000, now: 30) == 30.1)
        #expect(clock.presentationTimeStamp(timestamp: 21000, now: 30.5) == 30.12)
    }

    @Test
    func largestTimestampDoesNotOverflow() {
        var clock = AccsoonSeeMoClock(latency: 0.1)
        #expect(clock.presentationTimeStamp(timestamp: .max, now: 20) == 20.1)
        #expect(clock.presentationTimeStamp(timestamp: .max - 500_000, now: 20.5) == nil)
        #expect(clock.presentationTimeStamp(timestamp: 0, now: 30) == 30.1)
    }
}
