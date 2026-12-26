import SwiftUI
import XCTest
@testable import RipulAgentCore
@testable import RipulUI

/// Two changes in one frame, as Ripul's left-hand menu has them at every launch: the account turns out to be an
/// admin, and the rows an admin has come with it (B170).
///
/// Where the frames are a Mac's, SwiftUI keeps both changes however they are made, so what it drops on an iPhone
/// is handed to the memory here as it arrives there: looked at, and its `onChange` never run.
@MainActor
final class SettledChangeTests: XCTestCase {
    private struct Menu: Equatable {
        var role = "member"
        var rows = 15
    }

    /// The main queue's next turn, and what was put on it before.
    private func nextTurn() {
        let turned = expectation(description: "a turn")
        DispatchQueue.main.async { turned.fulfill() }
        wait(for: [turned], timeout: 2)
    }

    func testAChangeSwiftUIDroppedIsTakenOnTheNextTurn() {
        let memory = SettledChangeMemory<Menu>()
        var taken: [Int] = [], byTheFirst = 0
        memory.look(at: Menu()) { _ in byTheFirst += 1 }
        nextTurn()
        XCTAssertEqual(byTheFirst, 0, "where it starts from is no change")

        memory.look(at: Menu(role: "admin", rows: 15)) { taken.append($0.rows) }
        memory.give(Menu(role: "admin", rows: 15))
        memory.look(at: Menu(role: "admin", rows: 19)) { taken.append($0.rows) }
        XCTAssertEqual(taken, [15], "the first at once, in its own transaction")
        nextTurn()
        XCTAssertEqual(taken, [15, 19])

        memory.look(at: Menu(role: "admin", rows: 19)) { taken.append($0.rows) }
        nextTurn()
        XCTAssertEqual(taken, [15, 19], "once")
        XCTAssertEqual(byTheFirst, 0, "the action is the last look's, with what that holds")
    }

    /// A frame can take more than one turn, and the drop come in a later one.
    func testAChangeDroppedATurnLaterIsTakenToo() {
        let memory = SettledChangeMemory<Int>()
        var taken: [Int] = []
        memory.look(at: 1) { taken.append($0) }
        memory.look(at: 2) { taken.append($0) }
        memory.give(2)
        nextTurn()
        memory.look(at: 3) { taken.append($0) }
        nextTurn()
        XCTAssertEqual(taken, [2, 3])
    }

    func testAValueThatWentBackIsTakenBack() {
        let memory = SettledChangeMemory<Int>()
        var taken: [Int] = []
        memory.look(at: 1) { taken.append($0) }
        memory.look(at: 2) { taken.append($0) }
        memory.give(2)
        memory.look(at: 1) { taken.append($0) }
        nextTurn()
        XCTAssertEqual(taken, [2, 1])
    }

    // MARK: In a view

    private final class Account: ObservableObject {
        @Published var menu = Menu()
    }

    private final class Taken { var menus: [Menu] = [] }

    private struct Screen: View {
        @ObservedObject var account: Account
        let taken: Taken

        var body: some View {
            Color.clear
                .frame(width: 40, height: 40)
                .onSettledChange(of: account.menu) { taken.menus.append($0) }
                .onChange(of: account.menu.role) { _, _ in account.menu.rows = 19 }
        }
    }

    private func menusTaken(_ change: (Account) -> Void) -> [Menu] {
        let account = Account(), taken = Taken()
        let screen = Screen(account: account, taken: taken)
        #if os(macOS)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 40, height: 40), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: screen)
        window.orderFrontRegardless()
        defer { window.close() }
        #else
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 40, height: 40))
        window.rootViewController = UIHostingController(rootView: screen)
        window.isHidden = false
        defer { window.isHidden = true }
        #endif
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        change(account)
        RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        return taken.menus
    }

    func testAViewEndsOnTheLastValueAndTakesEachOnce() {
        XCTAssertEqual(menusTaken { $0.menu.role = "admin" }, [Menu(role: "admin", rows: 15), Menu(role: "admin", rows: 19)])
        XCTAssertEqual(menusTaken { $0.menu.rows = 16 }, [Menu(role: "member", rows: 16)])
        XCTAssertEqual(menusTaken { $0.menu = Menu() }, [])
    }
}
