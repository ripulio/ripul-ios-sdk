import Foundation

/// The recorded answer, independent of the editable selection in a question row.
struct NativeQuestionAnswerSummary: Equatable {
    let options: [NativeAskUser.Option]
    let text: String?
}

extension NativeAskUser {
    var hasRecordedAnswer: Bool {
        completed && (answer != nil || !selectedValues.isEmpty)
    }

    var answerSummary: NativeQuestionAnswerSummary {
        guard completed else { return .init(options: [], text: nil) }
        guard !passwordInput else { return .init(options: [], text: nil) }
        if dateInput != nil { return .init(options: [], text: answer) }

        // CLI multi-select answers arrive as joined labels; other routes retain
        // an array. Resolve only whole offered choices, never substrings of a
        // written reply. An ambiguous joined answer stays visible as text.
        let resolvedAnswer = answer.flatMap(resolveAnswerChoices)
        let values = resolvedAnswer ?? selectedValues.compactMap { exactAnswerChoice($0)?.id }
        let selected = Set(values)
        return .init(
            options: options.filter { selected.contains($0.id) },
            text: resolvedAnswer == nil ? answer.flatMap { $0.isEmpty ? nil : $0 } : nil
        )
    }

    private func exactAnswerChoice(_ text: String) -> Option? {
        let matches = options.filter { $0.value == text || $0.label == text }
        return matches.count == 1 ? matches[0] : nil
    }

    private func resolveAnswerChoices(_ text: String) -> [String]? {
        guard !text.isEmpty else { return nil }
        if let option = exactAnswerChoice(text) { return [option.id] }
        guard multiSelect else { return nil }

        // Match the entire joined string, allowing commas inside a choice label.
        // Work backwards over separator positions and retain at most two parses:
        // two are enough to know the answer cannot safely become selected ticks.
        let separator = ", "
        var starts = [text.startIndex]
        var searchStart = text.startIndex
        while let range = text.range(of: separator, range: searchStart..<text.endIndex) {
            starts.append(range.upperBound)
            searchStart = range.upperBound
        }
        var parses: [String.Index: [[String]]] = [text.endIndex: [[]]]
        for start in starts.reversed() {
            var candidates: [[String]] = []
            for option in options {
                for token in Set([option.value, option.label]) where !token.isEmpty {
                    guard text[start...].hasPrefix(token) else { continue }
                    let end = text.index(start, offsetBy: token.count)
                    let next: String.Index
                    if end == text.endIndex {
                        next = end
                    } else if text[end...].hasPrefix(separator) {
                        next = text.index(end, offsetBy: separator.count)
                        guard next != text.endIndex else { continue }
                    } else {
                        continue
                    }
                    for tail in parses[next] ?? [] {
                        let candidate = [option.id] + tail
                        if !candidates.contains(candidate) { candidates.append(candidate) }
                        if candidates.count == 2 { break }
                    }
                    if candidates.count == 2 { break }
                }
                if candidates.count == 2 { break }
            }
            parses[start] = candidates
        }
        let matches = parses[text.startIndex] ?? []
        guard matches.count == 1, Set(matches[0]).count == matches[0].count else { return nil }
        return matches[0]
    }
}
