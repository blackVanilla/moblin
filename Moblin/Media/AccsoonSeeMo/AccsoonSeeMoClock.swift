import Foundation

private let maximumVideoLateness = 0.3
private let maximumAudioDeviation = 1.0

struct AccsoonSeeMoClock {
    private let latency: Double
    private var offset: Double?

    init(latency: Double) {
        self.latency = latency
    }

    mutating func videoPresentationTimeStamp(timestamp: UInt64, now: Double) -> Double {
        let timestamp = makeSeconds(timestamp: timestamp)
        let frameOffset = now - timestamp
        var offset = min(offset ?? frameOffset, frameOffset)
        if frameOffset > offset + maximumVideoLateness {
            offset = frameOffset
        }
        self.offset = offset
        return timestamp + offset + latency
    }

    func audioPresentationTimeStamp(timestamp: UInt64, now: Double) -> Double? {
        let timestamp = makeSeconds(timestamp: timestamp)
        guard let offset, abs(now - timestamp - offset) < maximumAudioDeviation else {
            return nil
        }
        return timestamp + offset + latency
    }

    private func makeSeconds(timestamp: UInt64) -> Double {
        Double(timestamp) / 1_000_000
    }
}
