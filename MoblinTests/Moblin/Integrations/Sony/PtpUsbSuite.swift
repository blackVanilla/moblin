import Foundation
@testable import Moblin
import Testing

struct PtpUsbSuite {
    @Test
    func packCommand() {
        let command = packPtpUsbCommand(code: 0x9209, transactionId: 5, parameters: [1])
        #expect(command.hexString() == "10000000010009920500000001000000")
    }

    @Test
    func unpackResponse() throws {
        let response = try PtpUsbResponse(data: Data(hexString: "0c0000000300012005000000"))
        #expect(response.code == ptpResponseOk)
        #expect(response.transactionId == 5)
    }

    @Test(arguments: ["", "0c00000003000120", "0c0000000200012005000000"])
    func unpackBadResponse(hexString: String) throws {
        let data = try Data(hexString: hexString)
        #expect(throws: (any Error).self) {
            try PtpUsbResponse(data: data)
        }
    }

    @Test
    func liveViewImage() throws {
        let data = try Data(hexString: "0a000000030000000000ffd8ff00")
        #expect(parseSonyCameraLiveViewImage(data: data)?.hexString() == "ffd8ff")
    }

    @Test(arguments: ["", "0800000000000000", "0800000003000000ffd8"])
    func liveViewImageBad(hexString: String) throws {
        let data = try Data(hexString: hexString)
        #expect(parseSonyCameraLiveViewImage(data: data) == nil)
    }
}
