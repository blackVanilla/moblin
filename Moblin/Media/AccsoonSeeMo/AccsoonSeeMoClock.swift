import Foundation

private let maximumTimestampStepBack: UInt64 = 1_000_000

struct AccsoonSeeMoClock {
    private let latency: Double
    private var firstTimestamp: UInt64?
    private var basePresentationTimeStamp: Double = 0

    init(latency: Double) {
        self.latency = latency
    }

    mutating func presentationTimeStamp(timestamp: UInt64, now: Double) -> Double? {
        if let firstTimestamp, timestamp < firstTimestamp,
           firstTimestamp - timestamp > maximumTimestampStepBack
        {
            self.firstTimestamp = nil
        }
        if firstTimestamp == nil {
            firstTimestamp = timestamp
            basePresentationTimeStamp = now + latency
        }
        guard let firstTimestamp, timestamp >= firstTimestamp else {
            return nil
        }
        return basePresentationTimeStamp + Double(timestamp - firstTimestamp) / 1_000_000
    }
}
