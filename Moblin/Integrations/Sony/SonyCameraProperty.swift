import Foundation

enum SonyCameraValue: Equatable, Hashable {
    case signed(Int64)
    case unsigned(UInt64)
    case string(String)
    case array([SonyCameraValue])

    func number() -> Int64? {
        switch self {
        case let .signed(value):
            value
        case let .unsigned(value):
            Int64(exactly: value)
        case .string, .array:
            nil
        }
    }
}

enum SonyCameraPropertyForm: Equatable {
    case none
    case range(minimum: SonyCameraValue, maximum: SonyCameraValue, step: SonyCameraValue)
    case list(settable: [SonyCameraValue], reportable: [SonyCameraValue])
}

struct SonyCameraProperty: Equatable {
    let code: UInt16
    let dataType: UInt16
    let writable: Bool
    let enabled: UInt8
    let value: SonyCameraValue
    let form: SonyCameraPropertyForm

    func canSet() -> Bool {
        writable && enabled == 1
    }

    func settableValues() -> [SonyCameraValue] {
        switch form {
        case let .list(settable, _):
            settable
        case let .range(minimum, maximum, step):
            sonyCameraRangeValues(minimum: minimum, maximum: maximum, step: step)
        case .none:
            []
        }
    }
}

private func sonyCameraRangeValues(
    minimum: SonyCameraValue,
    maximum: SonyCameraValue,
    step: SonyCameraValue
) -> [SonyCameraValue] {
    guard case let .unsigned(minimum) = minimum,
          case let .unsigned(maximum) = maximum,
          case let .unsigned(step) = step,
          step > 0,
          maximum >= minimum,
          (maximum - minimum) / step < 200
    else {
        return []
    }
    return stride(from: minimum, through: maximum, by: Int(step)).map { .unsigned($0) }
}

func parseSonyCameraProperties(data: Data) throws -> [SonyCameraProperty] {
    let reader = ByteReader(data: data)
    let count = try reader.readUInt64Le()
    var properties: [SonyCameraProperty] = []
    for _ in 0 ..< count {
        try properties.append(readSonyCameraProperty(reader: reader))
    }
    return properties
}

func packSonyCameraValue(_ value: SonyCameraValue, dataType: UInt16) throws -> Data {
    let writer = ByteWriter()
    if case let .string(text) = value, dataType == 0xFFFF {
        let units = Array(text.utf16) + [0]
        guard let count = UInt8(exactly: units.count) else {
            throw "Sony camera string is too long"
        }
        writer.writeUInt8(count)
        for unit in units {
            writer.writeUInt16Le(unit)
        }
        return writer.data
    }
    guard let number = value.number() else {
        throw "Sony camera value does not match data type \(dataType)"
    }
    switch dataType {
    case 1:
        try writer.writeUInt8(UInt8(bitPattern: exactly(number)))
    case 2:
        try writer.writeUInt8(exactly(number))
    case 3:
        try writer.writeUInt16Le(UInt16(bitPattern: exactly(number)))
    case 4:
        try writer.writeUInt16Le(exactly(number))
    case 5:
        try writer.writeUInt32Le(UInt32(bitPattern: exactly(number)))
    case 6:
        try writer.writeUInt32Le(exactly(number))
    case 7:
        writer.writeUInt64Le(UInt64(bitPattern: number))
    case 8:
        try writer.writeUInt64Le(exactly(number))
    default:
        throw "Unsupported Sony camera data type \(dataType)"
    }
    return writer.data
}

private func exactly<T: FixedWidthInteger>(_ number: Int64) throws -> T {
    guard let value = T(exactly: number) else {
        throw "Sony camera value \(number) is out of range"
    }
    return value
}

private func readSonyCameraProperty(reader: ByteReader) throws -> SonyCameraProperty {
    let code = try reader.readUInt16Le()
    let dataType = try reader.readUInt16Le()
    let writable = try reader.readUInt8() == 1
    let enabled = try reader.readUInt8()
    _ = try readValue(reader: reader, dataType: dataType)
    let value = try readValue(reader: reader, dataType: dataType)
    let form: SonyCameraPropertyForm
    switch try reader.readUInt8() {
    case 0:
        form = .none
    case 1:
        form = try .range(minimum: readValue(reader: reader, dataType: dataType),
                          maximum: readValue(reader: reader, dataType: dataType),
                          step: readValue(reader: reader, dataType: dataType))
    case 2:
        form = try .list(settable: readValues(reader: reader, dataType: dataType),
                         reportable: readValues(reader: reader, dataType: dataType))
    case let value:
        throw "Unknown Sony camera property form \(value)"
    }
    return SonyCameraProperty(code: code,
                              dataType: dataType,
                              writable: writable,
                              enabled: enabled,
                              value: value,
                              form: form)
}

private func readValues(reader: ByteReader, dataType: UInt16) throws -> [SonyCameraValue] {
    let count = try reader.readUInt16Le()
    var values: [SonyCameraValue] = []
    for _ in 0 ..< count {
        try values.append(readValue(reader: reader, dataType: dataType))
    }
    return values
}

private func readValue(reader: ByteReader, dataType: UInt16) throws -> SonyCameraValue {
    switch dataType {
    case 1:
        return try .signed(Int64(Int8(bitPattern: reader.readUInt8())))
    case 2:
        return try .unsigned(UInt64(reader.readUInt8()))
    case 3:
        return try .signed(Int64(Int16(bitPattern: reader.readUInt16Le())))
    case 4:
        return try .unsigned(UInt64(reader.readUInt16Le()))
    case 5:
        return try .signed(Int64(Int32(bitPattern: reader.readUInt32Le())))
    case 6:
        return try .unsigned(UInt64(reader.readUInt32Le()))
    case 7:
        return try .signed(Int64(bitPattern: reader.readUInt64Le()))
    case 8:
        return try .unsigned(reader.readUInt64Le())
    case 0x4001 ... 0x4008:
        let count = try reader.readUInt32Le()
        var values: [SonyCameraValue] = []
        for _ in 0 ..< count {
            try values.append(readValue(reader: reader, dataType: dataType & 0xFF))
        }
        return .array(values)
    case 0xFFFF:
        var units: [UInt16] = []
        for _ in try 0 ..< reader.readUInt8() {
            try units.append(reader.readUInt16Le())
        }
        if units.last == 0 {
            units.removeLast()
        }
        return .string(String(decoding: units, as: UTF16.self))
    default:
        throw "Unsupported Sony camera data type \(dataType)"
    }
}
