@testable import CmsAppViewHost
@testable import RipulAgentCore
@testable import RipulCmsUI
import SwiftUI
import XCTest

/// What a notification of the site's own server does in its app (Diary.json's `notifications`), inside that app: where the
/// phone is goes to the server, and a press opens its page and runs its action there. iOS's part, showing it and saying
/// which button was pressed, is tried with `xcrun simctl push` (cmsNotifications.md).
@MainActor
final class NotificationTests: XCTestCase {
    private var window: UIWindow!

    override func setUp() async throws {
        CmsNotifications.signedOut()
        DiaryServer.forget()
        CmsNotifications.start()
        window = UIWindow(windowScene: try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
    }

    override func tearDown() async throws {
        window.isHidden = true
        window = nil
    }

    private func open() {
        window.rootViewController = UIHostingController(rootView: CalendarFixture())
        window.makeKeyAndVisible()
    }
    private func told(_ what: String, within seconds: Double = 12, line: UInt = #line) async {
        let end = Date().addingTimeInterval(seconds)
        while !DiaryServer.told.contains(what), Date() < end { try? await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertTrue(DiaryServer.told.contains(what), "\(DiaryServer.told)", line: line)
    }
    private func press(_ button: String?, at: Date = Date()) {
        CmsNotifications.pressed.send(.init(values: ["about": .string("tour_soon"), "details.tour_id": .number(12)], category: "tour_soon", button: button, at: at))
    }
    private var tab: Int? {
        func bar(_ controller: UIViewController) -> UITabBarController? { controller as? UITabBarController ?? controller.children.lazy.compactMap(bar).first }
        return window.rootViewController.flatMap(bar)?.selectedIndex
    }

    func testTheServerIsToldOfAPhoneOnceForEachPerson() async {
        CmsNotifications.token(Data([0xa1, 0xb2]))
        open()
        await told("save_phone address=a1b2")
        CmsNotifications.token(Data([0xa1, 0xb2]))
        CmsNotifications.changed.send()
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        XCTAssertEqual(DiaryServer.told, ["save_phone address=a1b2"])
        CmsNotifications.token(Data([0xc3]))
        await told("save_phone address=c3")
    }

    /// Pressed before there is a site: it starts the app. `guide` is what the notification doesn't carry.
    func testAButtonWaitsForItsSiteAndRunsWhatItSaysThere() async {
        press("Check in")
        open()
        await told("check_in guide=7 tour=12")
        XCTAssertEqual(tab, 1, "its page is open")
        XCTAssertNil(CmsNotifications.pressed.value, "once")
    }

    func testATapOnlyOpensItsPageAndAnOldOneNothing() async {
        CmsNotifications.token(Data([0xd4]))
        open()
        await told("save_phone address=d4")
        press(nil, at: Date().addingTimeInterval(-700))
        try? await Task.sleep(nanoseconds: 800_000_000)
        XCTAssertEqual(tab, 0)
        press(nil)
        let end = Date().addingTimeInterval(5)
        while tab != 1, Date() < end { try? await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertEqual(tab, 1)
        XCTAssertFalse(DiaryServer.told.contains { $0.hasPrefix("check_in") }, "a tap runs nothing")
    }
}
