import SwiftUI

public extension Color {
    init(hex: String) {
        var rgb: UInt64 = 0
        var started = false
        for byte in hex.utf8 {
            if !started && (byte == 0x23 || byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D) {
                continue
            }
            let digit: UInt64
            switch byte {
            case 0x30...0x39: digit = UInt64(byte - 0x30)
            case 0x41...0x46: digit = UInt64(byte - 0x41 + 10)
            case 0x61...0x66: digit = UInt64(byte - 0x61 + 10)
            default:
                self.init(
                    red: Double((rgb >> 16) & 0xFF) / 255,
                    green: Double((rgb >> 8) & 0xFF) / 255,
                    blue: Double(rgb & 0xFF) / 255
                )
                return
            }
            started = true
            rgb = (rgb << 4) | digit
        }
        self.init(
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
    }
}
