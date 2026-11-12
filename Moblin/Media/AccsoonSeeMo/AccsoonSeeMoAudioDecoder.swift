import AVFoundation
import CoreMedia

class AccsoonSeeMoAudioDecoder {
    private var adtsHeader: AdtsHeader?
    private var compressedBuffer: AVAudioCompressedBuffer?
    private var pcmBuffer: AVAudioPCMBuffer?
    private var converter: AVAudioConverter?

    func decode(frame: AccsoonSeeMoAudioFrame, presentationTimeStamp: CMTime) -> CMSampleBuffer? {
        guard let header = AdtsHeader(data: frame.data) else {
            return nil
        }
        if !header.isSameFormatDescription(other: adtsHeader) {
            setup(header: header)
        }
        let headerSize = header.protectionAbsent ? AdtsHeader.size : AdtsHeader.size + 2
        let length = frame.data.count - headerSize
        guard let converter, let compressedBuffer, let pcmBuffer,
              length > 0, length <= compressedBuffer.maximumPacketSize
        else {
            return nil
        }
        compressedBuffer.packetDescriptions?.pointee = AudioStreamPacketDescription(
            mStartOffset: 0,
            mVariableFramesInPacket: 0,
            mDataByteSize: UInt32(length)
        )
        compressedBuffer.packetCount = 1
        compressedBuffer.byteLength = UInt32(length)
        frame.data.withUnsafeBytes { pointer in
            compressedBuffer.data.copyMemory(from: pointer.baseAddress! + headerSize, byteCount: length)
        }
        var error: NSError?
        converter.convert(to: pcmBuffer, error: &error) { _, inputStatus in
            inputStatus.pointee = .haveData
            return compressedBuffer
        }
        guard error == nil else {
            return nil
        }
        return pcmBuffer.makeSampleBuffer(presentationTimeStamp)
    }

    private func setup(header: AdtsHeader) {
        adtsHeader = header
        converter = nil
        guard let formatDescription = header.makeFormatDescription(),
              let streamBasicDescription =
              CMAudioFormatDescriptionGetStreamBasicDescription(formatDescription),
              let audioFormat = AVAudioFormat(streamDescription: streamBasicDescription),
              let pcmAudioFormat = AVAudioFormat(commonFormat: .pcmFormatInt16,
                                                 sampleRate: audioFormat.sampleRate,
                                                 channels: audioFormat.channelCount,
                                                 interleaved: audioFormat.isInterleaved)
        else {
            logger.info("accsoon-seemo: Failed to create audio format")
            return
        }
        logger.info("accsoon-seemo: Audio in: \(audioFormat), out: \(pcmAudioFormat)")
        compressedBuffer = AVAudioCompressedBuffer(format: audioFormat,
                                                   packetCapacity: 1,
                                                   maximumPacketSize: 1024 * Int(audioFormat.channelCount))
        pcmBuffer = AVAudioPCMBuffer(pcmFormat: pcmAudioFormat,
                                     frameCapacity: streamBasicDescription.pointee.mFramesPerPacket)
        converter = AVAudioConverter(from: audioFormat, to: pcmAudioFormat)
    }
}
