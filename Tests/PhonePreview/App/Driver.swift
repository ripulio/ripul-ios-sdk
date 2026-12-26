#if targetEnvironment(macCatalyst)
import SwiftUI
import UIKit
@testable import RipulAgentCore
@testable import RipulCmsScreens
@testable import RipulCmsUI
@testable import RipulUI
@testable import RipulSites

/// The preview as the Mac app shows it, on a site anyone can open, with a stand-in for the list beside it.
struct SiteView: View {
    var body: some View {
        HStack(spacing: 0) {
            Color(white: 0.9).overlay(Text("Sites")).frame(width: 260)
            Divider()
            CmsPhonePreview(CmsPreviewTarget(cmsId: setting("cms"), siteName: "Site", pageSlug: setting("page"), visitorKey: setting("key").isEmpty ? nil : setting("key")),
                            clientConfig: CmsClientConfig(getToken: { nil }, origin: setting("origin"), visitorSendsSiteKey: true))
        }
        .frame(width: 1180, height: 900)
        .task { await Driver().run(setting("do")) }
    }
}

/// Acts as a finger would and says what it finds: `-do "wait 5; tap 200 300; type Hello; shot form"`.
///
///     wait <seconds>        tap <x> <y>          drag <x> <y> <x> <y>    in the phone
///     press <x> <y>         in the app around it                     corner <dx> <dy>   drag the phone's corner
///     type <words>          into the field that has the cursor
///     say                   the phone's size, its tab bar and whatever is open over its page
///     shot <name>           the phone's screen, into the folder given by `-out`
@MainActor struct Driver {
    func run(_ steps: String) async {
        for step in steps.split(separator: ";").map({ $0.split(separator: " ").map(String.init) }) where !step.isEmpty {
            let numbers = step.dropFirst().compactMap(Double.init), words = step.dropFirst().joined(separator: " ")
            do {
                switch step[0] {
                case "wait": try await Task.sleep(for: .seconds(numbers[0]))
                case "tap": try await TouchSynthesizer.tap(at: CGPoint(x: numbers[0], y: numbers[1]), in: try window(phone))
                case "drag": try await TouchSynthesizer.drag(from: CGPoint(x: numbers[0], y: numbers[1]), to: CGPoint(x: numbers[2], y: numbers[3]), in: try window(phone), duration: 0.4)
                case "corner":
                    let grip = try window(phone).frame
                    let from = CGPoint(x: grip.maxX + 16, y: grip.maxY + 16)
                    try await TouchSynthesizer.drag(from: from, to: CGPoint(x: from.x + numbers[0], y: from.y + numbers[1]), in: try window(app), duration: 0.6)
                case "press": try await TouchSynthesizer.tap(at: CGPoint(x: numbers[0], y: numbers[1]), in: try window(app))
                case "type":
                    let field = responder(phone)
                    say("typing into \(field.map { "\(type(of: $0))" } ?? "nothing"); the phone has the keyboard: \(phone?.isKeyWindow == true)")
                    (field as? UIKeyInput)?.insertText(words)
                case "say": say(state())
                case "shot": shot(words)
                default: say("unknown \(step)")
                }
            } catch { say("could not \(step.joined(separator: " ")): \(error)") }
            if step[0] != "wait", step[0] != "say" { try? await Task.sleep(for: .seconds(1)) }
        }
        say("END")
    }

    private struct Missing: Error { let what: String }

    private func window(_ window: UIWindow?) throws -> UIWindow {
        guard let window else { throw Missing(what: "window") }
        return window
    }

    private var app: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first { !($0 is RipulPhoneWindow) && $0.bounds.width > 600 }
    }

    private func responder(_ view: UIView?) -> UIView? {
        guard let view else { return nil }
        return view.isFirstResponder ? view : view.subviews.lazy.compactMap(responder).first
    }

    private func state() -> String {
        guard let phone else { return "no phone" }
        var lines = ["phone \(phone.bounds.size) drawn at \(phone.transform.a) safe \(phone.safeAreaInsets) missing \(RipulPhoneSystemParts.missing)"]
        func look(_ view: UIView) {
            if String(describing: type(of: view)).contains("TabBarPlatter") { lines.append("  tab bar \(view.convert(view.bounds, to: phone))") }
            view.subviews.forEach(look)
        }
        look(phone)
        var top = phone.rootViewController
        while let next = top?.presentedViewController {
            top = next
            lines.append("  open: \(type(of: next)) \(next.view.convert(next.view.bounds, to: phone)) in the phone \(next.view.window === phone)")
        }
        return lines.joined(separator: "\n")
    }

    private func shot(_ name: String) {
        guard let phone else { return }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let data = UIGraphicsImageRenderer(bounds: phone.bounds, format: format).pngData { _ in phone.drawHierarchy(in: phone.bounds, afterScreenUpdates: true) }
        try? data.write(to: URL(fileURLWithPath: setting("out", NSTemporaryDirectory())).appendingPathComponent("\(name).png"))
    }
}
#else
import SwiftUI

struct SiteView: View { var body: some View { Text("On the Mac only") } }
#endif
