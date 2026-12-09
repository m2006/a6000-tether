import Foundation
import UIKit

struct CapturedPhoto: Identifiable, Hashable {
    let id: UUID
    let fileURL: URL
    let fileName: String
    let createdAt: Date
    let byteCount: Int

    init(fileURL: URL, fileName: String, createdAt: Date = Date(), byteCount: Int) {
        self.id = UUID()
        self.fileURL = fileURL
        self.fileName = fileName
        self.createdAt = createdAt
        self.byteCount = byteCount
    }

    func loadImage() -> UIImage? {
        UIImage(contentsOfFile: fileURL.path)
    }
}

enum ConnectionState: Equatable {
    case disconnected
    case browsing
    case handshaking(cameraName: String)
    case connected(cameraName: String)
    case failed(reason: String)

    var statusText: String {
        switch self {
        case .disconnected:
            return "未连接"
        case .browsing:
            return "正在寻找相机…"
        case .handshaking(let name):
            return "正在握手：\(name)"
        case .connected(let name):
            return "已连接：\(name)"
        case .failed(let reason):
            return "失败：\(reason)"
        }
    }

    var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}
