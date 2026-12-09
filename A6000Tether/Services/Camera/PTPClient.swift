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

        let (response, data): (Data, Data)
        do {
            (response, data) = try await device.requestSendPTPCommand(command, outData: outData)
        } catch {
            throw error
        }
        return (response, data)
    }

    func sendOK(opcode: UInt16, parameters: [UInt32] = [], outData: Data? = nil, alsoAccept: [UInt16] = []) async throws -> Data {
        let (response, data) = try await send(opcode: opcode, parameters: parameters, outData: outData)
        try PTPResponseParser.ensureOK(response, alsoAccept: alsoAccept)
        return data
    }
}
