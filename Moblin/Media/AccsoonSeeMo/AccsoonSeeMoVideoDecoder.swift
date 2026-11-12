import CoreMedia
import Foundation

enum AccsoonSeeMoFrameGateResult: Equatable {
    case drop
    case decode(isKeyFrame: Bool)
}

struct AccsoonSeeMoFrameGate {
    private var latestSequence: UInt32?
    private var configurationSequence: UInt32?
    private var waitingForKeyFrame = true

    mutating func handleConfiguration(sequence: UInt32) {
        configurationSequence = sequence
    }

    mutating func waitForKeyFrame() {
        waitingForKeyFrame = true
    }

    mutating func handleFrame(sequence: UInt32) -> AccsoonSeeMoFrameGateResult {
        let isKeyFrame = sequence == configurationSequence
        if let latestSequence, sequence != latestSequence &+ 1 {
            waitingForKeyFrame = true
        }
        latestSequence = sequence
        if waitingForKeyFrame {
            guard isKeyFrame else {
                return .drop
            }
            waitingForKeyFrame = false
        }
        return .decode(isKeyFrame: isKeyFrame)
    }
}

protocol AccsoonSeeMoVideoDecoderDelegate: AnyObject {
    func accsoonSeeMoVideoDecoderOutput(sampleBuffer: CMSampleBuffer)
}

class AccsoonSeeMoVideoDecoder {
    private let softwareDecoding: Bool
    private let colorRange: SettingsStreamColorRange
    private var gate = AccsoonSeeMoFrameGate()
    private var decoder: VideoDecoder?
    private var formatDescription: CMFormatDescription?
    weak var delegate: (any AccsoonSeeMoVideoDecoderDelegate)?

    init(softwareDecoding: Bool, colorRange: SettingsStreamColorRange) {
        self.softwareDecoding = softwareDecoding
        self.colorRange = colorRange
    }

    func stop() {
        decoder?.stopRunning()
        decoder = nil
    }

    func handleConfiguration(frame: AccsoonSeeMoVideoFrame) {
        gate.handleConfiguration(sequence: frame.sequence)
        let nalUnits = getNalUnits(data: frame.data)
        let formatDescription = readH264NalUnits(data: frame.data, nalUnits: nalUnits, filter: [.sps, .pps])
            .makeFormatDescription()
            ?? readH265NalUnits(data: frame.data, nalUnits: nalUnits, filter: [.vps, .sps, .pps])
            .makeFormatDescription()
        guard let formatDescription, formatDescription != self.formatDescription else {
            return
        }
        let dimensions = CMVideoFormatDescriptionGetDimensions(formatDescription)
        logger.info("accsoon-seemo: Video is \(dimensions.width)x\(dimensions.height)")
        self.formatDescription = formatDescription
        decoder?.stopRunning()
        decoder = VideoDecoder(name: "accsoon-seemo",
                               lockQueue: accsoonSeeMoQueue,
                               softwareDecoding: softwareDecoding,
                               colorRange: colorRange)
        decoder?.delegate = self
        decoder?.startRunning(formatDescription: formatDescription)
        gate.waitForKeyFrame()
    }

    func handleFrame(frame: AccsoonSeeMoVideoFrame, presentationTimeStamp: CMTime) -> Bool {
        guard case let .decode(isKeyFrame) = gate.handleFrame(sequence: frame.sequence),
              let decoder,
              let formatDescription
        else {
            return false
        }
        var data = frame.data
        removeNalUnitStartCodes(&data, getNalUnits(data: data))
        let blockBuffer = data.makeBlockBuffer()
        var sampleSize = blockBuffer?.dataLength ?? 0
        var timing = CMSampleTimingInfo(duration: .invalid,
                                        presentationTimeStamp: presentationTimeStamp,
                                        decodeTimeStamp: .invalid)
        var sampleBuffer: CMSampleBuffer?
        guard CMSampleBufferCreate(allocator: kCFAllocatorDefault,
                                   dataBuffer: blockBuffer,
                                   dataReady: true,
                                   makeDataReadyCallback: nil,
                                   refcon: nil,
                                   formatDescription: formatDescription,
                                   sampleCount: 1,
                                   sampleTimingEntryCount: 1,
                                   sampleTimingArray: &timing,
                                   sampleSizeEntryCount: 1,
                                   sampleSizeArray: &sampleSize,
                                   sampleBufferOut: &sampleBuffer) == noErr,
            let sampleBuffer
        else {
            return false
        }
        sampleBuffer.setIsSync(isKeyFrame)
        decoder.decodeSampleBuffer(sampleBuffer)
        return true
    }
}

extension AccsoonSeeMoVideoDecoder: VideoDecoderDelegate {
    func videoDecoderOutputSampleBuffer(_: VideoDecoder, _ sampleBuffer: CMSampleBuffer) {
        delegate?.accsoonSeeMoVideoDecoderOutput(sampleBuffer: sampleBuffer)
    }
}
