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

    static func isDataContainer(_ data: Data) -> Bool {
        guard data.count >= 12 else { return false }
        let declared = data.readLE(UInt32.self, at: 0)
        let type = data.readLE(UInt16.self, at: 4)
        return type == PTPContainerType.data.rawValue && declared >= 12 && declared <= UInt32(data.count)
    }

    /// 识别看起来像图像负载的缓冲，避免被误当成响应。
    static func looksLikeImagePayload(_ data: Data) -> Bool {
        if isDataContainer(data) { return true }
        if data.count >= 2, data[0] == 0xFF, data[1] == 0xD8 { return true }
        if data.count >= 4,
           (data[0] == 0x49 && data[1] == 0x49) || (data[0] == 0x4D && data[1] == 0x4D) {
            return true
        }
        return false
    }

    /// 选出 Type-3 响应容器。ImageCaptureCore 两个返回缓冲的顺序不稳定：
    /// 第二个名字叫 ptpResponseData，实测索尼连接命令的 8 字节全 0 数据阶段可能在第一个。
    /// 对 GetObject：大图数据可能是 Type-2 或裸 JPEG，绝不能按「更长的当响应」误判。
    static func splitCompletion(first: Data, second: Data) -> (response: Data, data: Data) {
        let firstIsResponse = isResponseContainer(first)
        let secondIsResponse = isResponseContainer(second)

        // 最高优先级：标准 Type-3 响应容器（连接修复依赖此逻辑，勿破坏）
        if secondIsResponse && !firstIsResponse {
            return (second, first)
        }
        if firstIsResponse && !secondIsResponse {
            return (first, second)
        }
        if secondIsResponse && firstIsResponse {
            // 两个都像响应时，偏短的更像真响应，另一个交给上层再剥
            if first.count <= second.count {
                return (first, second)
            }
            return (second, first)
        }

        // 都不是 Type-3：按图像负载识别，避免把 JPEG 当成响应
        let firstIsImage = looksLikeImagePayload(first)
        let secondIsImage = looksLikeImagePayload(second)
        if firstIsImage && !secondIsImage {
            return (second, first)
        }
        if secondIsImage && !firstIsImage {
            return (first, second)
        }

        // 兜底：较短的更像响应码缓冲
        if first.count <= second.count {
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
        // GetObjectInfo 数据阶段偶发仍带 Type-2 头
        let payload = ImagePayloadTrimmer.stripPTPDataContainer(data)
        guard payload.count >= 52 else {
            throw PTPError.truncated(message: "ObjectInfo 过短")
        }
        var info = PTPObjectInfo()
        info.storageID = payload.readLE(UInt32.self, at: 0)
        info.objectFormat = payload.readLE(UInt16.self, at: 4)
        info.protectionStatus = payload.readLE(UInt16.self, at: 6)
        info.objectCompressedSize = payload.readLE(UInt32.self, at: 8)
        info.thumbFormat = payload.readLE(UInt16.self, at: 12)
        info.thumbCompressedSize = payload.readLE(UInt32.self, at: 14)
        info.thumbPixWidth = payload.readLE(UInt32.self, at: 18)
        info.thumbPixHeight = payload.readLE(UInt32.self, at: 22)
        info.imagePixWidth = payload.readLE(UInt32.self, at: 26)
        info.imagePixHeight = payload.readLE(UInt32.self, at: 30)
        info.imageBitDepth = payload.readLE(UInt32.self, at: 34)
        info.parentObject = payload.readLE(UInt32.self, at: 38)
        info.associationType = payload.readLE(UInt16.self, at: 42)
        info.associationDesc = payload.readLE(UInt32.self, at: 44)
        info.sequenceNumber = payload.readLE(UInt32.self, at: 48)
        if payload.count > 52 {
            info.filename = parsePTPString(payload, startingAt: 52) ?? ""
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
    /// 若为 Type-2 数据容器，去掉 12 字节头，只保留声明长度内的载荷。
    static func stripPTPDataContainer(_ data: Data) -> Data {
        guard data.count >= 12 else { return data }
        let declared = Int(data.readLE(UInt32.self, at: 0))
        let type = data.readLE(UInt16.self, at: 4)
        guard type == PTPContainerType.data.rawValue,
              declared >= 12,
              declared <= data.count else {
            return data
        }
        return data.subdata(in: 12 ..< declared)
    }

    /// 校验并截取完整 JPEG：以 FF D8 开始，截到最后一个 FF D9。
    static func extractJPEG(_ data: Data) -> Data? {
        guard let start = findHeader(data, bytes: [0xFF, 0xD8], searchLimit: data.count) else {
            return nil
        }
        var end: Int?
        var i = data.count - 2
        while i >= start {
            if data[i] == 0xFF && data[i + 1] == 0xD9 {
                end = i + 2
                break
            }
            i -= 1
        }
        guard let end, end > start + 2 else { return nil }
        return data.subdata(in: start ..< end)
    }

    /// 是否为 TIFF / ARW 头（小端 II*\\0 或大端 MM\\0*）。
    static func isTIFFHeader(_ data: Data, at offset: Int = 0) -> Bool {
        guard data.count >= offset + 4 else { return false }
        let b0 = data[offset], b1 = data[offset + 1], b2 = data[offset + 2], b3 = data[offset + 3]
        return (b0 == 0x49 && b1 == 0x49 && b2 == 0x2A && b3 == 0x00)
            || (b0 == 0x4D && b1 == 0x4D && b2 == 0x00 && b3 == 0x2A)
    }

    /// 若数据前有索尼包装 / Type-2 头，从 JPEG / TIFF(ARW) 头开始截取。
    /// 关键：先认 TIFF/ARW。索尼 ARW 是 TIFF 结构，内嵌 JPEG 预览；
    /// 若先抽 JPEG，会把整份 RAW 丢掉只剩预览。
    static func trimToImagePayload(_ data: Data) -> Data {
        let stripped = stripPTPDataContainer(data)

        // 在文件开头附近找 TIFF：命中则保留完整 ARW/TIFF，绝不抽内嵌 JPEG。
        if let tiffLE = findHeader(stripped, bytes: [0x49, 0x49, 0x2A, 0x00], searchLimit: 64) {
            let jpegNear = findHeader(stripped, bytes: [0xFF, 0xD8], searchLimit: 64)
            if jpegNear == nil || tiffLE <= jpegNear! {
                return stripped.subdata(in: tiffLE ..< stripped.count)
            }
        }
        if let tiffBE = findHeader(stripped, bytes: [0x4D, 0x4D, 0x00, 0x2A], searchLimit: 64) {
            let jpegNear = findHeader(stripped, bytes: [0xFF, 0xD8], searchLimit: 64)
            if jpegNear == nil || tiffBE <= jpegNear! {
                return stripped.subdata(in: tiffBE ..< stripped.count)
            }
        }

        // 纯 JPEG：截到 EOI
        if let jpeg = extractJPEG(stripped) {
            return jpeg
        }

        // 兜底：更大范围再找一次 TIFF
        if let tiffLE = findHeader(stripped, bytes: [0x49, 0x49, 0x2A, 0x00], searchLimit: 4096) {
            return stripped.subdata(in: tiffLE ..< stripped.count)
        }
        if let tiffBE = findHeader(stripped, bytes: [0x4D, 0x4D, 0x00, 0x2A], searchLimit: 4096) {
            return stripped.subdata(in: tiffBE ..< stripped.count)
        }
        return stripped
    }

    private static func findHeader(_ data: Data, bytes: [UInt8], searchLimit: Int? = nil) -> Int? {
        guard data.count >= bytes.count else { return nil }
        let limit = min(data.count - bytes.count, searchLimit ?? 1024)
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
