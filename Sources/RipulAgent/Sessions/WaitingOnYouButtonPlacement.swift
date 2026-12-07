import Foundation

/// Store a fraction of the container bounds, not screen pixels, so a moved
/// question button stays at its chosen relative position after rotation or a
/// window resize, with no artificial margins or obstacle avoidance blocking
/// where the user drags it.
enum WaitingOnYouButtonPlacement {
    static let size: CGFloat = 64

    private static func origins(in bounds: CGRect) -> CGRect {
        CGRect(x: bounds.minX, y: bounds.minY,
               width: max(0, bounds.width - size),
               height: max(0, bounds.height - size))
    }

    static func frame(position: CGPoint?, in bounds: CGRect, defaultSafe: CGRect? = nil) -> CGRect {
        let room = origins(in: bounds)
        let safe = defaultSafe ?? bounds
        let origin = position.map {
            CGPoint(x: room.minX + min(max($0.x, 0), 1) * room.width,
                    y: room.minY + min(max($0.y, 0), 1) * room.height)
        } ?? CGPoint(x: safe.maxX - 12 - size, y: safe.maxY - 96 - size)
        return frame(origin: origin, in: bounds)
    }

    static func frame(origin: CGPoint, in bounds: CGRect) -> CGRect {
        guard bounds.width >= size, bounds.height >= size else { return .null }
        let room = origins(in: bounds)
        let desired = CGPoint(x: min(max(origin.x, room.minX), room.maxX),
                              y: min(max(origin.y, room.minY), room.maxY))
        return CGRect(origin: desired, size: CGSize(width: size, height: size))
    }

    static func position(of frame: CGRect, in bounds: CGRect) -> CGPoint {
        let room = origins(in: bounds)
        return CGPoint(x: room.width > 0 ? min(max((frame.minX - room.minX) / room.width, 0), 1) : 0,
                       y: room.height > 0 ? min(max((frame.minY - room.minY) / room.height, 0), 1) : 0)
    }
}
