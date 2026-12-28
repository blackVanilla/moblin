import CoreMedia
import Foundation
@preconcurrency import ImageCaptureCore

private let sonyVendorId: Int32 = 0x054C
private let propertiesPollInterval = 1.0
private let requestTimeout = 10.0
private let sonySdkVersion: UInt32 = 0x12C
private let recordControl: UInt32 = 0xD2C8
private let controlReleased: UInt16 = 1
private let controlPressed: UInt16 = 2
private let liveViewObject: UInt32 = 0xFFFF_C002
private let sonyCameraUsbQueue = DispatchQueue(label: "com.eerimoq.moblin.sony-camera-usb")

let sonyUsbCameraId = UUID(uuidString: "00000000-cafe-babe-beef-000000000504")!

private enum Operation: UInt16 {
    case getObject = 0x1009
    case connect = 0x9201
    case getExtDeviceInfo = 0x9202
    case setProperty = 0x9205
    case setControl = 0x9207
    case getAllProperties = 0x9209
}

enum SonyCameraUsbState {
    case idle
    case searching
    case notSupported
    case notAuthorized
    case connecting
    case connected
    case failed
}

@MainActor
protocol SonyCameraUsbDelegate: AnyObject {
    func sonyCameraUsbState(state: SonyCameraUsbState)
    func sonyCameraUsbProperties(properties: SonyCameraProperties)
    func sonyCameraUsbVideoStarted()
    func sonyCameraUsbVideoStopped()
    nonisolated func sonyCameraUsbOnVideoBuffer(_ sampleBuffer: CMSampleBuffer)
}

@MainActor
final class SonyCameraUsb: NSObject {
    private enum Command {
        case set(code: UInt16, data: Data)
        case toggleRecording
    }

    weak var delegate: (any SonyCameraUsbDelegate)?
    private var state: SonyCameraUsbState = .idle
    private var browser: ICDeviceBrowser?
    private var camera: ICCameraDevice?
    private var task: Task<Void, Never>?
    private var commands: [Command] = []
    private var properties: SonyCameraProperties = [:]
    private var transactionId: UInt32 = 0
    private var pending: CheckedContinuation<(Data, Data), any Error>?
    private let requestTimer = MainTimer()
    private var liveView = false
    private var latency = 0.0
    private var latestImage = Data()
    private var videoStarted = false
    private nonisolated(unsafe) let decoder = SonyCameraLiveViewDecoder()

    func start(liveView: Bool, latency: Double) {
        guard browser == nil else {
            return
        }
        logger.info("sony-camera-usb: Start")
        guard ICDeviceBrowser.instancesRespond(
            to: #selector(ICDeviceBrowser.requestControlAuthorization(completion:))
        ), ICCameraDevice.instancesRespond(
            to: #selector(ICCameraDevice.requestSendPTPCommand(_:outData:completion:))
        ) else {
            setState(.notSupported)
            return
        }
        self.liveView = liveView
        self.latency = latency
        let browser = ICDeviceBrowser()
        browser.delegate = self
        self.browser = browser
        setState(.searching)
        browser.requestControlAuthorization { [weak self] status in
            DispatchQueue.main.async {
                self?.handleAuthorization(status: status)
            }
        }
    }

    func stop() {
        guard browser != nil else {
            setState(.idle)
            return
        }
        logger.info("sony-camera-usb: Stop")
        removeCamera()
        browser?.stop()
        browser?.delegate = nil
        browser = nil
        setState(.idle)
    }

    func set(property: SonyCameraProperty, value: SonyCameraValue) {
        do {
            let data = try packSonyCameraValue(value, dataType: property.dataType)
            commands.append(.set(code: property.code, data: data))
        } catch {
            logger.info("sony-camera-usb: Failed to pack value with error \(error)")
        }
    }

    func toggleRecording() {
        commands.append(.toggleRecording)
    }

    private func setState(_ state: SonyCameraUsbState) {
        guard self.state != state else {
            return
        }
        logger.info("sony-camera-usb: State \(self.state) -> \(state)")
        self.state = state
        delegate?.sonyCameraUsbState(state: state)
    }

    private func handleAuthorization(status: ICAuthorizationStatus) {
        guard let browser else {
            return
        }
        guard status == .authorized else {
            logger.info("sony-camera-usb: Not authorized: \(status.rawValue)")
            setState(.notAuthorized)
            return
        }
        browser.start()
    }

    private func addCamera(_ camera: ICCameraDevice) {
        guard browser != nil, self.camera == nil, camera.usbVendorID == sonyVendorId else {
            return
        }
        logger.info("sony-camera-usb: Found product \(camera.usbProductID)")
        self.camera = camera
        camera.delegate = self
        setState(.connecting)
        camera.requestOpenSession()
    }

    private func removeCamera() {
        guard let camera else {
            return
        }
        self.camera = nil
        task?.cancel()
        task = nil
        complete(transactionId: transactionId, result: .failure(CancellationError()))
        camera.requestCloseSession()
        camera.delegate = nil
        commands.removeAll()
        properties.removeAll()
        latestImage.removeAll()
        stopVideo()
        delegate?.sonyCameraUsbProperties(properties: properties)
        setState(.searching)
    }

    private func handleSessionOpened(camera: ICDevice, error: (any Error)?) {
        guard camera === self.camera, task == nil else {
            return
        }
        if let error {
            logger.info("sony-camera-usb: Failed to open session with error \(error)")
            setState(.failed)
            return
        }
        task = Task { [weak self] in
            await self?.run()
        }
    }

    private func run() async {
        do {
            try await connect()
            logger.info("sony-camera-usb: Read \(properties.count) properties")
            setState(.connected)
            var nextPollTime = ContinuousClock.now
            while !Task.isCancelled {
                while !commands.isEmpty {
                    await execute(command: commands.removeFirst())
                    nextPollTime = .now
                }
                if nextPollTime <= .now {
                    try await readProperties(onlyChanged: true)
                    nextPollTime = .now.advanced(by: .seconds(propertiesPollInterval))
                }
                if liveView {
                    try await readLiveViewImage()
                } else {
                    try await Task.sleep(nanoseconds: 50_000_000)
                }
            }
        } catch {
            if !Task.isCancelled {
                logger.info("sony-camera-usb: Failed with error \(error)")
                stopVideo()
                setState(.failed)
            }
        }
    }

    private func connect() async throws {
        try await send(.connect, [1, 0, 0])
        try await send(.connect, [2, 0, 0])
        try await send(.getExtDeviceInfo, [sonySdkVersion, 1])
        try await send(.connect, [3, 0, 0])
        try await readProperties(onlyChanged: false)
    }

    private func readProperties(onlyChanged: Bool) async throws {
        let data = try await send(.getAllProperties, [onlyChanged ? 1 : 0])
        var properties = properties
        for property in try parseSonyCameraProperties(data: data) {
            properties[property.code] = property
        }
        if properties != self.properties {
            self.properties = properties
            delegate?.sonyCameraUsbProperties(properties: properties)
        }
    }

    private func readLiveViewImage() async throws {
        let (code, data) = try await request(.getObject, [liveViewObject])
        guard code == ptpResponseOk, let image = parseSonyCameraLiveViewImage(data: data),
              image != latestImage
        else {
            try await Task.sleep(nanoseconds: 10_000_000)
            return
        }
        latestImage = image
        if !videoStarted {
            videoStarted = true
            delegate?.sonyCameraUsbVideoStarted()
        }
        let presentationTimeStamp = CMTime(seconds: currentPresentationTimeStamp().seconds + latency)
        let delegate = delegate
        sonyCameraUsbQueue.async {
            guard let sampleBuffer = self.decoder.decode(
                jpeg: image,
                presentationTimeStamp: presentationTimeStamp
            ) else {
                return
            }
            delegate?.sonyCameraUsbOnVideoBuffer(sampleBuffer)
        }
    }

    private func stopVideo() {
        guard videoStarted else {
            return
        }
        videoStarted = false
        delegate?.sonyCameraUsbVideoStopped()
    }

    private func execute(command: Command) async {
        do {
            switch command {
            case let .set(code, data):
                try await send(.setProperty, [UInt32(code)], data: data)
            case .toggleRecording:
                try await setControl(recordControl, controlPressed)
                try await Task.sleep(nanoseconds: 200_000_000)
                try await setControl(recordControl, controlReleased)
            }
        } catch {
            logger.info("sony-camera-usb: Command \(command) failed with error \(error)")
        }
    }

    private func setControl(_ control: UInt32, _ value: UInt16) async throws {
        let writer = ByteWriter()
        writer.writeUInt16Le(value)
        try await send(.setControl, [control], data: writer.data)
    }

    @discardableResult
    private func send(
        _ operation: Operation,
        _ parameters: [UInt32],
        data: Data? = nil
    ) async throws -> Data {
        let (code, data) = try await request(operation, parameters, data: data)
        guard code == ptpResponseOk else {
            throw "\(operation) failed with response 0x\(String(code, radix: 16))"
        }
        return data
    }

    private func request(
        _ operation: Operation,
        _ parameters: [UInt32],
        data: Data? = nil
    ) async throws -> (UInt16, Data) {
        guard let camera, pending == nil else {
            throw "Sony camera is not available"
        }
        transactionId += 1
        let transactionId = transactionId
        let command = packPtpUsbCommand(
            code: operation.rawValue,
            transactionId: transactionId,
            parameters: parameters
        )
        let (data, response) = try await withCheckedThrowingContinuation { continuation in
            pending = continuation
            requestTimer.startSingleShot(timeout: requestTimeout) { [weak self] in
                self?.complete(transactionId: transactionId, result: .failure("\(operation) timed out"))
            }
            camera.requestSendPTPCommand(command, outData: data) { [weak self] data, response, error in
                DispatchQueue.main.async {
                    self?.complete(
                        transactionId: transactionId,
                        result: error.map { .failure($0) } ?? .success((data, response))
                    )
                }
            }
        }
        return try (PtpUsbResponse(data: response).code, data)
    }

    private func complete(transactionId: UInt32, result: Result<(Data, Data), any Error>) {
        guard transactionId == self.transactionId, let pending else {
            return
        }
        requestTimer.stop()
        self.pending = nil
        pending.resume(with: result)
    }
}

extension SonyCameraUsb: ICDeviceBrowserDelegate {
    nonisolated func deviceBrowser(_: ICDeviceBrowser, didAdd device: ICDevice, moreComing _: Bool) {
        nonisolated(unsafe) let camera = device as? ICCameraDevice
        DispatchQueue.main.async {
            if let camera {
                self.addCamera(camera)
            }
        }
    }

    nonisolated func deviceBrowser(_: ICDeviceBrowser, didRemove device: ICDevice, moreGoing _: Bool) {
        handleRemoved(device: device)
    }
}

extension SonyCameraUsb: ICCameraDeviceDelegate {
    private nonisolated func handleRemoved(device: ICDevice) {
        nonisolated(unsafe) let device = device
        DispatchQueue.main.async {
            if device === self.camera {
                self.removeCamera()
            }
        }
    }

    nonisolated func didRemove(_ device: ICDevice) {
        handleRemoved(device: device)
    }

    nonisolated func device(_ device: ICDevice, didOpenSessionWithError error: (any Error)?) {
        nonisolated(unsafe) let device = device
        DispatchQueue.main.async {
            self.handleSessionOpened(camera: device, error: error)
        }
    }

    nonisolated func device(_: ICDevice, didCloseSessionWithError _: (any Error)?) {}

    nonisolated func deviceDidBecomeReady(withCompleteContentCatalog _: ICCameraDevice) {}

    nonisolated func cameraDevice(_: ICCameraDevice, didAdd _: [ICCameraItem]) {}

    nonisolated func cameraDevice(_: ICCameraDevice, didRemove _: [ICCameraItem]) {}

    nonisolated func cameraDevice(_: ICCameraDevice, didRenameItems _: [ICCameraItem]) {}

    nonisolated func cameraDevice(
        _: ICCameraDevice,
        didReceiveThumbnail _: CGImage?,
        for _: ICCameraItem,
        error _: (any Error)?
    ) {}

    nonisolated func cameraDevice(
        _: ICCameraDevice,
        didReceiveMetadata _: [AnyHashable: Any]?,
        for _: ICCameraItem,
        error _: (any Error)?
    ) {}

    nonisolated func cameraDeviceDidChangeCapability(_: ICCameraDevice) {}

    nonisolated func cameraDevice(_: ICCameraDevice, didReceivePTPEvent _: Data) {}

    nonisolated func cameraDeviceDidRemoveAccessRestriction(_: ICDevice) {}

    nonisolated func cameraDeviceDidEnableAccessRestriction(_: ICDevice) {}
}
