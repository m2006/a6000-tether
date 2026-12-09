import Foundation
import ImageCaptureCore

/// 负责索尼 SDIO 握手、轮询 ObjectInMemory、下载虚拟对象、应用内快门。
final class SonyCameraSession {
    let camera: ICCameraDevice
    private let client: PTPClient

    private var objectAddedFlag = false
    private let flagLock = NSLock()
    private(set) var protocolVersion: UInt16 = 0
    private(set) var isOldProtocol: Bool = true
    private(set) var leftoverImage: (info: PTPObjectInfo, data: Data)?

    /// 成功取图后，在 D215 仍显示有图时先别重复 GetObject，等内存标志落下或新 ObjectAdded。
    private var suppressPropReadyUntilClear = false

    var onLog: ((String) -> Void)?

    init(camera: ICCameraDevice) {
        self.camera = camera
        self.client = PTPClient(device: camera)
        camera.ptpEventHandler = { [weak self] eventData in
            self?.handlePTPEvent(eventData)
        }
    }

    var cameraName: String {
        camera.name ?? "索尼相机"
    }

    func prepare() async throws {
        try await openSessionIfNeeded()
        try await performSDIOHandshake()
        try await setApplicationPriorityIfPossible()
        // 连接后若内存里已有残留对象，先取走并交给上层保存，避免第一张被旧图顶替。
        if (try? await isImageReady(peekOnly: true)) == true {
            onLog?("发现残留联机照片，正在取回…")
            leftoverImage = try? await downloadCapturedImage()
        }
        clearObjectAddedFlag()
        setSuppressPropReady(leftoverImage != nil)
    }

    /// 是否有待取照片。peekOnly 时不消费事件标志，供轮询使用。
    func isImageReady(peekOnly: Bool = true) async throws -> Bool {
        if peekObjectAddedFlag() {
            return true
        }
        let payload = try await client.sendOK(
            opcode: PTPOpcode.sonySDIOGetAllExtDevicePropInfo
        )
        let ready = try SonyPropInfoParser.isImageInMemory(payload)
        if isSuppressingPropReady() {
            if ready {
                // D215 仍高：可能是刚下完同一张，勿重复读 0xFFFFC001
                return false
            }
            setSuppressPropReady(false)
        }
        if ready && !peekOnly {
            clearObjectAddedFlag()
        }
        return ready
    }

    func downloadCapturedImage() async throws -> (info: PTPObjectInfo, data: Data) {
        // 未就绪时不要读 0xFFFFC001，可能让固件异常。
        let eventReady = consumeObjectAddedFlag()
        let propReady = try await readObjectInMemoryReady()
        guard eventReady || propReady else { throw PTPError.notReady }

        let infoData = try await client.sendOK(
            opcode: PTPOpcode.getObjectInfo,
            parameters: [SonyHandle.capturedImage]
        )
        let info = try PTPObjectInfoParser.parse(infoData)

        let objectData = try await client.sendOK(
            opcode: PTPOpcode.getObject,
            parameters: [SonyHandle.capturedImage]
        )
        let trimmed = ImagePayloadTrimmer.trimToImagePayload(objectData)
        clearObjectAddedFlag()
        // 取完后抑制 D215 重复触发，直到标志落下或新 ObjectAdded
        setSuppressPropReady(true)
        return (info, trimmed)
    }

    /// 应用内拍摄：半按 → 全按 → 松开全按 → 松开半按。失败由调用方决定是否忽略。
    func triggerShutter() async throws {
        try await controlDevice(SonyPropCode.shutterHalfPress, value: SonyControlValue.press)
        try await controlDevice(SonyPropCode.shutterFullPress, value: SonyControlValue.press)
        do {
            try await controlDevice(SonyPropCode.shutterFullPress, value: SonyControlValue.release)
        } catch {
            try? await controlDevice(SonyPropCode.shutterHalfPress, value: SonyControlValue.release)
            throw error
        }
        try await controlDevice(SonyPropCode.shutterHalfPress, value: SonyControlValue.release)
    }

    // MARK: - Handshake

    private func openSessionIfNeeded() async throws {
        do {
            let _ = try await client.sendOK(
                opcode: PTPOpcode.openSession,
                parameters: [1],
                alsoAccept: [PTPResponseCode.sessionAlreadyOpen]
            )
            onLog?("PTP 会话已就绪")
        } catch {
            onLog?("OpenSession 跳过：\(error.localizedDescription)")
        }
    }

    private func performSDIOHandshake() async throws {
        // 参考 libgphoto2：phase 1 → 2 → GetExtDeviceInfo → phase 3
        try await client.sendOK(
            opcode: PTPOpcode.sonySDIOConnect,
            parameters: [1, 0, 0]
        )
        try await client.sendOK(
            opcode: PTPOpcode.sonySDIOConnect,
            parameters: [2, 0, 0]
        )

        let info = try await client.sendOK(
            opcode: PTPOpcode.sonySDIOGetExtDeviceInfo,
            parameters: [0x12C, 1]
        )
        if info.count >= 2 {
            protocolVersion = info.readLE(UInt16.self, at: 0)
        } else {
            protocolVersion = 0
        }
        // 0x12C = 新协议；A6000 为旧协议 0x0C8 (200)
        isOldProtocol = protocolVersion != 0x12C
        onLog?(String(format: "相机协议版本 0x%04X（%@）", protocolVersion, isOldProtocol ? "旧协议" : "新协议"))

        try await client.sendOK(
            opcode: PTPOpcode.sonySDIOConnect,
            parameters: [3, 0, 0]
        )
    }

    private func setApplicationPriorityIfPossible() async throws {
        do {
            let _ = try await client.sendOK(
                opcode: PTPOpcode.sonySDIOSetExtDevicePropValue,
                parameters: [UInt32(SonyPropCode.priorityMode)],
                outData: PTPCommandBuilder.uint8Data(1)
            )
            onLog?("已请求应用优先控制")
        } catch {
            onLog?("设置优先模式失败（可忽略）：\(error.localizedDescription)")
        }
    }

    private func controlDevice(_ code: UInt16, value: UInt16) async throws {
        let _ = try await client.sendOK(
            opcode: PTPOpcode.sonySDIOControlDevice,
            parameters: [UInt32(code)],
            outData: PTPCommandBuilder.uint16Data(value)
        )
    }

    private func readObjectInMemoryReady() async throws -> Bool {
        let payload = try await client.sendOK(
            opcode: PTPOpcode.sonySDIOGetAllExtDevicePropInfo
        )
        return try SonyPropInfoParser.isImageInMemory(payload)
    }

    // MARK: - Events

    private func handlePTPEvent(_ eventData: Data) {
        guard let parsed = PTPResponseParser.parseEvent(eventData) else { return }
        if parsed.code == SonyEventCode.objectAdded {
            flagLock.lock()
            objectAddedFlag = true
            // 新照片到来，允许再次下载
            suppressPropReadyUntilClear = false
            flagLock.unlock()
        }
    }

    private func isSuppressingPropReady() -> Bool {
        flagLock.lock()
        defer { flagLock.unlock() }
        return suppressPropReadyUntilClear
    }

    private func setSuppressPropReady(_ value: Bool) {
        flagLock.lock()
        suppressPropReadyUntilClear = value
        flagLock.unlock()
    }

    private func peekObjectAddedFlag() -> Bool {
        flagLock.lock()
        defer { flagLock.unlock() }
        return objectAddedFlag
    }

    private func consumeObjectAddedFlag() -> Bool {
        flagLock.lock()
        defer { flagLock.unlock() }
        let value = objectAddedFlag
        objectAddedFlag = false
        return value
    }

    private func clearObjectAddedFlag() {
        flagLock.lock()
        objectAddedFlag = false
        flagLock.unlock()
    }
}
