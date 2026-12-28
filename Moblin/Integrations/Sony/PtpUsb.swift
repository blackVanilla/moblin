import Foundation

private let ptpUsbHeaderSize = 12

private enum PtpUsbContainerType: UInt16 {
    case command = 1
    case response = 3
}

let ptpResponseOk: UInt16 = 0x2001

struct PtpUsbResponse: Equatable {
    let code: UInt16
    let transactionId: UInt32

    init(data: Data) throws {
        let reader = ByteReader(data: Data(data))
        _ = try reader.readUInt32Le()
        guard try reader.readUInt16Le() == PtpUsbContainerType.response.rawValue else {
            throw "Not a PTP response"
        }
        code = try reader.readUInt16Le()
        transactionId = try reader.readUInt32Le()
    }
}

func packPtpUsbCommand(code: UInt16, transactionId: UInt32, parameters: [UInt32]) -> Data {
    let writer = ByteWriter()
    writer.writeUInt32Le(UInt32(ptpUsbHeaderSize + 4 * parameters.count))
    writer.writeUInt16Le(PtpUsbContainerType.command.rawValue)
    writer.writeUInt16Le(code)
    writer.writeUInt32Le(transactionId)
    for parameter in parameters {
        writer.writeUInt32Le(parameter)
    }
    return writer.data
}
