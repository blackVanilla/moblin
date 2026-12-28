import Foundation

enum SonyCameraPropertyCode: UInt16 {
    case whiteBalance = 0x5005
    case aperture = 0x5007
    case focusMode = 0x500A
    case exposureMode = 0x500E
    case exposureCompensation = 0x5010
    case firmwareVersion = 0xD040
    case lens = 0xD07B
    case streamStatus = 0xD119
    case shutterSpeed = 0xD20D
    case colorTemperature = 0xD20F
    case battery = 0xD218
    case recordingState = 0xD21D
    case iso = 0xD21E
    case remainingRecordingTime = 0xD24A
    case remainingRecordingTimeSlot2 = 0xD258
}

let sonyCameraAdjustableProperties: [SonyCameraPropertyCode] = [
    .exposureMode,
    .iso,
    .shutterSpeed,
    .aperture,
    .exposureCompensation,
    .whiteBalance,
    .colorTemperature,
    .focusMode,
]

typealias SonyCameraProperties = [UInt16: SonyCameraProperty]

extension SonyCameraProperties {
    func get(_ code: SonyCameraPropertyCode) -> SonyCameraProperty? {
        self[code.rawValue]
    }

    func isRecording() -> Bool {
        get(.recordingState)?.value.number() == 1
    }

    func batteryPercentage() -> Int? {
        guard let percentage = get(.battery)?.value.number(), (0 ... 100).contains(percentage) else {
            return nil
        }
        return Int(percentage)
    }

    func remainingRecordingTime() -> Int64? {
        [.remainingRecordingTime, .remainingRecordingTimeSlot2]
            .compactMap { get($0)?.value.number() }
            .first { $0 > 0 }
    }

    func text(_ code: SonyCameraPropertyCode) -> String? {
        guard case let .string(text) = get(code)?.value, !text.allSatisfy({ $0 == "-" }) else {
            return nil
        }
        return text
    }
}

func formatSonyCameraValue(code: SonyCameraPropertyCode, value: SonyCameraValue) -> String {
    guard let number = value.number() else {
        return ""
    }
    switch code {
    case .aperture:
        return formatSonyCameraAperture(number)
    case .shutterSpeed:
        return formatSonyCameraShutterSpeed(number)
    case .iso:
        return formatSonyCameraIso(number)
    case .exposureCompensation:
        return String(format: "%+.1f EV", Double(number) / 1000)
    case .colorTemperature:
        return "\(number) K"
    case .exposureMode:
        return formatSonyCameraExposureMode(number)
    case .whiteBalance:
        return formatSonyCameraWhiteBalance(number)
    case .focusMode:
        return formatSonyCameraFocusMode(number)
    default:
        return String(number)
    }
}

private func formatSonyCameraAperture(_ number: Int64) -> String {
    guard (1 ..< 0xFFFE).contains(number) else {
        return "-"
    }
    return String(format: number < 1000 ? "f/%.1f" : "f/%.0f", Double(number) / 100)
}

private func formatSonyCameraShutterSpeed(_ number: Int64) -> String {
    let numerator = number >> 16
    let denominator = number & 0xFFFF
    if number == 0 {
        return String(localized: "Bulb")
    } else if denominator == 0 || number == 0xFFFF_FFFF {
        return "-"
    } else if numerator == 1 {
        return "1/\(denominator)"
    } else {
        return String(format: "%g\"", Double(numerator) / Double(denominator))
    }
}

private func formatSonyCameraIso(_ number: Int64) -> String {
    let iso = number & 0xFFFFFF
    return iso == 0xFFFFFF ? String(localized: "Auto") : String(iso)
}

private func formatSonyCameraExposureMode(_ number: Int64) -> String {
    let modes = ["P", "A", "S", "M", String(localized: "Auto")]
    let mode = number & 0xFFFF
    return switch mode {
    case 0x0001:
        modes[3]
    case 0x0002 ... 0x0004:
        modes[Int(mode - 0x0002)]
    case 0x8000:
        modes[4]
    case 0x8050 ... 0x8054:
        String(localized: "\(modes[Int(mode - 0x8050)]) (movie)")
    case 0x8059 ... 0x805D:
        String(localized: "\(modes[Int(mode - 0x8059)]) (S&Q)")
    case 0x8083 ... 0x8087:
        String(localized: "\(modes[Int(mode - 0x8083)]) (interval)")
    default:
        formatSonyCameraUnknownValue(number)
    }
}

private func formatSonyCameraWhiteBalance(_ number: Int64) -> String {
    switch number {
    case 0x0002:
        String(localized: "Auto")
    case 0x0004:
        String(localized: "Daylight")
    case 0x0006:
        String(localized: "Incandescent")
    case 0x8001:
        String(localized: "Fluorescent: warm white")
    case 0x8002:
        String(localized: "Fluorescent: cool white")
    case 0x8003:
        String(localized: "Fluorescent: day white")
    case 0x8004:
        String(localized: "Fluorescent: daylight")
    case 0x8010:
        String(localized: "Cloudy")
    case 0x8011:
        String(localized: "Shade")
    case 0x8012:
        String(localized: "Color temperature")
    case 0x8020 ... 0x8022:
        String(localized: "Custom \(Int(number - 0x801F))")
    case 0x8030:
        String(localized: "Underwater auto")
    default:
        formatSonyCameraUnknownValue(number)
    }
}

private func formatSonyCameraFocusMode(_ number: Int64) -> String {
    switch number {
    case 0x0001:
        "MF"
    case 0x0002:
        "AF-S"
    case 0x8004:
        "AF-C"
    case 0x8005:
        "AF-A"
    case 0x8006:
        "DMF"
    default:
        formatSonyCameraUnknownValue(number)
    }
}

private func formatSonyCameraUnknownValue(_ number: Int64) -> String {
    "0x" + String(number, radix: 16, uppercase: true)
}
