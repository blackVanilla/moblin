import Foundation
@testable import Moblin
import Testing

struct SonyCameraPropertyCodeSuite {
    @Test(arguments: [
        (.aperture, 280, "f/2.8"),
        (.aperture, 1100, "f/11"),
        (.aperture, 0xFFFF, "-"),
        (.shutterSpeed, 0x0001_0032, "1/50"),
        (.shutterSpeed, 0x0020_000A, "3.2\""),
        (.shutterSpeed, 0x000A_000A, "1\""),
        (.shutterSpeed, 0xFFFF_FFFF, "-"),
        (.iso, 800, "800"),
        (.iso, 0x1000_0064, "100"),
        (.colorTemperature, 5600, "5600 K"),
        (.exposureMode, 0x0000_0001, "M"),
        (.exposureMode, 0x0001_0002, "P"),
        (.exposureMode, 0x0002_0003, "A"),
        (.exposureMode, 0x0003_0004, "S"),
        (.exposureMode, 0x0004_8000, String(localized: "Auto")),
        (.exposureMode, 0x0007_8053, String(localized: "\("M") (movie)")),
        (.exposureMode, 0x0007_8051, String(localized: "\("A") (movie)")),
        (.exposureMode, 0x0009_8059, String(localized: "\("P") (S&Q)")),
        (.exposureMode, 0x000C_8086, String(localized: "\("M") (interval)")),
        (.exposureMode, 0x000A_8088, "0xA8088"),
        (.focusMode, 0x8004, "AF-C"),
        (.focusMode, 0x1234, "0x1234"),
        (.battery, 93, "93"),
    ] as [(SonyCameraPropertyCode, UInt64, String)])
    func format(code: SonyCameraPropertyCode, value: UInt64, expected: String) {
        #expect(formatSonyCameraValue(code: code, value: .unsigned(value)) == expected)
    }

    @Test(arguments: [(0, "+0.0 EV"), (300, "+0.3 EV"), (-1700, "-1.7 EV")] as [(Int64, String)])
    func formatExposureCompensation(value: Int64, expected: String) {
        #expect(formatSonyCameraValue(code: .exposureCompensation, value: .signed(value)) == expected)
    }

    @Test
    func rangeSettableValues() {
        let property = SonyCameraProperty(
            code: SonyCameraPropertyCode.colorTemperature.rawValue,
            dataType: 4,
            writable: true,
            enabled: 1,
            value: .unsigned(3800),
            form: .range(minimum: .unsigned(2500), maximum: .unsigned(2800), step: .unsigned(100))
        )
        #expect(property.settableValues() == [
            .unsigned(2500),
            .unsigned(2600),
            .unsigned(2700),
            .unsigned(2800),
        ])
    }

    @Test(arguments: [(UInt64(0), UInt64(100)), (1, 0)])
    func rangeNotSettableValues(step: UInt64, minimum: UInt64) {
        let property = SonyCameraProperty(
            code: SonyCameraPropertyCode.remainingRecordingTime.rawValue,
            dataType: 6,
            writable: true,
            enabled: 1,
            value: .unsigned(0),
            form: .range(minimum: .unsigned(minimum), maximum: .unsigned(0xFFFF_FFFF), step: .unsigned(step))
        )
        #expect(property.settableValues().isEmpty)
    }

    @Test
    func summary() {
        var properties: SonyCameraProperties = [:]
        #expect(properties.batteryPercentage() == nil)
        #expect(!properties.isRecording())
        properties[SonyCameraPropertyCode.battery.rawValue] = makeProperty(.battery, .signed(-1))
        #expect(properties.batteryPercentage() == nil)
        properties[SonyCameraPropertyCode.battery.rawValue] = makeProperty(.battery, .signed(93))
        #expect(properties.batteryPercentage() == 93)
        properties[SonyCameraPropertyCode.recordingState.rawValue] = makeProperty(
            .recordingState,
            .unsigned(1)
        )
        #expect(properties.isRecording())
        properties[SonyCameraPropertyCode.lens.rawValue] = makeProperty(.lens, .string("E 9mm"))
        #expect(properties.text(.lens) == "E 9mm")
    }

    @Test(arguments: [("", nil), ("----", nil), ("E 9mm", "E 9mm"), ("FE 24-70mm", "FE 24-70mm")]
        as [(String, String?)])
    func text(value: String, expected: String?) {
        let properties = [SonyCameraPropertyCode.lens.rawValue: makeProperty(.lens, .string(value))]
        #expect(properties.text(.lens) == expected)
    }

    @Test(arguments: [(0, 0, nil), (60, 0, 60), (0, 120, 120), (60, 120, 60)] as [(UInt64, UInt64, Int64?)])
    func remainingRecordingTime(slot1: UInt64, slot2: UInt64, expected: Int64?) {
        let properties = [
            SonyCameraPropertyCode.remainingRecordingTime.rawValue: makeProperty(
                .remainingRecordingTime,
                .unsigned(slot1)
            ),
            SonyCameraPropertyCode.remainingRecordingTimeSlot2.rawValue: makeProperty(
                .remainingRecordingTimeSlot2,
                .unsigned(slot2)
            ),
        ]
        #expect(properties.remainingRecordingTime() == expected)
    }

    private func makeProperty(_ code: SonyCameraPropertyCode,
                              _ value: SonyCameraValue) -> SonyCameraProperty
    {
        .init(code: code.rawValue, dataType: 0, writable: false, enabled: 1, value: value, form: .none)
    }
}
