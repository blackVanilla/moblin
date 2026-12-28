import CoreImage
import CoreMedia
import Foundation

func parseSonyCameraLiveViewImage(data: Data) -> Data? {
    let reader = ByteReader(data: Data(data))
    guard let offset = try? Int(reader.readUInt32Le()),
          let size = try? Int(reader.readUInt32Le()),
          size > 0,
          offset + size <= data.count
    else {
        return nil
    }
    return Data(data.dropFirst(offset).prefix(size))
}

final class SonyCameraLiveViewDecoder {
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var pool: CVPixelBufferPool?
    private var size: CGSize = .zero

    func decode(jpeg: Data, presentationTimeStamp: CMTime) -> CMSampleBuffer? {
        guard let image = CIImage(data: jpeg),
              let imageBuffer = createImageBuffer(size: image.extent.size)
        else {
            return nil
        }
        context.render(image, to: imageBuffer)
        guard let formatDescription = CMVideoFormatDescription.create(imageBuffer: imageBuffer) else {
            return nil
        }
        return CMSampleBuffer.create(
            imageBuffer,
            formatDescription,
            .invalid,
            presentationTimeStamp,
            .invalid
        )
    }

    private func createImageBuffer(size: CGSize) -> CVPixelBuffer? {
        if pool == nil || self.size != size {
            logger.info("sony-camera-usb: Video size \(Int(size.width))x\(Int(size.height))")
            let attributes: [NSString: AnyObject] = [
                kCVPixelBufferPixelFormatTypeKey: NSNumber(
                    value: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                ),
                kCVPixelBufferIOSurfacePropertiesKey: NSDictionary(),
                kCVPixelBufferMetalCompatibilityKey: kCFBooleanTrue,
                kCVPixelBufferWidthKey: NSNumber(value: Int(size.width)),
                kCVPixelBufferHeightKey: NSNumber(value: Int(size.height)),
            ]
            pool = nil
            CVPixelBufferPoolCreate(nil, nil, attributes as NSDictionary, &pool)
            self.size = size
        }
        guard let pool else {
            return nil
        }
        var imageBuffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &imageBuffer)
        return imageBuffer
    }
}
