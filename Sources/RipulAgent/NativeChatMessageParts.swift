import SwiftUI

/// The whole message its parts share, held once (`NativeChatMessagePart.whole`).
public final class NativeChatMessagePartSource: @unchecked Sendable {
    public let message: NativeChatMessage
    init(_ message: NativeChatMessage) { self.message = message }
}

/// One part of a very tall message drawn as several rows (`splitTallMessages`).
public struct NativeChatMessagePart: Equatable {
    public let index: Int
    public let count: Int
    /// The message's own id, which its rows' ids are made from (`<id>#p<n>`).
    public let messageId: String
    let whole: NativeChatMessagePartSource

    public var isFirst: Bool { index == 0 }
    public var isLast: Bool { index == count - 1 }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.index == rhs.index && lhs.count == rhs.count && lhs.messageId == rhs.messageId
            && (lhs.whole === rhs.whole || lhs.whole.message == rhs.whole.message)
    }
}

/// Very tall messages as several rows of about a screen each, split at their Markdown blocks
/// (`NativeChatMarkdownBlocks.split`: paragraphs, lists, quotes, code and tables stay whole), so
/// a list mounts and lays out only the parts on screen (`NativeChatPerformance.splitTallMessages`).
/// On the 17 Pro Max a 9,880 pt message laid out in 88 ms and a 6,888 pt one in 66 ms as a scroll
/// reached them (22 November 2026). Only plain-text messages of one's own (steered ones too) or
/// outside a group are split. Anything else in a message (attachments, context, a quote, a
/// question, a table card, tabs, voice, a room's agent lines) keeps it whole, and so does an
/// incoming group message (relayed agent messages, people, room posts): its avatar layout lays
/// out a short first part beside the avatar and the later parts under it, so the parts didn't
/// line up and the avatar sat at the first join (Peter's Duo, 23 November 2026).
enum NativeChatMessageParts {
    /// About a screen of text at the chat's width: estimated lines per part.
    static let linesPerPart = 40
    /// A message under this many estimated lines stays whole.
    static let linesToSplit = 70
    /// Characters a line of body text holds at a phone's chat width, for the estimate.
    static let charactersPerLine = 46

    private final class Cached: NSObject {
        let parts: [NativeChatMessage]
        init(_ parts: [NativeChatMessage]) { self.parts = parts }
    }

    /// Splits by id and length, so a rebuild of the rows does not split every message again.
    nonisolated(unsafe) private static let cache: NSCache<NSString, Cached> = {
        let cache = NSCache<NSString, Cached>()
        cache.countLimit = 256
        return cache
    }()

    static func firstPartId(of messageId: String) -> String { "\(messageId)#p0" }

    /// The rows for `message`: itself, or its parts.
    static func split(_ message: NativeChatMessage) -> [NativeChatMessage] {
        guard NativeChatPerformance.isEnabled(.splitTallMessages), splittable(message),
              message.content.utf8.count > linesToSplit * charactersPerLine / 2 else { return [message] }
        let key = "\(message.id)|\(message.content.utf8.count)|\(message.isOwnMessage)|\(message.isRoom)" as NSString
        if let hit = cache.object(forKey: key), hit.parts.first.map({ $0.wholeMessage == message }) ?? false {
            return hit.parts
        }
        let parts = makeParts(message)
        cache.setObject(Cached(parts), forKey: key)
        return parts
    }

    static func splittable(_ m: NativeChatMessage) -> Bool {
        m.role == .user && m.part == nil
            && (!(m.isRoom || (m.isGroupChat && !m.isOwnMessage)) || NativeChatPerformance.isEnabled(.splitGroupMessages))
            && m.replyQuote == nil && !m.isVoice && m.askUser == nil && m.table == nil && m.tabs.isEmpty
            && m.imageAttachments.isEmpty && m.videoAttachments.isEmpty && m.fileAttachments.isEmpty
            && m.contextTags.isEmpty && m.contextAttachments.isEmpty && m.roomAgents.isEmpty
            && m.artefactRef == nil && !m.isNote && m.trainyardJob == nil
    }

    private static func makeParts(_ message: NativeChatMessage) -> [NativeChatMessage] {
        let blocks = NativeChatMarkdownBlocks.split(message.content)
        let lines = blocks.map(estimatedLines)
        guard lines.reduce(0, +) >= linesToSplit else { return [message] }
        var groups: [[NativeChatMarkdownBlocks.Block]] = []
        var current: [NativeChatMarkdownBlocks.Block] = []
        var currentLines = 0
        for (block, count) in zip(blocks, lines) {
            if !current.isEmpty, currentLines + count > linesPerPart {
                groups.append(current)
                current = []
                currentLines = 0
            }
            current.append(block)
            currentLines += count
        }
        if !current.isEmpty { groups.append(current) }
        guard groups.count > 1 else { return [message] }
        let source = NativeChatMessagePartSource(message)
        return groups.enumerated().map { index, group in
            var part = message
            part.id = "\(message.id)#p\(index)"
            part.content = group.map(\.source).joined(separator: "\n\n")
            part.part = NativeChatMessagePart(index: index, count: groups.count, messageId: message.id, whole: source)
            // What follows the whole message's words (its delivery note) goes under the last part.
            if index < groups.count - 1 { part.deliveryStatus = nil }
            return part
        }
    }

    /// Lines a block takes at a phone's width: each source line wrapped, plus its margin.
    private static func estimatedLines(_ block: NativeChatMarkdownBlocks.Block) -> Int {
        let wrapped = block.text.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) { sum, line in
            sum + max(1, (line.count + charactersPerLine - 1) / charactersPerLine)
        }
        return wrapped + 1
    }
}

/// A split message's bubble, for one part: corners only where the whole bubble has them.
@available(iOS 16.0, macOS 14.0, *)
struct NativeMessagePartChrome: View {
    let first: Bool
    let last: Bool
    let stroke: Color
    let lineWidth: CGFloat
    /// An incoming group message's stripe is on its leading side; one's own, its trailing.
    var stripeLeading = false
    /// Rooms omit the outer vertical accent bar on chat bubbles (quoted messages inside keep theirs).
    var showsStripe = true
    /// Optional subtle accent tint overlay on the bubble surface.
    var showsAccentTint = true

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: first ? 10 : 0, bottomLeadingRadius: last ? 10 : 0,
                               bottomTrailingRadius: last ? 10 : 0, topTrailingRadius: first ? 10 : 0,
                               style: .continuous)
    }

    var body: some View {
        ZStack {
            shape.fill(Color.ripul(.surface))
            if showsAccentTint {
                shape.fill(Color.ripul(.accent).opacity(0.08))
            }
            if showsStripe {
                HStack(spacing: 0) {
                    if stripeLeading {
                        Rectangle().fill(Color.ripul(.accent).opacity(0.75)).frame(width: 3)
                        Spacer(minLength: 0)
                    } else {
                        Spacer(minLength: 0)
                        Rectangle().fill(Color.ripul(.accent)).frame(width: 3)
                    }
                }
                .clipShape(shape)
            }
            // The border on the sides, and on the top or bottom only where the whole bubble has
            // that edge: drawn past an open edge and clipped there, so no line crosses a join.
            shape.strokeBorder(stroke, lineWidth: lineWidth)
                .padding(.top, first ? 0 : -2 * lineWidth)
                .padding(.bottom, last ? 0 : -2 * lineWidth)
                .clipped()
        }
    }
}
