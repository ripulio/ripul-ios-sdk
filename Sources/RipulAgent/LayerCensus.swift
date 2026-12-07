#if canImport(UIKit)
import UIKit

/// What on screen makes the render server draw offscreen, counted from the key window's layers
/// (20 November 2026). A chat scroll on the Test iPhone 12 took about 19 fragment encoders and
/// 8.6 ms of render-server GPU a frame with every glass switch off, so the passes come from
/// elsewhere: this names the layers that usually force one (a shadow with no path, a mask,
/// filters, a backdrop, group opacity, rasterizing) and the classes that carry them, and where
/// each backdrop is on screen (a backdrop is captured and blurred over all of its frame).
/// `ripul://perf?layers=1` journals one `[LAYERS]` line. Debug builds only.
public enum LayerCensus {
    @MainActor
    public static func journal() {
        #if DEBUG
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows)
            .first(where: \.isKeyWindow) else { return }
        var total = 0, visible = 0
        var counts: [String: Int] = [:]
        var classes: [String: [String: Int]] = [:]
        var backdrops: [String] = []
        let screen = window.bounds
        func note(_ kind: String, _ layer: CALayer) {
            counts[kind, default: 0] += 1
            classes[kind, default: [:]][String(describing: type(of: layer)), default: 0] += 1
        }
        func walk(_ layer: CALayer, _ opacity: Float) {
            total += 1
            if layer.isHidden || layer.opacity == 0 { return }
            let frame = layer.convert(layer.bounds, to: window.layer)
            guard frame.intersects(screen) else { return }
            visible += 1
            if layer.shadowOpacity > 0 && layer.shadowPath == nil { note("shadowNoPath", layer) }
            if layer.mask != nil { note("mask", layer) }
            if layer.masksToBounds && layer.cornerRadius > 0 && !(layer.sublayers ?? []).isEmpty { note("roundClip", layer) }
            if !(layer.filters ?? []).isEmpty { note("filters", layer) }
            if !(layer.backgroundFilters ?? []).isEmpty { note("backgroundFilters", layer) }
            if layer.compositingFilter != nil { note("compositingFilter", layer) }
            if String(describing: type(of: layer)).contains("Backdrop") {
                note("backdrop", layer)
                backdrops.append("\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))")
            }
            if layer.opacity < 1 && layer.allowsGroupOpacity && !(layer.sublayers ?? []).isEmpty { note("groupOpacity", layer) }
            if layer.shouldRasterize { note("rasterize", layer) }
            for sub in layer.sublayers ?? [] { walk(sub, opacity * layer.opacity) }
        }
        walk(window.layer, 1)
        let parts = counts.sorted { $0.value > $1.value }.map { kind, n in
            let top = (classes[kind] ?? [:]).sorted { $0.value > $1.value }.prefix(3)
                .map { "\($0.key)×\($0.value)" }.joined(separator: ",")
            return "\(kind)=\(n)(\(top))"
        }
        PerfJournal.append("[LAYERS] layers=\(total) onScreen=\(visible) " + parts.joined(separator: " ")
            + " | backdrops (x,y wxh in points): " + backdrops.joined(separator: "; "))
        #endif
    }
}
#endif
