import SwiftUI

/// How a password typed on a card here is sealed to the Mac that asked, before this app's page, or anything after it, sees it.
/// The app says how (`seal`); one that doesn't sends what was typed, as before.
@MainActor
public enum SecretSealing {
    /// The question a password answers, as far as the card knows it.
    public struct Place: Equatable, Sendable {
        public var chatId: String, questionId: String, machineId: String?
        public init(chatId: String, questionId: String = "", machineId: String? = nil) {
            (self.chatId, self.questionId, self.machineId) = (chatId, questionId, machineId)
        }
    }
    /// What may leave this device in place of what was typed. It throws rather than send a password to a Mac that it should have
    /// been able to seal it to.
    public static var seal: ((_ typed: String, _ place: Place) async throws -> String)?
    /// What happens to a password typed here, for the person to read first.
    public static var note: ((_ place: Place) -> String?)?

    static func sealed(_ typed: String, for place: Place) async throws -> String {
        guard let seal else { return typed }
        return try await seal(typed, place)
    }
}

/// Under a password box: who will be able to read it.
public struct SecretSealingNote: View {
    private let place: SecretSealing.Place
    public init(_ place: SecretSealing.Place) { self.place = place }
    public var body: some View {
        if let note = SecretSealing.note?(place) {
            Text(note).font(.ripul(.caption)).foregroundStyle(.ripul(.textSecondary)).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("SecretSealing.note")
        }
    }
}
