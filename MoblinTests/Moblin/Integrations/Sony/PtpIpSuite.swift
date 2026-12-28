import Foundation
@testable import Moblin
import Testing

struct PtpIpSuite {
    @Test
    func initCommandRequest() throws {
        let id = try #require(UUID(uuidString: "00010203-0405-0607-0809-0A0B0C0D0E0F"))
        #expect(packPtpIpInitCommandRequest(id: id, name: "Mo") == Data([
            34, 0, 0, 0, 1, 0, 0, 0,
            0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
            0x4D, 0, 0x6F, 0, 0, 0,
            0, 0, 1, 0,
        ]))
    }

    @Test
    func initCommandAck() throws {
        let ack = try PtpIpInitCommandAck(
            payload: Data([5, 0, 0, 0]) + Data(count: 16) + Data([0x46, 0, 0x58, 0, 0, 0, 0, 0, 1, 0])
        )
        #expect(ack.connectionNumber == 5)
        #expect(ack.name == "FX")
    }

    @Test
    func operationWithoutData() {
        #expect(packPtpIpOperation(code: 0x9209, transactionId: 3, parameters: [1], data: nil) == Data([
            22, 0, 0, 0, 6, 0, 0, 0,
            1, 0, 0, 0, 0x09, 0x92, 3, 0, 0, 0, 1, 0, 0, 0,
        ]))
    }

    @Test
    func operationWithData() {
        #expect(packPtpIpOperation(code: 0x9207,
                                   transactionId: 4,
                                   parameters: [0xD2C8],
                                   data: Data([2, 0])) == Data([
                22, 0, 0, 0, 6, 0, 0, 0,
                2, 0, 0, 0, 0x07, 0x92, 4, 0, 0, 0, 0xC8, 0xD2, 0, 0,
                20, 0, 0, 0, 9, 0, 0, 0,
                4, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0,
                14, 0, 0, 0, 12, 0, 0, 0,
                4, 0, 0, 0, 2, 0,
            ]))
    }

    @Test
    func operationResponse() throws {
        let response = try PtpIpOperationResponse(payload: Data([0x01, 0x20, 4, 0, 0, 0, 7, 0, 0, 0]))
        #expect(response.code == 0x2001)
        #expect(response.transactionId == 4)
        #expect(response.parameters == [7])
    }

    @Test(arguments: [
        Data([7, 0, 0, 0, 1, 0, 0, 0]),
        Data([8, 0, 0, 0, 99, 0, 0, 0]),
        Data([0xFF, 0xFF, 0xFF, 0xFF, 1, 0, 0, 0]),
        Data([8, 0, 0, 0]),
    ])
    func badHeader(data: Data) {
        #expect(throws: (any Error).self) {
            try PtpIpHeader(data: data)
        }
    }
}
