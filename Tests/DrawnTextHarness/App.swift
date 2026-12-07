import SwiftUI

/// The host the drawn-text tests run in, on Mac Catalyst: UIKit, Core Text and MarkdownUI on this
/// Mac, with no simulator to borrow.
@main
struct DrawnTextHost: App {
    var body: some Scene {
        WindowGroup { Text("Drawn text checks") }
    }
}
