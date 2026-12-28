import Foundation
@testable import Moblin
import Testing

private struct ValueCase: CustomTestStringConvertible {
    let testDescription: String
    let value: SonyCameraValue
    let dataType: UInt16
    let data: Data
}

struct SonyCameraPropertySuite {
    @Test
    func parseListProperty() throws {
        let data = Data([
            1, 0, 0, 0, 0, 0, 0, 0,
            0x0A, 0x50, 0x04, 0x00, 1, 1,
            0x02, 0x00, 0x01, 0x00,
            2,
            2, 0, 0x01, 0x00, 0x02, 0x00,
            1, 0, 0x01, 0x00,
        ])
        #expect(try parseSonyCameraProperties(data: data) == [
            SonyCameraProperty(code: 0x500A,
                               dataType: 4,
                               writable: true,
                               enabled: 1,
                               value: .unsigned(1),
                               form: .list(settable: [.unsigned(1), .unsigned(2)],
                                           reportable: [.unsigned(1)])),
        ])
    }

    @Test
    func parseRangeAndStringProperties() throws {
        let data = Data([
            2, 0, 0, 0, 0, 0, 0, 0,
            0x01, 0xD0, 0x03, 0x00, 0, 2,
            0x00, 0x00, 0xFF, 0xFF,
            1, 0xFE, 0xFF, 0x02, 0x00, 0x01, 0x00,
            0x78, 0xD2, 0xFF, 0xFF, 0, 1,
            0,
            2, 0x61, 0x00, 0x62, 0x00,
            0,
        ])
        #expect(try parseSonyCameraProperties(data: data) == [
            SonyCameraProperty(code: 0xD001,
                               dataType: 3,
                               writable: false,
                               enabled: 2,
                               value: .signed(-1),
                               form: .range(minimum: .signed(-2), maximum: .signed(2), step: .signed(1))),
            SonyCameraProperty(code: 0xD278,
                               dataType: 0xFFFF,
                               writable: false,
                               enabled: 1,
                               value: .string("ab"),
                               form: .none),
        ])
    }

    @Test(arguments: [
        Data(),
        Data([1, 0, 0, 0, 0, 0, 0, 0]),
        Data([1, 0, 0, 0, 0, 0, 0, 0, 0x0A, 0x50, 0x04, 0x00, 1, 1, 0x02, 0x00, 0x01, 0x00, 3]),
        Data([1, 0, 0, 0, 0, 0, 0, 0, 0x0A, 0x50, 0x0B, 0x00, 1, 1, 0x02, 0x00, 0x01, 0x00, 0]),
    ])
    func parseBadProperties(data: Data) {
        #expect(throws: (any Error).self) {
            try parseSonyCameraProperties(data: data)
        }
    }

    @Test(arguments: [
        ValueCase(testDescription: "int8", value: .signed(-1), dataType: 1, data: Data([0xFF])),
        ValueCase(testDescription: "uint16", value: .unsigned(2), dataType: 4, data: Data([2, 0])),
        ValueCase(testDescription: "uint32",
                  value: .unsigned(0x0001_00FA),
                  dataType: 6,
                  data: Data([0xFA, 0x00, 0x01, 0x00])),
        ValueCase(testDescription: "string",
                  value: .string("a"),
                  dataType: 0xFFFF,
                  data: Data([2, 0x61, 0, 0, 0])),
    ])
    private func packValue(valueCase: ValueCase) throws {
        #expect(try packSonyCameraValue(valueCase.value, dataType: valueCase.dataType) == valueCase.data)
    }

    @Test(arguments: [
        ValueCase(testDescription: "too big", value: .unsigned(256), dataType: 2, data: Data()),
        ValueCase(testDescription: "negative", value: .signed(-1), dataType: 4, data: Data()),
        ValueCase(testDescription: "string as number", value: .string("1"), dataType: 4, data: Data()),
        ValueCase(testDescription: "array type", value: .unsigned(1), dataType: 0x4002, data: Data()),
    ])
    private func packBadValue(valueCase: ValueCase) {
        #expect(throws: (any Error).self) {
            try packSonyCameraValue(valueCase.value, dataType: valueCase.dataType)
        }
    }
}
