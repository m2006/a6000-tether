import Foundation
import ImageCaptureCore

/// 串行化所有 PTP 事务，避免并发请求把相机打乱。
actor PTPClient {
    private let device: ICCameraDevice
    private var nextTransactionID: UInt32 = 1

    init(device: ICCameraDevice) {
        self.device = device
    }

    @discardableResult
    func send(opcode: UInt16, parameters: [UInt32] = [], outData: Data? = nil) async throws -> (response: Data, data: Data) {
        let transactionID = nextTransactionID
        nextTransactionID &+= 1
        if nextTransactionID == 0 { nextTransactionID = 1 }

        let command = PTPCommandBuilder.command(
            opcode: opcode,
            parameters: parameters,
            transactionID: transactionID
        )

        let first: Data
        let second: Data
        do {
            // ImageCaptureCore 的 completion 形参名是 responseData、ptpResponseData，
            // 但索尼 0x9201 的数据阶段是 8 个 0。若把第一个缓冲当成响应，
            // 偏移 6 读出来就是 0x0000。按 Type-3 响应容器来认，不按参数顺序。
            (first, second) = try await device.requestSendPTPCommand(command, outData: outData)
        } catch {
            throw error
        }
        return PTPResponseParser.splitCompletion(first: first, second: second)
    }

    func sendOK(opcode: UInt16, parameters: [UInt32] = [], outData: Data? = nil, alsoAccept: [UInt16] = []) async throws -> Data {
        let (response, data) = try await send(opcode: opcode, parameters: parameters, outData: outData)
        do {
            try PTPResponseParser.ensureOK(response, alsoAccept: alsoAccept)
        } catch let PTPError.badResponse(code, _) {
            let detail = "响应 " + PTPResponseParser.hexPrefix(response) + "；数据 " + PTPResponseParser.hexPrefix(data)
            throw PTPError.badResponse(code: code, detail: detail)
        }
        return data
    }
}
