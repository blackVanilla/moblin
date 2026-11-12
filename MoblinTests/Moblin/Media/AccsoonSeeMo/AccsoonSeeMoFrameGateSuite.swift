@testable import Moblin
import Testing

struct AccsoonSeeMoFrameGateSuite {
    @Test
    func framesAreDroppedUntilTheFirstKeyFrame() {
        var gate = AccsoonSeeMoFrameGate()
        #expect(gate.handleFrame(sequence: 10) == .drop)
        #expect(gate.handleFrame(sequence: 11) == .drop)
        gate.handleConfiguration(sequence: 12)
        #expect(gate.handleFrame(sequence: 12) == .decode(isKeyFrame: true))
        #expect(gate.handleFrame(sequence: 13) == .decode(isKeyFrame: false))
    }

    @Test
    func keyFrameIsTheFrameWithTheSequenceOfTheConfiguration() {
        var gate = AccsoonSeeMoFrameGate()
        gate.handleConfiguration(sequence: 50)
        #expect(gate.handleFrame(sequence: 50) == .decode(isKeyFrame: true))
        #expect(gate.handleFrame(sequence: 51) == .decode(isKeyFrame: false))
        gate.handleConfiguration(sequence: 52)
        #expect(gate.handleFrame(sequence: 52) == .decode(isKeyFrame: true))
    }

    @Test
    func framesAfterAGapAreDroppedUntilTheNextKeyFrame() {
        var gate = AccsoonSeeMoFrameGate()
        gate.handleConfiguration(sequence: 100)
        #expect(gate.handleFrame(sequence: 100) == .decode(isKeyFrame: true))
        #expect(gate.handleFrame(sequence: 101) == .decode(isKeyFrame: false))
        #expect(gate.handleFrame(sequence: 103) == .drop)
        #expect(gate.handleFrame(sequence: 104) == .drop)
        gate.handleConfiguration(sequence: 105)
        #expect(gate.handleFrame(sequence: 105) == .decode(isKeyFrame: true))
        #expect(gate.handleFrame(sequence: 106) == .decode(isKeyFrame: false))
    }

    @Test
    func keyFrameRightAfterAGapIsDecoded() {
        var gate = AccsoonSeeMoFrameGate()
        gate.handleConfiguration(sequence: 100)
        #expect(gate.handleFrame(sequence: 100) == .decode(isKeyFrame: true))
        gate.handleConfiguration(sequence: 150)
        #expect(gate.handleFrame(sequence: 150) == .decode(isKeyFrame: true))
    }

    @Test
    func repeatedFrameIsAGap() {
        var gate = AccsoonSeeMoFrameGate()
        gate.handleConfiguration(sequence: 100)
        #expect(gate.handleFrame(sequence: 100) == .decode(isKeyFrame: true))
        #expect(gate.handleFrame(sequence: 101) == .decode(isKeyFrame: false))
        #expect(gate.handleFrame(sequence: 101) == .drop)
        #expect(gate.handleFrame(sequence: 102) == .drop)
    }

    @Test
    func framesAreDroppedAfterWaitForKeyFrame() {
        var gate = AccsoonSeeMoFrameGate()
        gate.handleConfiguration(sequence: 100)
        #expect(gate.handleFrame(sequence: 100) == .decode(isKeyFrame: true))
        gate.waitForKeyFrame()
        #expect(gate.handleFrame(sequence: 101) == .drop)
        gate.handleConfiguration(sequence: 102)
        #expect(gate.handleFrame(sequence: 102) == .decode(isKeyFrame: true))
    }

    @Test
    func sequenceWrapsAround() {
        var gate = AccsoonSeeMoFrameGate()
        gate.handleConfiguration(sequence: .max - 1)
        #expect(gate.handleFrame(sequence: .max - 1) == .decode(isKeyFrame: true))
        #expect(gate.handleFrame(sequence: .max) == .decode(isKeyFrame: false))
        #expect(gate.handleFrame(sequence: 0) == .decode(isKeyFrame: false))
        #expect(gate.handleFrame(sequence: 1) == .decode(isKeyFrame: false))
    }
}
