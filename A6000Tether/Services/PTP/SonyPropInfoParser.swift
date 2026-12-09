import Foundation

/// 解析索尼 0x9209 SDIO_GetAllExtDevicePropInfo 返回的属性表。
/// 数据前 8 字节：条目数 u32 + 保留 u32；之后每条带 isenabled 的扩展属性描述。
enum SonyPropInfoParser {
    static let imageInMemoryThreshold: UInt16 = 0x8000

    static func objectInMemoryValue(from payload: Data) throws -> UInt16? {
        try readCurrentUInt16(propCode: SonyPropCode.objectInMemory, from: payload)
    }

    static func isImageInMemory(_ payload: Data) throws -> Bool {
        guard let value = try objectInMemoryValue(from: payload) else { return false }
        return value >= imageInMemoryThreshold
    }

    static func readCurrentUInt16(propCode: UInt16, from payload: Data) throws -> UInt16? {
        guard payload.count >= 8 else {
            throw PTPError.truncated(message: "属性表过短")
        }
        let count = Int(payload.readLE(UInt32.self, at: 0))
        var offset = 8
        for _ in 0 ..< count {
            let parsed = try parseOne(payload, startingAt: offset)
            if parsed.propCode == propCode {
                return currentUInt16(datatype: parsed.datatype, bytes: parsed.currentValueBytes)
            }
            offset = parsed.nextOffset
        }
        return nil
    }

    private struct ParsedProp {
        let propCode: UInt16
        let datatype: UInt16
        let currentValueBytes: Data
        let nextOffset: Int
    }

    private static func parseOne(_ data: Data, startingAt start: Int) throws -> ParsedProp {
        guard start + 6 <= data.count else {
            throw PTPError.truncated(message: "属性头不足")
        }
        let propCode: UInt16 = data.readLE(UInt16.self, at: start)
        let datatype: UInt16 = data.readLE(UInt16.self, at: start + 2)
        // getset at +4, isenabled at +5
        var offset = start + 6

        let defaultBytes = try readValueBytes(data, datatype: datatype, at: &offset)
        let currentBytes = try readValueBytes(data, datatype: datatype, at: &offset)

        guard offset < data.count else {
            return ParsedProp(
                propCode: propCode,
                datatype: datatype,
                currentValueBytes: currentBytes,
                nextOffset: offset
            )
        }
        let formFlag = data[offset]
        offset += 1
        try skipForm(data, datatype: datatype, formFlag: formFlag, at: &offset)

        _ = defaultBytes
        return ParsedProp(
            propCode: propCode,
            datatype: datatype,
            currentValueBytes: currentBytes,
            nextOffset: offset
        )
    }

    private static func readValueBytes(_ data: Data, datatype: UInt16, at offset: inout Int) throws -> Data {
        if datatype == PTPDataType.unicodeString.rawValue {
            guard offset < data.count else {
                throw PTPError.truncated(message: "字符串长度缺失")
            }
            let charCount = Int(data[offset])
            offset += 1
            let byteCount = charCount * 2
            guard offset + byteCount <= data.count else {
                throw PTPError.truncated(message: "字符串内容不足")
            }
            let slice = data.subdata(in: offset ..< (offset + byteCount))
            offset += byteCount
            return slice
        }

        if datatype & 0x4000 != 0 {
            // 数组：先 UINT32 元素个数，再元素
            guard offset + 4 <= data.count else {
                throw PTPError.truncated(message: "数组长度不足")
            }
            let elementCount = Int(data.readLE(UInt32.self, at: offset))
            offset += 4
            let elementType = datatype & ~UInt16(0x4000)
            let elementSize = try scalarSize(elementType)
            let total = elementCount * elementSize
            guard offset + total <= data.count else {
                throw PTPError.truncated(message: "数组内容不足")
            }
            let slice = data.subdata(in: offset ..< (offset + total))
            offset += total
            return slice
        }

        let size = try scalarSize(datatype)
        guard offset + size <= data.count else {
            throw PTPError.truncated(message: "标量值不足")
        }
        let slice = data.subdata(in: offset ..< (offset + size))
        offset += size
        return slice
    }

    private static func skipForm(_ data: Data, datatype: UInt16, formFlag: UInt8, at offset: inout Int) throws {
        switch formFlag {
        case 0:
            return
        case 1:
            // Range: min, max, step
            _ = try readValueBytes(data, datatype: datatype, at: &offset)
            _ = try readValueBytes(data, datatype: datatype, at: &offset)
            _ = try readValueBytes(data, datatype: datatype, at: &offset)
        case 2:
            guard offset + 2 <= data.count else {
                throw PTPError.truncated(message: "枚举数量不足")
            }
            let count = Int(data.readLE(UInt16.self, at: offset))
            offset += 2
            for _ in 0 ..< count {
                _ = try readValueBytes(data, datatype: datatype, at: &offset)
            }
        default:
            // 未知 form，尽量不再往下读，交给外层按条目数约束
            return
        }
    }

    private static func scalarSize(_ datatype: UInt16) throws -> Int {
        switch datatype {
        case PTPDataType.int8.rawValue, PTPDataType.uint8.rawValue:
            return 1
        case PTPDataType.int16.rawValue, PTPDataType.uint16.rawValue:
            return 2
        case PTPDataType.int32.rawValue, PTPDataType.uint32.rawValue:
            return 4
        case PTPDataType.int64.rawValue, PTPDataType.uint64.rawValue:
            return 8
        case PTPDataType.int128.rawValue, PTPDataType.uint128.rawValue:
            return 16
        default:
            // 保守：多数索尼属性是 1/2/4 字节；未知时按 2 字节避免彻底失败
            if datatype == 0 { return 0 }
            throw PTPError.truncated(message: String(format: "未知数据类型 0x%04X", datatype))
        }
    }

    private static func currentUInt16(datatype: UInt16, bytes: Data) -> UInt16? {
        switch datatype {
        case PTPDataType.uint8.rawValue, PTPDataType.int8.rawValue:
            guard let first = bytes.first else { return nil }
            return UInt16(first)
        case PTPDataType.uint16.rawValue, PTPDataType.int16.rawValue:
            guard bytes.count >= 2 else { return nil }
            return bytes.readLE(UInt16.self, at: 0)
        case PTPDataType.uint32.rawValue, PTPDataType.int32.rawValue:
            guard bytes.count >= 4 else { return nil }
            return UInt16(truncatingIfNeeded: bytes.readLE(UInt32.self, at: 0))
        default:
            if bytes.count >= 2 {
                return bytes.readLE(UInt16.self, at: 0)
            }
            if let first = bytes.first {
                return UInt16(first)
            }
            return nil
        }
    }
}
