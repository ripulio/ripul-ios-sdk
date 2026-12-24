import Foundation

// MARK: - Expressions

/// The small expression language of computed values: numbers, names
/// (`hours`, `job.rate`), `+ - * /`, parentheses, and `minutes(a, b)`,
/// `sum(list.field)`, `sum(list, expr)` (per item, an item's field first),
/// `count(list)`, `round(x[, d])`, `min`, `max`, `coalesce(a, b, …)`, text in
/// quotes (`'fixed'`), comparisons (`== != < <= > >=`, 1 or 0) and
/// `if(c, a, b)`, `uuid()` and `timezone()`: the web's `cmsFormExpr.ts`, to the same rules (both test
/// against `cmsFormExpr.cases.json`). A blank name makes arithmetic over it
/// blank (as on the web); a truth counts as 1 or 0; division by 0 is blank.
/// A value is a number or text, so a form can send a choice it works out.
public indirect enum CmsFormExpr: Equatable {
    case number(Double)
    case text(String)
    case name(String)
    case unary(Character, CmsFormExpr)
    case binary(Character, CmsFormExpr, CmsFormExpr)
    case compare(String, CmsFormExpr, CmsFormExpr)
    case call(String, [CmsFormExpr])
    case siteFunction(String, [CmsFormExpr])
    case bool(Bool)

    /// Parses an expression; nil when it doesn't read.
    public static func parse(_ text: String) -> CmsFormExpr? {
        var p = Parser(text)
        guard let e = p.comparison(), p.atEnd, p.valid else { return nil }
        return e
    }

    private static let arity: [String: ClosedRange<Int>] = [
        "minutes": 2...2, "sum": 1...2, "count": 1...1, "round": 1...2, "min": 2...2, "max": 2...2,
        "coalesce": 2...Int.max, "if": 3...3, "uuid": 0...0, "timezone": 0...0,
    ]

    private struct Parser {
        package let chars: [Character]
        package var i = 0
        package var valid = true
        package init(_ s: String) { chars = Array(s) }

        package var atEnd: Bool { peekChar() == nil }

        package func peekChar() -> Character? {
            var j = i
            while j < chars.count, chars[j].isWhitespace { j += 1 }
            return j < chars.count ? chars[j] : nil
        }

        package mutating func skip() { while i < chars.count, chars[i].isWhitespace { i += 1 } }

        package mutating func eat(_ c: Character) -> Bool {
            skip()
            guard i < chars.count, chars[i] == c else { return false }
            i += 1
            return true
        }

        /// A comparison operator here, consumed; nil when there is none.
        package mutating func compareOp() -> String? {
            skip()
            guard i < chars.count else { return nil }
            let two = i + 1 < chars.count ? String(chars[i...(i + 1)]) : ""
            if ["==", "!=", "<=", ">="].contains(two) { i += 2; return two }
            if chars[i] == "<" || chars[i] == ">" { let op = String(chars[i]); i += 1; return op }
            return nil
        }

        package mutating func comparison() -> CmsFormExpr? {
            guard let left = expression() else { return nil }
            if let op = compareOp() {
                guard let right = expression() else { return nil }
                return .compare(op, left, right)
            }
            return left
        }

        package mutating func expression() -> CmsFormExpr? {
            guard var left = term() else { return nil }
            while let c = peekChar(), c == "+" || c == "-" || c == "−" {
                _ = eat(c)
                guard let right = term() else { return nil }
                left = .binary(c == "−" ? "-" : c, left, right)
            }
            return left
        }

        package mutating func term() -> CmsFormExpr? {
            guard var left = factor() else { return nil }
            while let c = peekChar(), c == "*" || c == "/" || c == "×" || c == "÷" {
                _ = eat(c)
                guard let right = factor() else { return nil }
                left = .binary(c == "×" ? "*" : c == "÷" ? "/" : c, left, right)
            }
            return left
        }

        package mutating func factor() -> CmsFormExpr? {
            skip()
            guard i < chars.count else { return nil }
            let c = chars[i]
            if c == "-" || c == "−" { i += 1; return factor().map { .unary("-", $0) } }
            if c == "'" || c == "\"" {
                i += 1
                var s = ""
                while i < chars.count, chars[i] != c { s.append(chars[i]); i += 1 }
                guard i < chars.count else { valid = false; return nil }
                i += 1
                return .text(s)
            }
            if c == "(" {
                i += 1
                let e = comparison()
                return eat(")") ? e : nil
            }
            if c.isNumber || c == "." {
                var s = ""
                while i < chars.count, chars[i].isNumber || chars[i] == "." { s.append(chars[i]); i += 1 }
                return Double(s).map(CmsFormExpr.number)
            }
            if c.isLetter || c == "_" {
                var s = ""
                while i < chars.count, chars[i].isLetter || chars[i].isNumber || chars[i] == "_" || chars[i] == "." {
                    s.append(chars[i]); i += 1
                }
                if s == "true" { return .bool(true) }
                if s == "false" { return .bool(false) }
                if s == "fn" { valid = false; return nil }
                if s.hasPrefix("fn.") {
                    let slug = String(s.dropFirst(3))
                    guard !slug.isEmpty, !slug.contains("."), eat("(") else { valid = false; return nil }
                    var args: [CmsFormExpr] = []
                    if !eat(")") {
                        repeat {
                            guard let a = comparison() else { return nil }
                            args.append(a)
                        } while eat(",")
                        guard eat(")") else { return nil }
                    }
                    return .siteFunction(slug, args)
                }
                if eat("(") {
                    var args: [CmsFormExpr] = []
                    if !eat(")") {
                        repeat {
                            guard let a = comparison() else { return nil }
                            args.append(a)
                        } while eat(",")
                        guard eat(")") else { return nil }
                    }
                    let fn = s.lowercased()
                    guard let range = CmsFormExpr.arity[fn], range.contains(args.count) else { valid = false; return nil }
                    if (fn == "sum" || fn == "count"), case .name = args.first {} else if fn == "sum" || fn == "count" { valid = false; return nil }
                    return .call(fn, args)
                }
                return .name(s)
            }
            return nil
        }
    }

    /// Every name the expression reads (`job.rate`, `breaks.minutes`, …).
    public var names: [String] {
        switch self {
        case .number, .bool, .text: return []
        case .name(let n): return [n]
        case .unary(_, let e): return e.names
        case .binary(_, let a, let b), .compare(_, let a, let b): return a.names + b.names
        case .call(_, let args), .siteFunction(_, let args): return args.flatMap(\.names)
        }
    }

    /// Every `fn.<slug>(...)` call in the expression, in evaluation order.
    public var functionCalls: [(slug: String, args: [CmsFormExpr])] {
        switch self {
        case .number, .bool, .text, .name: return []
        case .unary(_, let e): return e.functionCalls
        case .binary(_, let a, let b), .compare(_, let a, let b): return a.functionCalls + b.functionCalls
        case .call(_, let args): return args.flatMap(\.functionCalls)
        case .siteFunction(let slug, let args): return args.flatMap(\.functionCalls) + [(slug: slug, args: args)]
        }
    }

    public var usesFunctions: Bool {
        !functionCalls.isEmpty
    }
}

/// Tri-state evaluation result so `pending` and `error` propagate distinctly from `.value(.blank)`.
public enum CmsFormEvalState: Equatable, Error {
    case value(CmsFormValue)
    case pending
    case error(String)

    public var formValue: CmsFormValue {
        if case .value(let v) = self { return v }
        return .blank
    }
}

/// A computed value: a number, text, or blank.
public enum CmsFormValue: Equatable {
    case number(Double)
    case text(String)
    case blank

    public var number: Double? {
        switch self {
        case .number(let n): return n
        case .text(let t): return Double(t.trimmingCharacters(in: .whitespaces))
        case .blank: return nil
        }
    }

    package var isBlank: Bool {
        switch self {
        case .blank: return true
        case .text(let t): return t.isEmpty
        case .number: return false
        }
    }

    /// A condition holds: not blank, not 0, not empty text.
    package var holds: Bool { !isBlank && self != .number(0) }

    /// As text: a number as JavaScript's `String(n)` writes it.
    public var text: String? {
        switch self {
        case .number(let n): return CmsSlots.numberString(n)
        case .text(let t): return t
        case .blank: return nil
        }
    }
}

/// What an expression reads: a name's number, a name's moment (for
/// `minutes`), a list's items, and a name's text (when it isn't a number).
public struct CmsFormScope {
    public var number: (String) -> Double?
    public var moment: (String) -> Date?
    public var items: (String) -> [[String: CmsJSON]]
    public var value: (String) -> CmsFormValue
    public var state: ((String) -> CmsFormEvalState)?
    public var rawJSON: ((String) -> CmsJSON?)?
    public var siteFunction: ((String, [CmsJSON]) -> CmsFormEvalState)?

    public init(number: @escaping (String) -> Double?, moment: @escaping (String) -> Date?,
                items: @escaping (String) -> [[String: CmsJSON]],
                value: ((String) -> CmsFormValue)? = nil,
                state: ((String) -> CmsFormEvalState)? = nil,
                rawJSON: ((String) -> CmsJSON?)? = nil,
                siteFunction: ((String, [CmsJSON]) -> CmsFormEvalState)? = nil) {
        self.number = number
        self.moment = moment
        self.items = items
        self.value = value ?? { name in number(name).map(CmsFormValue.number) ?? .blank }
        self.state = state
        self.rawJSON = rawJSON
        self.siteFunction = siteFunction
    }

    /// The expression's number, or nil when it's blank: a blank name (an
    /// optional input left empty) makes the arithmetic over it blank, as on
    /// the web; `coalesce` gives the first that isn't. A truth counts as 1
    /// or 0. Division by 0 is blank. Text reads as its number, if any.
    public func evaluate(_ e: CmsFormExpr) -> Double? {
        value(e, item: nil).number
    }

    /// The expression's value: a number, text, or blank.
    public func value(_ e: CmsFormExpr) -> CmsFormValue {
        value(e, item: nil)
    }

    /// The expression's tri-state (`value` / `pending` / `error`).
    public func evaluateState(_ e: CmsFormExpr) -> CmsFormEvalState {
        evalState(e, item: nil)
    }

    private func value(_ e: CmsFormExpr, item: [String: CmsJSON]?) -> CmsFormValue {
        evalState(e, item: item).formValue
    }

    private func evalNum(_ e: CmsFormExpr, item: [String: CmsJSON]?) -> Result<Double?, CmsFormEvalState> {
        switch evalState(e, item: item) {
        case .pending: return .failure(.pending)
        case .error(let msg): return .failure(.error(msg))
        case .value(let v): return .success(v.number)
        }
    }

    /// One step of an expression. It nests, a step inside a step and a computed value inside another, so each kind of step is
    /// a function of its own: together, a debug build gives every step the room of the largest (`CmsFormValues.state`).
    private func evalState(_ e: CmsFormExpr, item: [String: CmsJSON]?) -> CmsFormEvalState {
        switch e {
        case .number(let n): return .value(.number(n))
        case .text(let t): return .value(.text(t))
        case .bool(let b): return .value(.number(b ? 1 : 0))
        case .name(let n): return name(n, item)
        case .unary(_, let a): return negative(a, item)
        case .binary(let op, let a, let b): return arithmetic(op, a, b, item)
        case .compare(let op, let a, let b): return comparison(op, a, b, item)
        case .call(let fn, let args): return call(fn, args, item)
        case .siteFunction(let slug, let args): return site(slug, args, item)
        }
    }

    @inline(never)
    private func name(_ n: String, _ item: [String: CmsJSON]?) -> CmsFormEvalState {
        // Inside `sum(list, expr)`, an item's own field comes first.
        if let item, let v = item[n] { return .value(Self.number(v).map(CmsFormValue.number) ?? .blank) }
        if let state { return state(n) }
        return .value(value(n))
    }

    @inline(never)
    private func negative(_ a: CmsFormExpr, _ item: [String: CmsJSON]?) -> CmsFormEvalState {
        switch evalNum(a, item: item) {
        case .failure(let st): return st
        case .success(let n): return .value(n.map { .number(-$0) } ?? .blank)
        }
    }

    @inline(never)
    private func arithmetic(_ op: Character, _ a: CmsFormExpr, _ b: CmsFormExpr, _ item: [String: CmsJSON]?) -> CmsFormEvalState {
        let xOpt: Double?
        switch evalNum(a, item: item) {
        case .failure(let st): return st
        case .success(let n): xOpt = n
        }
        let yOpt: Double?
        switch evalNum(b, item: item) {
        case .failure(let st): return st
        case .success(let n): yOpt = n
        }
        guard let x = xOpt, let y = yOpt else { return .value(.blank) }
        switch op {
        case "+": return .value(.number(x + y))
        case "-": return .value(.number(x - y))
        case "*": return .value(.number(x * y))
        default: return .value(y == 0 ? .blank : .number(x / y))
        }
    }

    @inline(never)
    private func comparison(_ op: String, _ a: CmsFormExpr, _ b: CmsFormExpr, _ item: [String: CmsJSON]?) -> CmsFormEvalState {
        let xState = evalState(a, item: item)
        guard case .value(let x) = xState else { return xState }
        let yState = evalState(b, item: item)
        guard case .value(let y) = yState else { return yState }
        return Self.compared(op, x, y)
    }

    @inline(never)
    private static func compared(_ op: String, _ x: CmsFormValue, _ y: CmsFormValue) -> CmsFormEvalState {
        // A blank side: equal only to another blank.
        if x.isBlank || y.isBlank {
            switch op {
            case "==": return .value(.number(x.isBlank && y.isBlank ? 1 : 0))
            case "!=": return .value(.number(x.isBlank && y.isBlank ? 0 : 1))
            default: return .value(.blank)
            }
        }
        let order: Int
        if case .number(let p) = x, case .number(let q) = y { order = p < q ? -1 : p > q ? 1 : 0 }
        else { let p = x.text ?? "", q = y.text ?? ""; order = p < q ? -1 : p > q ? 1 : 0 }
        let ok: Bool
        switch op {
        case "==": ok = order == 0
        case "!=": ok = order != 0
        case "<": ok = order < 0
        case "<=": ok = order <= 0
        case ">": ok = order > 0
        default: ok = order >= 0
        }
        return .value(.number(ok ? 1 : 0))
    }

    @inline(never)
    private func call(_ fn: String, _ args: [CmsFormExpr], _ item: [String: CmsJSON]?) -> CmsFormEvalState {
        switch fn {
        case "if": return either(args, item)
        case "coalesce": return coalesce(args, item)
        case "sum", "count": return sum(fn, args, item)
        case "round": return round(args, item)
        case "min", "max": return bound(fn, args, item)
        case "minutes": return minutes(args)
        // A new random id, for a backend where the client names the record.
        case "uuid": return .value(.text(UUID().uuidString.lowercased()))
        // The viewer's IANA time zone.
        case "timezone": return .value(.text(TimeZone.current.identifier))
        default: return .value(.blank)
        }
    }

    @inline(never)
    private func either(_ args: [CmsFormExpr], _ item: [String: CmsJSON]?) -> CmsFormEvalState {
        guard args.count == 3 else { return .value(.blank) }
        let condition = evalState(args[0], item: item)
        guard case .value(let held) = condition else { return condition }
        return evalState(held.holds ? args[1] : args[2], item: item)
    }

    @inline(never)
    private func coalesce(_ args: [CmsFormExpr], _ item: [String: CmsJSON]?) -> CmsFormEvalState {
        for a in args {
            let st = evalState(a, item: item)
            guard case .value(let v) = st else { return st }
            if !v.isBlank { return st }
        }
        return .value(.blank)
    }

    @inline(never)
    private func minutes(_ args: [CmsFormExpr]) -> CmsFormEvalState {
        guard args.count == 2, case .name(let a) = args[0], case .name(let b) = args[1] else { return .value(.blank) }
        if let state {
            for one in [a, b] {
                let st = state(one)
                guard case .value = st else { return st }
            }
        }
        guard let from = moment(a), let to = moment(b) else { return .value(.blank) }
        return .value(.number((to.timeIntervalSince(from) / 60).rounded()))
    }

    @inline(never)
    private func sum(_ fn: String, _ args: [CmsFormExpr], _ item: [String: CmsJSON]?) -> CmsFormEvalState {
        guard let first = args.first, case .name(let path) = first else { return .value(.blank) }
        // `sum(list, expr)`: the expression per item (an item's field
        // first), totalled; one item's blank makes the total blank.
        if fn == "sum", args.count == 2, !path.contains(".") {
            var total = 0.0
            for row in items(path) {
                switch evalNum(args[1], item: row) {
                case .failure(let st): return st
                case .success(let v):
                    guard let v else { return .value(.blank) }
                    total += v
                }
            }
            return .value(.number(total))
        }
        let dot = path.firstIndex(of: ".")
        let list = dot.map { String(path[..<$0]) } ?? path
        if fn == "count" { return .value(.number(Double(items(list).count))) }
        guard let dot else { return .value(.blank) }
        let field = String(path[path.index(after: dot)...])
        return .value(.number(items(list).reduce(0) { $0 + (Self.number($1[field]) ?? 0) }))
    }

    @inline(never)
    private func round(_ args: [CmsFormExpr], _ item: [String: CmsJSON]?) -> CmsFormEvalState {
        guard let first = args.first else { return .value(.blank) }
        let xOpt: Double?
        switch evalNum(first, item: item) {
        case .failure(let st): return st
        case .success(let n): xOpt = n
        }
        var digits = 0.0
        if args.count > 1 {
            switch evalNum(args[1], item: item) {
            case .failure(let st): return st
            case .success(let dOpt):
                guard let d = dOpt else { return .value(.blank) }
                digits = max(0, min(10, d.rounded(.towardZero)))
            }
        }
        guard let x = xOpt else { return .value(.blank) }
        let p = pow(10, digits)
        return .value(.number((x * p).rounded() / p))
    }

    /// The least or the most of several.
    @inline(never)
    private func bound(_ fn: String, _ args: [CmsFormExpr], _ item: [String: CmsJSON]?) -> CmsFormEvalState {
        var numbers: [Double] = []
        var hasBlank = false
        for a in args {
            switch evalNum(a, item: item) {
            case .failure(let st): return st
            case .success(let n):
                if let n { numbers.append(n) } else { hasBlank = true }
            }
        }
        guard !args.isEmpty, !hasBlank else { return .value(.blank) }
        return .value((fn == "min" ? numbers.min() : numbers.max()).map(CmsFormValue.number) ?? .blank)
    }

    @inline(never)
    private func site(_ slug: String, _ args: [CmsFormExpr], _ item: [String: CmsJSON]?) -> CmsFormEvalState {
        var argJSON: [CmsJSON] = []
        for arg in args {
            if case .name(let path) = arg, let rawJSON, let direct = rawJSON(path) {
                switch direct {
                case .array, .object, .bool:
                    argJSON.append(direct)
                    continue
                default:
                    break
                }
            }
            let st = evalState(arg, item: item)
            switch st {
            case .pending, .error: return st
            case .value(.number(let n)): argJSON.append(.number(n))
            case .value(.text(let s)): argJSON.append(.string(s))
            case .value(.blank): argJSON.append(.null)
            }
        }
        guard let siteFunction else {
            return .error("Function \"fn.\(slug)\" is not available.")
        }
        return siteFunction(slug, argJSON)
    }

    package static func number(_ v: CmsJSON?) -> Double? {
        switch v {
        case .number(let n)?: return n
        case .string(let s)?: return Double(s.trimmingCharacters(in: .whitespaces))
        case .bool(let b)?: return b ? 1 : 0
        default: return nil
        }
    }

    package static func truth(_ v: CmsJSON?) -> Bool {
        switch v {
        case .bool(let b)?: return b
        case .number(let n)?: return n != 0
        case .string(let s)?: return ["true", "1", "yes"].contains(s.lowercased())
        default: return false
        }
    }
}
