import Foundation

/// Page activation is driven only by a successful, unambiguous query result.
/// Never reuse a separately selected list row or treat a transient load as a new record.
struct CmsReviewTrigger {
    /// The page's own words for one of the review's commands, and what follows it. What it leaves out stays the library's.
    struct Command: Equatable {
        var label: String?
        /// False: a save that runs at once, with no question.
        var asks = true
        var question: String?
        var confirm: String?
        /// The back arrow asks this one's question, in place of a button (undo).
        var onBack = false
        /// Said once it is done, and the page that opens.
        var notice: String?
        var page: String?
        /// `offer` and `askForReview`, as after a mutation (CmsAfterOffer, CmsReviewRequest): last, once the page has opened.
        var offer: CmsJSON?
        var askForReview: CmsJSON?

        init?(_ json: CmsJSON?) {
            guard let raw = json?.objectValue else { return nil }
            func text(_ key: String) -> String? {
                raw.string(key).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
            }
            label = text("label")
            asks = raw.bool("asks") != false
            question = text("question")
            confirm = text("confirm")
            onBack = raw.bool("onBack") == true
            notice = text("notice")
            page = raw.object("open")?.string("page").flatMap { $0.isEmpty ? nil : $0 }
            offer = raw["offer"]
            askForReview = raw["askForReview"]
        }
    }

    let query: String
    let form: String
    let session: String
    let condition: CmsRowCondition
    let keys: [String]
    let label: String
    let save: Command?
    let undo: Command?
    let delete: Command?
    /// Choices shown on the review and not changed there (the job a shift was started on).
    let fixed: Set<String>

    init?(_ props: CmsApiRow) {
        guard let query = props.string("sourceQuerySlug"), CmsOperationValues.name(query),
              let raw = props.object("pendingReview"),
              let form = raw.string("mutationSlug"), CmsOperationValues.name(form),
              let session = raw.string("editSessionSlug"), CmsOperationValues.name(session),
              let when = CmsRowCondition(raw["when"]),
              when.equals != nil || when.in?.isEmpty == false,
              let keys = try? CmsOperationValues.strings(raw["keyFields"]),
              (1...12).contains(keys.count), Set(keys).count == keys.count,
              keys.allSatisfy(CmsOperationValues.name) else { return nil }
        self.query = query
        self.form = form
        self.session = session
        self.keys = keys
        condition = when
        label = raw.string("label") ?? "Review"
        save = Command(raw["save"])
        undo = Command(raw["undo"])
        delete = Command(raw["delete"])
        fixed = Set((raw["fixed"]?.arrayValue ?? []).compactMap(\.stringValue))
    }

    /// The form's inputs as this page shows them. What is `fixed` has nothing to press, so a choice that stands in a capsule elsewhere
    /// is a heading here: its picture, its label small, and what was chosen.
    func drawn(_ inputs: [CmsActionInputDef]) -> [CmsActionInputDef] {
        inputs.map { input in
            guard fixed.contains(input.name), input.choiceStyle == "dropdown", input.look == "compactCapsule" else { return input }
            var heading = input
            heading.look = "header"
            return heading
        }
    }

    func accepts(_ mutation: CmsMutationDef) -> Bool {
        guard let layout = mutation.action?.form else { return false }
        guard mutation.slug == form, layout.style == "singleCard", layout.steps.isEmpty else { return false }
        // Both placements render the same row of explicit review commands.
        return layout.stepButtonPlacement == "inCard" || layout.stepButtonPlacement == "inline"
    }

    func identity(_ rows: [CmsApiRow]) -> [CmsJSON]? {
        guard rows.count == 1, let row = rows.first, condition.holds(row) else { return nil }
        let values = keys.compactMap { row[$0] }
        guard values.count == keys.count, values.allSatisfy({
            switch $0 {
            case .string(let value): return !value.isEmpty
            case .number(let number): return number.isFinite
            default: return false
            }
        }) else { return nil }
        return values
    }
}
