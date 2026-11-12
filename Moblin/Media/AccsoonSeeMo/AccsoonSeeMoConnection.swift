@preconcurrency import ExternalAccessory
import Foundation

let accsoonSeeMoAccessoryProtocol = "com.accsoon.rtmsu"

protocol AccsoonSeeMoConnectionDelegate: AnyObject {
    func accsoonSeeMoConnectionData(connection: AccsoonSeeMoConnection, data: Data)
    func accsoonSeeMoConnectionClosed(connection: AccsoonSeeMoConnection)
}

class AccsoonSeeMoConnection: NSObject, StreamDelegate, @unchecked Sendable {
    private let session: EASession
    private let inputStream: InputStream
    private let outputStream: OutputStream
    private var runLoop: RunLoop?
    private var running = true
    private var outgoing = Data()
    private var readBuffer = [UInt8](repeating: 0, count: 256 * 1024)
    weak var delegate: (any AccsoonSeeMoConnectionDelegate)?

    init?(accessory: EAAccessory) {
        guard let session = EASession(accessory: accessory, forProtocol: accsoonSeeMoAccessoryProtocol),
              let inputStream = session.inputStream,
              let outputStream = session.outputStream
        else {
            return nil
        }
        self.session = session
        self.inputStream = inputStream
        self.outputStream = outputStream
    }

    func start() {
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread {
            self.run(ready: ready)
        }
        thread.name = "accsoon-seemo"
        thread.qualityOfService = .userInitiated
        thread.start()
        ready.wait()
    }

    func stop(delay: Double) {
        perform {
            Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { _ in
                self.close()
            }
        }
    }

    func send(data: Data) {
        perform {
            self.outgoing += data
            self.flush()
        }
    }

    private func perform(block: @escaping @Sendable () -> Void) {
        guard let runLoop else {
            return
        }
        runLoop.perform(block)
        CFRunLoopWakeUp(runLoop.getCFRunLoop())
    }

    private func run(ready: DispatchSemaphore) {
        let runLoop = RunLoop.current
        self.runLoop = runLoop
        for stream in [inputStream, outputStream] {
            stream.delegate = self
            stream.schedule(in: runLoop, forMode: .default)
            stream.open()
        }
        ready.signal()
        while running {
            runLoop.run(mode: .default, before: .distantFuture)
        }
    }

    private func close() {
        guard running else {
            return
        }
        running = false
        for stream in [inputStream, outputStream] {
            stream.delegate = nil
            stream.close()
            stream.remove(from: .current, forMode: .default)
        }
        delegate?.accsoonSeeMoConnectionClosed(connection: self)
    }

    private func flush() {
        while !outgoing.isEmpty, outputStream.hasSpaceAvailable {
            let written = outgoing.withUnsafeBytes { pointer in
                outputStream.write(pointer.bindMemory(to: UInt8.self).baseAddress!, maxLength: pointer.count)
            }
            guard written > 0 else {
                break
            }
            outgoing = outgoing.subdata(in: written ..< outgoing.count)
        }
    }

    private func read() {
        var rounds = 0
        while inputStream.hasBytesAvailable, rounds < 32 {
            let count = inputStream.read(&readBuffer, maxLength: readBuffer.count)
            guard count > 0 else {
                break
            }
            let data = Data(bytes: readBuffer, count: count)
            delegate?.accsoonSeeMoConnectionData(connection: self, data: data)
            rounds += 1
        }
    }

    func stream(_ stream: Stream, handle eventCode: Stream.Event) {
        guard running else {
            return
        }
        switch eventCode {
        case .hasBytesAvailable:
            if stream === inputStream {
                read()
            }
        case .hasSpaceAvailable:
            flush()
        case .endEncountered, .errorOccurred:
            close()
        default:
            break
        }
    }
}
