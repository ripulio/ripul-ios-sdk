import SwiftUI

/// Automatic notices have their own identity; they are neither people nor agents.
public enum NativeChatNoticeSender: String, Equatable {
    case answer
    case trainyard

    var label: String { self == .answer ? "Answer" : "Trainyard" }
    var symbol: String { self == .answer ? "checkmark.bubble.fill" : "tram.fill" }
    var tintColor: Color {
        switch self {
        case .answer:
            return Color(red: 36/255, green: 140/255, blue: 131/255) // theme-exempt: Answer's notice identity
        case .trainyard:
            return Color(red: 190/255, green: 121/255, blue: 46/255) // theme-exempt: Trainyard's notice identity
        }
    }
}

@available(iOS 16.0, macOS 14.0, *)
struct NativeChatNoticeAvatar: View {
    let sender: NativeChatNoticeSender

    // theme-exempt: stable notice identities, matching ChatNoticeAvatar on web
    private var colors: [Color] {
        switch sender {
        case .answer:
            return [Color(red: 36/255, green: 140/255, blue: 131/255), // theme-exempt: Answer's notice identity
                    Color(red: 18/255, green: 101/255, blue: 94/255)] // theme-exempt: Answer's notice identity
        case .trainyard:
            return [Color(red: 190/255, green: 121/255, blue: 46/255), // theme-exempt: Trainyard's notice identity
                    Color(red: 143/255, green: 75/255, blue: 27/255)] // theme-exempt: Trainyard's notice identity
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let diameter = min(geometry.size.width, geometry.size.height)
            Image(systemName: sender.symbol)
                .font(.ripulIcon(size: diameter * 0.57, weight: .semibold))
                .foregroundStyle(.ripul(system: .white))
                .frame(width: diameter, height: diameter)
                .background(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
                .overlay(Circle().strokeBorder(Color.ripul(system: .white).opacity(0.22), lineWidth: 1))
        }
        .frame(idealWidth: 30, idealHeight: 30)
        .accessibilityLabel(sender.label)
        .accessibilityIdentifier("NativeChat.noticeAvatar.\(sender.rawValue)")
    }
}
