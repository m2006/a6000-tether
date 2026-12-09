import Foundation

enum PTPCommandBuilder {
    /// 组装完整 PTP 命令容器（小端）。
    /// ImageCaptureCore 会忽略事务号；这里固定写 1。
    static func command(opcode: UInt16, parameters: [UInt32] = [], transactionID: UInt32 = 1) -> Data {
        let length = 12 + parameters.count * 4
        var data = Data(capacity: length)
        data.appendLE(UInt32(length))
        data.appendLE(PTPContainerType.command.rawValue)
        data.appendLE(opcode)
        data.appendLE(transactionID)
        for parameter in parameters {
            data.appendLE(parameter)
        }
        return data
    }

    static func uint16Data(_ value: UInt16) -> Data {
        var data = Data(capacity: 2)
        data.appendLE(value)
        return data
    }

    static func uint8Data(_ value: UInt8) -> Data {
        Data([value])
    }
}

enum PTPResponseParser {
    static func isResponseContainer(_ data: Data) -> Bool {
        guard data.count >= 12 else { return false }
        let declared = data.readLE(UInt32.self, at: 0)
        let type = data.readLE(UInt16.self, at: 4)
        return type == PTPContainerType.response.rawValue && declared >= 12 && declared <= UInt32(data.count)
    }

    /// 选出 Type-3 响应容器。ImageCaptureCore 两个返回缓冲的顺序不稳定：
    /// 第二个名字叫 ptpResponseData，实测索尼连接命令的 8 字节全 0 数据阶段可能在第一个。
    static func splitCompletion(first: Data, second: Data) -> (response: Data, data: Data) {
        let firstIsResponse = isResponseContainer(first)
        let secondIsResponse = isResponseContainer(second)
        if secondIsResponse && !firstIsResponse {
            return (second, first)
        }
        if firstIsResponse && !secondIsResponse {
            return (first, second)
        }
        if secondIsResponse {
            return (second, first)
        }
        // 都不是标准响应容器时，优先用较长且至少 12 字节的那个当响应。
        if second.count >= 12 && second.count >= first.count {
            return (second, first)
        }
        if first.count >= 12 {
            return (first, second)
        }
        return (second, first)
    }

    static func hexPrefix(_ data: Data, limit: Int = 16) -> String {
        let slice = data.prefix(limit)
        let hex = slice.map { String(format: "%02X", $0) }.joined(separator: " ")
        if data.count > limit {
            return "\(hex) …(\(data.count)B)"
        }
        return "\(hex) (\(data.count)B)"
    }

    static func responseCode(from response: Data) throws -> UInt16 {
        if isResponseContainer(response) {
            return response.readLE(UInt16.self, at: 6)
        }
        // 没有容器头时，若只有 2 字节响应码。
        if response.count == 2 {
            return response.readLE(UInt16.self, at: 0)
        }
        guard response.count >= 8 else {
            throw PTPError.truncated(message: "响应少于 8 字节：\(hexPrefix(response))")
        }
        return response.readLE(UInt16.self, at: 6)
    }

    static func ensureOK(_ response: Data, alsoAccept: [UInt16] = []) throws {
        let code = try responseCode(from: response)
        if code == PTPResponseCode.ok || alsoAccept.contains(code) {
            return
        }
        throw PTPError.badResponse(code: code, detail: hexPrefix(response))
    }

    /// 解析 PTP 事件容器，返回 (eventCode, parameters)。
    static func parseEvent(_ event: Data) -> (code: UInt16, parameters: [UInt32])? {
        guard event.count >= 12 else { return nil }
        let type: UInt16 = event.readLE(UInt16.self, at: 4)
        guard type == PTPContainerType.event.rawValue else { return nil }
        let code: UInt16 = event.readLE(UInt16.self, at: 6)
        var parameters: [UInt32] = []
        var offset = 12
        while offset + 4 <= event.count {
            parameters.append(event.readLE(UInt32.self, at: offset))
            offset += 4
        }
        return (code, parameters)
    }
}

enum PTPObjectInfoParser {
    static func parse(_ data: Data) throws -> PTPObjectInfo {
        guard data.count >= 52 else {
            throw PTPError.truncated(message: "ObjectInfo 过短")
        }
        var info = PTPObjectInfo()
        info.storageID = data.readLE(UInt32.self, at: 0)
        info.objectFormat = data.readLE(UInt16.self, at: 4)
        info.protectionStatus = data.readLE(UInt16.self, at: 6)
        info.objectCompressedSize = data.readLE(UInt32.self, at: 8)
        info.thumbFormat = data.readLE(UInt16.self, at: 12)
        info.thumbCompressedSize = data.readLE(UInt32.self, at: 14)
        info.thumbPixWidth = data.readLE(UInt32.self, at: 18)
        info.thumbPixHeight = data.readLE(UInt32.self, at: 22)
        info.imagePixWidth = data.readLE(UInt32.self, at: 26)
        info.imagePixHeight = data.readLE(UInt32.self, at: 30)
        info.imageBitDepth = data.readLE(UInt32.self, at: 34)
        info.parentObject = data.readLE(UInt32.self, at: 38)
        info.associationType = data.readLE(UInt16.self, at: 42)
        info.associationDesc = data.readLE(UInt32.self, at: 44)
        info.sequenceNumber = data.readLE(UInt32.self, at: 48)
        if data.count > 52 {
            info.filename = parsePTPString(data, startingAt: 52) ?? ""
        }
        return info
    }

    private static func parsePTPString(_ data: Data, startingAt offset: Int) -> String? {
        guard offset < data.count else { return nil }
        let charCount = Int(data[offset])
        guard charCount > 0 else { return "" }
        let bytesStart = offset + 1
        let bytesLength = charCount * 2
        guard bytesStart + bytesLength <= data.count else { return nil }
        let slice = data.subdata(in: bytesStart ..< (bytesStart + bytesLength))
        var shorts: [UInt16] = []
        shorts.reserveCapacity(charCount)
        for i in 0 ..< charCount {
            let value: UInt16 = slice.readLE(UInt16.self, at: i * 2)
            if value == 0 { break }
            shorts.append(value)
        }
        return String(utf16CodeUnits: shorts, count: shorts.count)
    }
}

enum ImagePayloadTrimmer {
    /// 若数据前有索尼包装，从 JPEG / TIFF(ARW) 头开始截取。
    static func trimToImagePayload(_ data: Data) -> Data {
        if let jpeg = findHeader(data, bytes: [0xFF, 0xD8]) {
            return data.subdata(in: jpeg ..< data.count)
        }
        if let tiffLE = findHeader(data, bytes: [0x49, 0x49, 0x2A, 0x00]) {
            return data.subdata(in: tiffLE ..< data.count)
        }
        if let tiffBE = findHeader(data, bytes: [0x4D, 0x4D, 0x00, 0x2A]) {
            return data.subdata(in: tiffBE ..< data.count)
        }
        return data
    }

    private static func findHeader(_ data: Data, bytes: [UInt8]) -> Int? {
        guard data.count >= bytes.count else { return nil }
        let limit = min(data.count - bytes.count, 1024)
        if limit < 0 { return nil }
        for start in 0 ... max(0, limit) {
            var matched = true
            for (index, byte) in bytes.enumerated() where data[start + index] != byte {
                matched = false
                break
            }
            if matched { return start }
        }
        return nil
    }
}

extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { rawBuffer in
            append(contentsOf: rawBuffer)
        }
    }

    func readLE<T: FixedWidthInteger>(_ type: T.Type, at offset: Int) -> T {
        precondition(offset + MemoryLayout<T>.size <= count)
        return self.withUnsafeBytes { rawBuffer in
            let value = rawBuffer.loadUnaligned(fromByteOffset: offset, as: T.self)
            return T(littleEndian: value)
        }
    }
}
