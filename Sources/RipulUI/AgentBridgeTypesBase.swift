import Foundation
#if canImport(UIKit)
import UIKit
#endif

public struct ConsoleLogEntry: Identifiable, Codable {
    public let id: UUID
    public let timestamp: Date
    public let level: String   // "LOG", "WARN", "ERROR"
    public let message: String
    public let stack: String?

    public init(timestamp: Date, level: String, message: String, stack: String? = nil) {
        self.id = UUID()
        self.timestamp = timestamp
        self.level = level
        self.message = message
        self.stack = stack
    }
}
