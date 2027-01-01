import Foundation

/// Presentation data only. Tool values, permissions and answer delivery stay with the web owner.
struct NativeInteractionSnapshot: Decodable {
  struct Option: Decodable { let index: Int; let label: String; let description: String }
  struct Tab: Decodable { let title: String; let content: String }
  struct Row: Decodable { let cells: [String]; let optionIndex: Int; let link: String }
  /// The agent marked the question as a decision (D10 in Projects): its level, its name, and its title in the log.
  struct Decision: Decodable { let level: String; let title: String; let levelName: String? }
  struct DateInput: Decodable {
    let includeTime: Bool?
    let minDate: String?
    let maxDate: String?
    let defaultDate: String?
  }
  let question: String
  let severity: String
  let options: [Option]
  let multiSelect: Bool
  let expectsResponse: Bool
  let selectedIndices: [Int]
  let dateInput: DateInput?
  let passwordInput: Bool?
  /// The chat and question a password is for, so that it can be sealed to the Mac that asked. Absent from an older web build.
  let chatId: String?
  let questionId: String?
  let selectedDate: String
  let text: String
  let editSequence: Int
  let disabled: Bool
  let completed: Bool
  let busy: Bool
  let error: String
  let answer: String
  let tabs: [Tab]
  let headers: [String]
  let rows: [Row]
  /// A picked choice is sent with OK (Peter, 24 November 2026: two steps). Absent from an older web build: one tap.
  let confirmAnswer: Bool?
  /// True when the card can jump into a sidebar discussion thread.
  let canDiscuss: Bool?
  /// Number of sidebar thread messages recorded for this card, when non-zero.
  let discussionMessageCount: Int?
  let decision: Decision?
  /// Display names of the people this question card is addressed to.
  let recipients: [String]?
  /// Display name of the person who answered this question card.
  let answeredBy: String?
  /// True for an owner-only or named-person permission request card.
  let isPermission: Bool?

  static func decode(_ value: [String: Any]) throws -> Self {
    let snapshot = try JSONDecoder().decode(Self.self, from: JSONSerialization.data(withJSONObject: value))
    guard snapshot.editSequence >= 0,
      snapshot.options.enumerated().allSatisfy({ $0.offset == $0.element.index }),
      snapshot.selectedIndices.allSatisfy({ snapshot.options.indices.contains($0) }),
      Set(snapshot.selectedIndices).count == snapshot.selectedIndices.count,
      snapshot.rows.allSatisfy({ $0.cells.count == snapshot.headers.count &&
        ($0.optionIndex == -1 || snapshot.options.indices.contains($0.optionIndex)) })
    else { throw CocoaError(.coderInvalidValue) }
    return snapshot
  }

  /// Match HTML date/datetime-local values without UTC day shifts.
  static func date(_ value: String, includeTime: Bool) -> Date? {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.dateFormat = includeTime ? "yyyy-MM-dd'T'HH:mm" : "yyyy-MM-dd"
    formatter.isLenient = false
    guard let date = formatter.date(from: value), formatter.string(from: date) == value else { return nil }
    return date
  }
  static func dateString(_ value: Date, includeTime: Bool) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.dateFormat = includeTime ? "yyyy-MM-dd'T'HH:mm" : "yyyy-MM-dd"
    return formatter.string(from: value)
  }
  var dateRange: ClosedRange<Date> {
    func bound(_ value: String?, end: Bool) -> Date? {
      guard let value else { return nil }
      if let date = Self.date(value, includeTime: true) { return date }
      guard let date = Self.date(value, includeTime: false) else { return nil }
      if end && dateInput?.includeTime == true {
        return Calendar(identifier: .gregorian).date(byAdding: .day, value: 1, to: date)?.addingTimeInterval(-60)
      }
      return date
    }
    let lower = bound(dateInput?.minDate, end: false) ?? .distantPast
    let upper = bound(dateInput?.maxDate, end: true) ?? .distantFuture
    return lower...max(lower, upper)
  }
}
