import SwiftUI
import UIKit

/// One button in 35 places with four sizes of popover, then one left to the system's own choice
/// (a sheet, on a phone). The words and sizes are the record's: changing them means recording again.
struct PopoversView: View {
    @StateObject private var spot = Spot()

    var body: some View {
        OnAPhone { [spot] in SpotView(spot: spot) }
            .task {
                try? await Task.sleep(for: .seconds(1.5))
                UIView.setAnimationsEnabled(false)
                await run()
            }
    }

    private struct Case { let at: CGPoint, size: CGSize, staysAPopover: Bool }

    private var cases: [Case] {
        let sizes = [CGSize(width: 300, height: 220), CGSize(width: 200, height: 120), CGSize(width: 260, height: 420), CGSize(width: 380, height: 200)]
        let all = sizes.flatMap { size in
            [70.0, 160, 300, 430, 560, 700, 800].flatMap { y in [6.0, 60, 171, 280, 336].map { Case(at: CGPoint(x: $0, y: y), size: size, staysAPopover: true) } }
        } + [Case(at: CGPoint(x: 171, y: 300), size: sizes[0], staysAPopover: false)]
        // `-part 1/4`: a quarter of them, so four copies of the app finish in the time of one.
        let part = setting("part", "0/1").split(separator: "/").compactMap { Int($0) }
        return all.enumerated().filter { $0.offset % part[1] == part[0] }.map(\.element)
    }

    private func run() async {
        guard let phone else { return say("no phone") }
        say("BEGIN \(phone.bounds.size) safe \(phone.safeAreaInsets)")
        for item in cases {
            (spot.at, spot.size, spot.staysAPopover) = (item.at, item.size, item.staysAPopover)
            try? await Task.sleep(for: .milliseconds(50))
            spot.isOpen = true
            try? await Task.sleep(for: .milliseconds(160))
            var top = phone.rootViewController
            while let next = top?.presentedViewController { top = next }
            if let view = top?.view {
                let frame = view.convert(view.bounds, to: phone), popover = top?.popoverPresentationController
                say("\(Int(item.at.x)) \(Int(item.at.y)) 60 30 \(Int(item.size.width)) \(Int(item.size.height)) \(item.staysAPopover ? 1 : 0) popover dir \(popover?.arrowDirection.rawValue ?? 0) content \(frame.minX) \(frame.minY) \(frame.width) \(frame.height)")
            }
            spot.isOpen = false
            try? await Task.sleep(for: .milliseconds(120))
        }
        say("END")
    }
}

private final class Spot: ObservableObject {
    @Published var at = CGPoint(x: 100, y: 200)
    @Published var size = CGSize(width: 300, height: 220)
    @Published var staysAPopover = true
    @Published var isOpen = false
}

private struct SpotView: View {
    @ObservedObject var spot: Spot

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(white: 0.94)
            Text("30 min").frame(width: 60, height: 30).background(Color.blue.opacity(0.2))
                .popover(isPresented: $spot.isOpen) {
                    if spot.staysAPopover { panel.presentationCompactAdaptation(.popover) } else { panel }
                }
                .offset(x: spot.at.x, y: spot.at.y)
        }
        .ignoresSafeArea()
    }

    private var panel: some View {
        VStack { Text("Break length"); Text("15 minutes") }.frame(width: spot.size.width, height: spot.size.height)
    }
}

/// What `RipulPhone` needs to know about an iPhone, read from the iPhone itself.
struct ModelView: View {
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            ForEach(0..<5) { index in Tab("Tab \(index)", systemImage: "circle", value: index) { Color.clear } }
        }
        .task {
            for turned in [false, true] {
                if turned { phone?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) }
                try? await Task.sleep(for: .seconds(2))
                guard let phone else { return }
                var bar = CGRect.null
                func look(_ view: UIView) {
                    let kind = String(describing: type(of: view))
                    if kind.contains("Platter"), kind.contains("TabBar") { bar = view.convert(view.bounds, to: phone) }
                    view.subviews.forEach(look)
                }
                look(phone)
                let corner = phone.screen.value(forKey: "_displayCornerRadius") ?? "-"
                say("MODEL \(turned ? "turned" : "upright") \(phone.bounds.size) safe \(phone.safeAreaInsets) corner \(corner) width \(phone.traitCollection.horizontalSizeClass.rawValue) height \(phone.traitCollection.verticalSizeClass.rawValue) bar \(bar)")
            }
            say("END")
        }
    }
}
