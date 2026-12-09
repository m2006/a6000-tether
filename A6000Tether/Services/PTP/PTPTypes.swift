import Foundation

enum PTPContainerType: UInt16 {
    case command = 1
    case data = 2
    case response = 3
    case event = 4
}

enum PTPOpcode {
    static let getDeviceInfo: UInt16 = 0x1001
    static let openSession: UInt16 = 0x1002
    static let closeSession: UInt16 = 0x1003
    static let getObjectInfo: UInt16 = 0x1008
    static let getObject: UInt16 = 0x1009

    static let sonySDIOConnect: UInt16 = 0x9201
    static let sonySDIOGetExtDeviceInfo: UInt16 = 0x9202
    static let sonySDIOSetExtDevicePropValue: UInt16 = 0x9205
    static let sonySDIOControlDevice: UInt16 = 0x9207
    static let sonySDIOGetAllExtDevicePropInfo: UInt16 = 0x9209
}

enum PTPResponseCode {
    static let ok: UInt16 = 0x2001
    static let sessionAlreadyOpen: UInt16 = 0x201E
}

enum SonyEventCode {
    static let objectAdded: UInt16 = 0xC201
    static let propertyChanged: UInt16 = 0xC203
}

enum SonyPropCode {
    static let objectInMemory: UInt16 = 0xD215
    static let priorityMode: UInt16 = 0xD25A
    static let shutterHalfPress: UInt16 = 0xD2C1
    static let shutterFullPress: UInt16 = 0xD2C2
}

enum SonyHandle {
    /// 电脑遥控模式下，新拍照片的虚拟对象句柄。
    static let capturedImage: UInt32 = 0xFFFF_C001
}

enum SonyControlValue {
    static let press: UInt16 = 2
    static let release: UInt16 = 1
}

enum PTPDataType: UInt16 {
    case int8 = 0x0001
    case uint8 = 0x0002
    case int16 = 0x0003
    case uint16 = 0x0004
    case int32 = 0x0005
    case uint32 = 0x0006
    case int64 = 0x0007
    case uint64 = 0x0008
    case int128 = 0x0009
    case uint128 = 0x000A
    case aint8 = 0x4001
    case auint8 = 0x4002
    case aint16 = 0x4003
    case auint16 = 0x4004
    case aint32 = 0x4005
    case auint32 = 0x4006
    case aint64 = 0x4007
    case auint64 = 0x4008
    case unicodeString = 0xFFFF
}

struct PTPObjectInfo {
    var storageID: UInt32 = 0
    var objectFormat: UInt16 = 0
    var protectionStatus: UInt16 = 0
    var objectCompressedSize: UInt32 = 0
    var thumbFormat: UInt16 = 0
    var thumbCompressedSize: UInt32 = 0
    var thumbPixWidth: UInt32 = 0
    var thumbPixHeight: UInt32 = 0
    var imagePixWidth: UInt32 = 0
    var imagePixHeight: UInt32 = 0
    var imageBitDepth: UInt32 = 0
    var parentObject: UInt32 = 0
    var associationType: UInt16 = 0
    var associationDesc: UInt32 = 0
    var sequenceNumber: UInt32 = 0
    var filename: String = ""
}

enum PTPError: LocalizedError {
    case badResponse(code: UInt16, detail: String)
    case truncated(message: String)
    case notReady
    case deviceMissing
    case handshakeFailed(String)
    case captureFailed(String)

    var errorDescription: String? {
        switch self {
        case .badResponse(let code, let detail):
            return String(format: "PTP 响应错误 0x%04X（%@）", code, detail)
        case .truncated(let message):
            return "数据不完整：\(message)"
        case .notReady:
            return "照片尚未就绪"
        case .deviceMissing:
            return "相机已断开"
        case .handshakeFailed(let message):
            return "握手失败：\(message)"
        case .captureFailed(let message):
            return "拍摄失败：\(message)"
        }
    }
}
