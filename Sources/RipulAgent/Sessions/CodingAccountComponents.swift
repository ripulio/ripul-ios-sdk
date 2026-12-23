import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

// MARK: - Shared Clipboard Helpers

enum CodingAccountClipboard {
    static func copy(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #elseif canImport(AppKit)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }

    static func readString() -> String? {
        #if canImport(UIKit)
        return UIPasteboard.general.string
        #elseif canImport(AppKit)
        return NSPasteboard.general.string(forType: .string)
        #else
        return nil
        #endif
    }
}

// MARK: - Shared Step Progress Bar

struct CodingAccountStepBar: View {
    let steps: [String]
    let currentStep: Int

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(steps.enumerated()), id: \.offset) { idx, title in
                let stepNum = idx + 1
                VStack(alignment: .leading, spacing: 5) {
                    Capsule()
                        .fill(stepNum <= currentStep ? Color.ripul(.accent) : Color.ripul(.separator).opacity(0.45))
                        .frame(height: 4)
                    Text("\(stepNum). \(title)")
                        .font(.ripul(.caption, weight: stepNum == currentStep ? .semibold : .regular))
                        .foregroundStyle(stepNum <= currentStep ? .ripul(.text) : .ripul(.textSecondary))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

// MARK: - Non-Clipping Rounded Surface Card

struct CodingAccountCard<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.ripul(.surface))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.ripul(.separator).opacity(0.35), lineWidth: 0.75)
        )
    }
}

// MARK: - Callout Banner

struct CodingAccountBanner: View {
    enum Kind {
        case info
        case warning
        case danger
        case success

        var colorRole: RipulColorRole {
            switch self {
            case .info: return .info
            case .warning: return .warning
            case .danger: return .danger
            case .success: return .success
            }
        }
    }

    let kind: Kind
    let icon: String
    var title: String? = nil
    let message: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.ripulIcon(.subheadline))
                .foregroundStyle(.ripul(kind.colorRole))
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                if let title, !title.isEmpty {
                    Text(title)
                        .font(.ripul(.subheadline, weight: .semibold))
                        .foregroundStyle(.ripul(.text))
                }
                Text(message)
                    .font(.ripul(.subheadline))
                    .foregroundStyle(title == nil ? .ripul(kind.colorRole) : .ripul(.textSecondary))
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.ripul(kind.colorRole).opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.ripul(kind.colorRole).opacity(0.22), lineWidth: 0.75)
        )
    }
}

// MARK: - Tailscale Off Notice Card

struct CodingAccountTailscaleBanner: View {
    let machineName: String
    @Environment(\.openURL) private var openURL

    var body: some View {
        CodingAccountCard {
            Label("Tailscale is off on this iPhone", systemImage: "network.slash")
                .font(.ripul(.headline))
                .foregroundStyle(.ripul(.warning))
            Text("\(machineName) is paired over Tailscale, which is currently disconnected on your iPhone. Turn on Tailscale and return here.")
                .font(.ripul(.subheadline))
                .foregroundStyle(.ripul(.textSecondary))
            Button {
                if let url = URL(string: "tailscale://") {
                    openURL(url)
                }
            } label: {
                Label("Open Tailscale", systemImage: "arrow.up.forward.app")
                    .frame(maxWidth: .infinity)
            }
            .ripulProminentButtonStyle()
            .controlSize(.large)
        }
    }
}

// MARK: - Labeled Text Field

struct CodingAccountTextField: View {
    let title: String
    let placeholder: String
    @Binding var text: String
    var identifier: String
    var monospace: Bool = false
    var submitLabel: SubmitLabel = .done
    var onSubmit: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.ripul(.caption, weight: .semibold))
                .foregroundStyle(.ripul(.textSecondary))
            TextField(placeholder, text: $text)
                .font(monospace ? .ripul(.body, family: .code) : .ripul(.body))
                .foregroundStyle(.ripul(.text))
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(monospace ? .never : .words)
                .keyboardType(monospace ? .asciiCapable : .default)
                #endif
                .submitLabel(submitLabel)
                .onSubmit { onSubmit?() }
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.ripul(.surfaceSunken))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.ripul(.separator).opacity(0.45), lineWidth: 1)
                )
                .uiKitIdentifier(identifier)
        }
    }
}

// MARK: - Mac Header Card

struct CodingAccountMachineHeader: View {
    let machineName: String
    let subtitle: String
    var statusText: String? = nil
    var statusColor: RipulColorRole = .textSecondary
    var iconName: String = "desktopcomputer"

    var body: some View {
        CodingAccountCard {
            HStack(spacing: 12) {
                Image(systemName: iconName)
                    .font(.ripulIcon(.title3))
                    .foregroundStyle(.ripul(.accent))
                    .frame(width: 40, height: 40)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.ripul(.accent).opacity(0.12))
                    )
                VStack(alignment: .leading, spacing: 3) {
                    Text(machineName)
                        .font(.ripul(.headline))
                        .foregroundStyle(.ripul(.text))
                    Text(subtitle)
                        .font(.ripul(.subheadline))
                        .foregroundStyle(.ripul(.textSecondary))
                }
                Spacer(minLength: 8)
                if let statusText, !statusText.isEmpty {
                    Text(statusText)
                        .font(.ripul(.caption, weight: .semibold))
                        .foregroundStyle(.ripul(statusColor))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            Capsule()
                                .fill(Color.ripul(statusColor).opacity(0.12))
                        )
                }
            }
        }
    }
}

// MARK: - Step 2 Paste Code & Connect Card

struct CodingAccountPasteCodeCard: View {
    let providerName: String
    let machineName: String
    @Binding var code: String
    var submitting: Bool = false
    let codeFieldId: String
    let submitButtonId: String
    let onSubmit: () -> Void

    @State private var clipboardEmptyNotice = false

    private var trimmedCode: String {
        code.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        CodingAccountCard {
            Text("2. Finish on \(machineName)")
                .font(.ripul(.headline))
                .foregroundStyle(.ripul(.text))
            Text("Copy the authorization code shown after signing in with \(providerName), then return here and tap Paste Code & Connect.")
                .font(.ripul(.subheadline))
                .foregroundStyle(.ripul(.textSecondary))

            Button {
                pasteAndSubmit()
            } label: {
                Label("Paste Code & Connect", systemImage: "doc.on.clipboard")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(submitting)
            .uiKitIdentifier("\(submitButtonId).paste")

            if clipboardEmptyNotice {
                Text("Clipboard is empty — copy the code in Safari first, or enter it below.")
                    .font(.ripul(.caption))
                    .foregroundStyle(.ripul(.warning))
            }

            CodingAccountTextField(
                title: "Authorization code",
                placeholder: "Paste code here",
                text: $code,
                identifier: codeFieldId,
                monospace: true,
                submitLabel: .go,
                onSubmit: {
                    if !trimmedCode.isEmpty && !submitting {
                        onSubmit()
                    }
                }
            )
            .onChange(of: code) { _, newValue in
                if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    clipboardEmptyNotice = false
                }
            }

            Button {
                onSubmit()
            } label: {
                Text(submitting ? "Connecting…" : "Connect")
                    .frame(maxWidth: .infinity)
            }
            .ripulProminentButtonStyle()
            .controlSize(.large)
            .disabled(trimmedCode.isEmpty || submitting)
            .uiKitIdentifier(submitButtonId)
        }
    }

    private func pasteAndSubmit() {
        let pasted = (CodingAccountClipboard.readString() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pasted.isEmpty else {
            clipboardEmptyNotice = true
            return
        }
        clipboardEmptyNotice = false
        code = pasted
        onSubmit()
    }
}

// MARK: - Step 3 Connected Card

struct CodingAccountConnectedCard: View {
    let title: String
    var email: String? = nil
    var plan: String? = nil
    let machineName: String
    let summary: String
    var buttonTitle: String = "Done"
    let action: () -> Void

    var body: some View {
        CodingAccountCard {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.ripulIcon(.title2))
                    .foregroundStyle(.ripul(.success))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.ripul(.headline))
                        .foregroundStyle(.ripul(.text))
                    Text("Saved on \(machineName)")
                        .font(.ripul(.caption))
                        .foregroundStyle(.ripul(.textSecondary))
                }
            }

            if (email?.isEmpty == false) || (plan?.isEmpty == false) {
                VStack(alignment: .leading, spacing: 8) {
                    if let email, !email.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "envelope")
                                .font(.ripulIcon(.caption))
                                .foregroundStyle(.ripul(.textSecondary))
                                .frame(width: 18)
                            Text(email)
                                .font(.ripul(.subheadline))
                                .foregroundStyle(.ripul(.text))
                        }
                    }
                    if let plan, !plan.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "creditcard")
                                .font(.ripulIcon(.caption))
                                .foregroundStyle(.ripul(.textSecondary))
                                .frame(width: 18)
                            Text(plan)
                                .font(.ripul(.subheadline))
                                .foregroundStyle(.ripul(.text))
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.ripul(.surfaceSunken))
                )
            }

            Text(summary)
                .font(.ripul(.subheadline))
                .foregroundStyle(.ripul(.textSecondary))

            Button {
                action()
            } label: {
                Text(buttonTitle)
                    .frame(maxWidth: .infinity)
            }
            .ripulProminentButtonStyle()
            .controlSize(.large)
        }
    }
}
