import Foundation
import RipulCmsCore

// MARK: - Screen Element Parser (device_inspect_screen / device_query_elements / device_screen_audit)

/// Parsed representation of `device_inspect_screen` / `device_query_elements` / `device_screen_audit` output.
struct NativeScreenElements: Equatable {
    struct Element: Equatable, Identifiable {
        let id: String
        let handle: String
        let role: String
        let roleBucket: String
        let className: String
        let text: String
        let identifier: String
        let frame: String
        let extra: [String]

        var primaryLabel: String {
            if !text.isEmpty { return text }
            if !identifier.isEmpty { return "#\(identifier)" }
            return className.isEmpty ? handle : className
        }

        var searchableText: String {
            [handle, role, className, text, identifier, frame, extra.joined(separator: " ")]
                .joined(separator: " ")
                .lowercased()
        }
    }

    struct AuditCount: Equatable {
        let label: String
        let count: Int
    }

    let deviceLabel: String
    let screenSize: String
    let elementCountText: String
    let viewControllers: String
    let auditCounts: [AuditCount]
    let elements: [Element]

    var roleBuckets: [String] {
        let order = ["button", "field", "label", "control", "other"]
        let present = Set(elements.map(\.roleBucket))
        return order.filter { present.contains($0) }
    }

    func matching(query: String, roleFilter: String?) -> [Element] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return elements.filter { el in
            if let roleFilter, !roleFilter.isEmpty, el.roleBucket != roleFilter {
                return false
            }
            if !trimmed.isEmpty, !el.searchableText.contains(trimmed) {
                return false
            }
            return true
        }
    }

    func copyText(query: String, roleFilter: String?) -> String {
        let items = matching(query: query, roleFilter: roleFilter)
        var lines: [String] = []
        let headerParts = [deviceLabel, screenSize, viewControllers].filter { !$0.isEmpty }
        if !headerParts.isEmpty {
            lines.append(headerParts.joined(separator: " · "))
        }
        for el in items {
            var parts: [String] = []
            if !el.handle.isEmpty { parts.append(el.handle) }
            if !el.role.isEmpty { parts.append(el.role) } else if !el.className.isEmpty { parts.append(el.className) }
            if !el.text.isEmpty { parts.append("\"\(el.text)\"") }
            if !el.identifier.isEmpty { parts.append("#\(el.identifier)") }
            if !el.frame.isEmpty { parts.append(el.frame) }
            lines.append(parts.joined(separator: " "))
        }
        return lines.joined(separator: "\n")
    }

    init(
        deviceLabel: String,
        screenSize: String,
        elementCountText: String,
        viewControllers: String,
        auditCounts: [AuditCount],
        elements: [Element]
    ) {
        self.deviceLabel = deviceLabel
        self.screenSize = screenSize
        self.elementCountText = elementCountText
        self.viewControllers = viewControllers
        self.auditCounts = auditCounts
        self.elements = elements
    }

    init?(_ output: CmsJSON?) {
        guard let output else { return nil }
        if let text = output.stringValue, let parsed = Self.parseCompactText(text) {
            self = parsed
            return
        }
        if let obj = output.objectValue {
            if let text = obj.string("text") ?? obj.string("output") ?? obj.string("tree"),
               let parsed = Self.parseCompactText(text) {
                self = parsed
                return
            }
            if let parsed = Self.parseStructuredJSON(obj) {
                self = parsed
                return
            }
        }
        return nil
    }

    private static func parseCompactText(_ raw: String) -> NativeScreenElements? {
        let lines = raw.components(separatedBy: .newlines)
        guard let firstNonEmpty = lines.first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
            return nil
        }
        var deviceLabel = ""
        var screenSize = ""
        var countText = ""
        var vcs = ""
        if firstNonEmpty.hasPrefix("inspect_screen") || firstNonEmpty.contains("elements") {
            let segments = firstNonEmpty.components(separatedBy: " · ")
            for seg in segments {
                let s = seg.trimmingCharacters(in: .whitespaces)
                if s.hasPrefix("device=") {
                    if let open = s.firstIndex(of: "("), let close = s.lastIndex(of: ")"), open < close {
                        deviceLabel = String(s[s.index(after: open)..<close])
                    } else {
                        deviceLabel = String(s.dropFirst("device=".count))
                    }
                } else if s.hasPrefix("screen ") {
                    screenSize = String(s.dropFirst("screen ".count)).replacingOccurrences(of: "x", with: "×")
                } else if s.contains("element") {
                    countText = s
                } else if s.hasPrefix("vc:") {
                    vcs = String(s.dropFirst("vc:".count)).trimmingCharacters(in: .whitespaces)
                }
            }
        }
        var parsedElements: [Element] = []
        let lineRegex = try? NSRegularExpression(pattern: #"^(e\d+)\s+(\S+)(.*)$"#)
        let quotedRegex = try? NSRegularExpression(pattern: #""((?:[^"\\]|\\.)*)""#)
        let idRegex = try? NSRegularExpression(pattern: #"(?:^|\s)#([^\s"]+)"#)
        let frameRegex = try? NSRegularExpression(pattern: #"@(-?\d+(?:\.\d+)?,-?\d+(?:\.\d+)?)\s+(\d+(?:\.\d+)?x\d+(?:\.\d+)?)"#)

        for (idx, rawLine) in lines.enumerated() {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty,
                  !line.hasPrefix("inspect_screen"),
                  !line.hasPrefix("format:") else { continue }
            let ns = line as NSString
            guard let m = lineRegex?.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { continue }
            let handle = ns.substring(with: m.range(at: 1))
            let typeOrRole = ns.substring(with: m.range(at: 2))
            let tail = ns.substring(with: m.range(at: 3)).trimmingCharacters(in: .whitespaces)
            let tailNs = tail as NSString
            let tailFull = NSRange(location: 0, length: tailNs.length)

            var labelText = ""
            if let qm = quotedRegex?.firstMatch(in: tail, range: tailFull) {
                labelText = tailNs.substring(with: qm.range(at: 1))
                    .replacingOccurrences(of: "\\\"", with: "\"")
                    .replacingOccurrences(of: "\\n", with: " ")
            }
            var elemId = ""
            if let im = idRegex?.firstMatch(in: tail, range: tailFull) {
                elemId = tailNs.substring(with: im.range(at: 1))
            }
            var frameStr = ""
            if let fm = frameRegex?.firstMatch(in: tail, range: tailFull) {
                let origin = tailNs.substring(with: fm.range(at: 1))
                let size = tailNs.substring(with: fm.range(at: 2)).replacingOccurrences(of: "x", with: "×")
                frameStr = "@\(origin) · \(size)"
            }
            var extras: [String] = []
            for token in tail.split(separator: " ") where token.contains("=") && !token.hasPrefix("\"") {
                extras.append(String(token))
            }
            let bucket = classifyRole(role: typeOrRole, className: typeOrRole)
            let isGenericRole = ["button", "field", "label", "control", "image", "cell", "switch", "scroll", "text", "link"].contains(typeOrRole.lowercased())
            parsedElements.append(Element(
                id: "\(handle)-\(idx)",
                handle: handle,
                role: isGenericRole ? typeOrRole.lowercased() : "",
                roleBucket: bucket,
                className: isGenericRole ? "" : typeOrRole,
                text: labelText,
                identifier: elemId,
                frame: frameStr,
                extra: extras
            ))
        }
        guard !parsedElements.isEmpty || !screenSize.isEmpty || !countText.isEmpty else { return nil }
        return NativeScreenElements(
            deviceLabel: deviceLabel,
            screenSize: screenSize,
            elementCountText: countText.isEmpty ? "\(parsedElements.count) elements" : countText,
            viewControllers: vcs,
            auditCounts: [],
            elements: parsedElements
        )
    }

    private static func parseStructuredJSON(_ obj: [String: CmsJSON]) -> NativeScreenElements? {
        let deviceLabel = obj.string("_deviceLabel") ?? obj.string("device") ?? ""
        var screenSize = ""
        if let scr = obj["screen"]?.objectValue, let w = scr.double("w"), let h = scr.double("h") {
            screenSize = "\(Int(w))×\(Int(h))"
        }
        var auditCounts: [AuditCount] = []
        for (key, label) in [("explicit", "Explicit"), ("auto", "Auto"), ("anonymous", "Anonymous")] {
            if let n = obj.double(key) {
                auditCounts.append(AuditCount(label: label, count: Int(n)))
            }
        }
        let rawList = obj["elements"]?.toolArray ?? obj["items"]?.toolArray ?? obj["matches"]?.toolArray
        guard let rawList, !rawList.isEmpty || !auditCounts.isEmpty else { return nil }
        var elements: [Element] = []
        for (idx, item) in rawList.enumerated() {
            guard let eo = item.objectValue else { continue }
            let handle = eo.string("handle") ?? (auditCounts.isEmpty ? "e\(idx + 1)" : (eo.string("bucket") ?? ""))
            let role = eo.string("role") ?? eo.string("bucket") ?? ""
            let cls = eo.string("class") ?? eo.string("className") ?? ""
            let text = eo.string("text") ?? eo.string("label") ?? eo.string("title") ?? ""
            let ident = eo.string("id") ?? eo.string("identifier") ?? eo.string("identity") ?? ""
            let cleanIdent = ident == "—" ? "" : ident
            var frameStr = ""
            if let f = eo["frame"]?.objectValue,
               let x = f.double("x"), let y = f.double("y"),
               let w = f.double("w") ?? f.double("width"),
               let h = f.double("h") ?? f.double("height") {
                frameStr = "@\(Int(x.rounded())),\(Int(y.rounded())) · \(Int(w.rounded()))×\(Int(h.rounded()))"
            }
            var extras: [String] = []
            if let val = eo.string("value"), !val.isEmpty { extras.append("value=\(val)") }
            if let state = eo.string("state"), !state.isEmpty { extras.append(state) }
            elements.append(Element(
                id: "el-\(idx)",
                handle: handle,
                role: role,
                roleBucket: classifyRole(role: role, className: cls),
                className: cls,
                text: text,
                identifier: cleanIdent,
                frame: frameStr,
                extra: extras
            ))
        }
        return NativeScreenElements(
            deviceLabel: deviceLabel,
            screenSize: screenSize,
            elementCountText: "\(elements.count) \(elements.count == 1 ? "element" : "elements")",
            viewControllers: obj.string("viewController") ?? obj.string("vc") ?? "",
            auditCounts: auditCounts,
            elements: elements
        )
    }

    static func classifyRole(role: String, className: String) -> String {
        let r = role.lowercased()
        let c = className.lowercased()
        if r == "button" || r == "link" || c.contains("button") || c.contains("barbutton") { return "button" }
        if r == "field" || r == "textfield" || r == "searchfield" || c.contains("textfield") || c.contains("textview") || c.contains("searchbar") { return "field" }
        if r == "label" || r == "text" || c.contains("label") || c.contains("statictext") { return "label" }
        if r == "control" || r == "switch" || r == "slider" || r == "picker" || c.contains("switch") || c.contains("picker") || c.contains("slider") || c.contains("segmented") { return "control" }
        return "other"
    }

    static func bucketTitle(_ bucket: String) -> String {
        switch bucket {
        case "button": return "Buttons"
        case "field": return "Fields"
        case "label": return "Labels"
        case "control": return "Controls"
        default: return "Other"
        }
    }

    static func bucketColor(_ bucket: String) -> String {
        switch bucket {
        case "button": return "primary"
        case "field": return "blue"
        case "label": return "mutedText"
        case "control": return "purple"
        default: return "mutedText"
        }
    }
}

// MARK: - Top 10 Generic-Fallback + Bonus CMS Tool Renderers

extension ToolCallDetailsCmsHostDataBuilder {

    // MARK: 1. Device Action (tap, touch, wait, open URL, type, set value, swipe, scroll, app lifecycle)

    static func appendDeviceActionRows(
        content: NativeToolContent,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        let name = NativeToolRendererKind.normalizedName(content.call.rendererName ?? content.call.toolName)
        let outObj = content.output?.objectValue ?? [:]
        let deviceLabel = outObj.string("_deviceLabel") ?? content.string("device").nilIfEmpty ?? content.string("simulator").nilIfEmpty ?? ""

        let failed = outObj.bool("success") == false || outObj.bool("ok") == false || outObj.string("error") != nil
        let succeeded = outObj.bool("success") == true || outObj.bool("ok") == true || outObj.bool("released") == true

        var badges: [(String, String, String, String)] = []
        if failed {
            badges.append(("Failed", "error", "xmark.circle.fill", "cancel"))
        } else if succeeded {
            let label: String = {
                if outObj.bool("released") == true { return "Released" }
                if let delivered = outObj.string("delivered"), !delivered.isEmpty { return "Delivered \(delivered)" }
                if let st = outObj.string("state"), !st.isEmpty { return st.capitalized }
                return "Succeeded"
            }()
            badges.append((label, "success", "checkmark.circle.fill", "check_circle"))
        }
        if let waited = outObj.double("waited"), waited.isFinite {
            let ms = Int((waited * 1000).rounded())
            badges.append((ms < 1000 ? "Waited \(ms) ms" : String(format: "Waited %.1fs", waited), "mutedText", "clock", "schedule"))
        }
        if let via = outObj.string("via"), !via.isEmpty {
            badges.append((via, "mutedText", "bolt", "bolt"))
        }

        let summary = NativeToolSummary(content.call)
        let actionTitle = [summary.title, summary.subtitle].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        rows.append(makeEntityHeaderRow(
            id: "\(id):da:head",
            callId: id,
            eyebrow: deviceLabel,
            title: actionTitle.isEmpty ? ToolValue.title(name) : actionTitle,
            subtitle: content.string("url").nilIfEmpty ?? "",
            subtitleIsCode: !content.string("url").isEmpty,
            iconSf: summary.symbol,
            iconColor: failed ? "error" : "primary",
            badges: badges,
            testId: "NativeTool.deviceAction"
        ))

        if let err = outObj.string("error"), !err.isEmpty {
            rows.append(makeBannerRow(
                id: "\(id):da:error",
                callId: id,
                title: "Action failed",
                subtitle: err,
                color: "error",
                iconSf: "exclamationmark.triangle.fill"
            ))
        }

        // Inline matched element card (from output.element or output.under)
        if let elem = outObj["element"]?.objectValue ?? outObj["under"]?.objectValue {
            let elemId = elem.string("id") ?? ""
            let elemText = elem.string("text") ?? ""
            let role = elem.string("role") ?? ""
            let rawClass = elem.string("class") ?? ""
            let shortClass = simplifySwiftUIClassName(rawClass)
            let frameText: String = {
                if let f = elem["frame"]?.objectValue,
                   let x = f.double("x"), let y = f.double("y"),
                   let w = f.double("w") ?? f.double("width"),
                   let h = f.double("h") ?? f.double("height") {
                    return "@\(Int(x.rounded())),\(Int(y.rounded())) · \(Int(w.rounded()))×\(Int(h.rounded()))"
                }
                return ""
            }()
            var tags: [(String, String)] = []
            if !elemId.isEmpty { tags.append(("#\(elemId)", "primary")) }
            if !shortClass.isEmpty && shortClass != elemText { tags.append((shortClass, "mutedText")) }
            let primary = !elemText.isEmpty ? "\"\(elemText)\"" : (!elemId.isEmpty ? "#\(elemId)" : shortClass)
            rows.append(makeItemRow(
                id: "\(id):da:element",
                callId: id,
                sectionTitle: outObj["element"] != nil ? "Target element" : "Hit view",
                title: primary.isEmpty ? "UI element" : primary,
                metaText: frameText,
                badgeText: role.isEmpty ? "" : role.capitalized,
                badgeColor: "blue",
                iconSf: "viewfinder",
                iconColor: "primary",
                tags: tags
            ))
        }

        // Meaningful action parameters & results grid
        var pairs: [(String, String, Bool)] = []
        if let action = content.string("action").nilIfEmpty ?? outObj.string("action") {
            pairs.append(("Action", action, false))
        }
        if let fromPt = outObj["from"]?.objectValue ?? outObj["point"]?.objectValue,
           let x = fromPt.double("x"), let y = fromPt.double("y") {
            pairs.append(("From", "(\(Int(x.rounded())), \(Int(y.rounded())))", true))
        } else if let x = content.args.double("x"), let y = content.args.double("y") {
            pairs.append(("Point", "(\(Int(x.rounded())), \(Int(y.rounded())))", true))
        }
        if let toPt = outObj["to"]?.objectValue, let x = toPt.double("x"), let y = toPt.double("y") {
            pairs.append(("To", "(\(Int(x.rounded())), \(Int(y.rounded())))", true))
        } else if let tx = content.args.double("toX"), let ty = content.args.double("toY") {
            pairs.append(("To", "(\(Int(tx.rounded())), \(Int(ty.rounded())))", true))
        }
        if let dir = content.string("direction").nilIfEmpty {
            pairs.append(("Direction", dir, false))
        }
        if let amount = content.args.double("amount") ?? content.args.double("distance") {
            pairs.append(("Distance", "\(Int(amount.rounded())) pt", true))
        }
        if let dur = content.args.double("duration") {
            pairs.append(("Duration", String(format: "%.2fs", dur), true))
        }
        if let typed = content.string("text").nilIfEmpty, name.contains("type") {
            pairs.append(("Typed text", typed, true))
        }
        if let setVal = outObj.string("set") ?? content.string("value").nilIfEmpty {
            pairs.append(("Value", setVal, true))
        }
        if let bundle = content.string("bundleId").nilIfEmpty ?? outObj.string("bundle") {
            pairs.append(("Bundle ID", bundle, true))
        }
        if let pid = outObj.double("pid") {
            pairs.append(("PID", "\(Int(pid))", true))
        }
        if let opened = outObj["opened"]?.toolArray, !opened.isEmpty {
            pairs.append(("Opened", opened.map(\.displayString).joined(separator: ", "), true))
        }
        if let stack = outObj["stack"]?.toolArray, !stack.isEmpty {
            pairs.append(("Stack", stack.map(\.displayString).joined(separator: " → "), true))
        }
        if !pairs.isEmpty {
            appendKvGridChunks(idPrefix: "\(id):da:kv", callId: id, title: "Action details", pairs: pairs, into: &rows)
        }

        // Plain-text error or unexpected non-object output
        if content.output != nil, content.output?.objectValue == nil {
            appendResultRows(content: content, title: "Result", textSyntax: nil, state: state, into: &rows)
        }

        // Tuck noisy plumbing (_device*, _simulator*, stamp, trace, matched) into Diagnostics disclosure
        let plumbingKeys: Set<String> = ["_device", "_deviceLabel", "_simulator", "_simulatorMachine", "stamp", "trace", "matched"]
        let diagFields = outObj.filter { plumbingKeys.contains($0.key) || $0.key.hasPrefix("_") }
        if !diagFields.isEmpty {
            appendParametersDisclosure(
                idPrefix: "\(id):da:diag",
                callId: id,
                args: diagFields,
                title: "Diagnostics",
                state: state,
                into: &rows
            )
        }
    }

    private static func simplifySwiftUIClassName(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        if let angle = raw.firstIndex(of: "<"), raw.count > 36 {
            return String(raw[..<angle])
        }
        return raw
    }

    // MARK: 2. Screen Inspect (device_inspect_screen / device_screen_audit / device_query_elements)

    static func appendScreenInspectRows(
        content: NativeToolContent,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        guard let screen = NativeScreenElements(content.output) else {
            appendParametersDisclosure(idPrefix: "\(id):si:params", callId: id, args: content.args, state: state, into: &rows)
            appendResultRows(content: content, title: "Screen", textSyntax: nil, state: state, into: &rows)
            return
        }

        var badges: [(String, String, String, String)] = []
        if !screen.screenSize.isEmpty { badges.append((screen.screenSize, "blue", "iphone", "smartphone")) }
        if !screen.elementCountText.isEmpty { badges.append((screen.elementCountText, "mutedText", "rectangle.3.group.bubble", "view_quilt")) }
        for item in screen.auditCounts {
            badges.append(("\(item.label): \(item.count)", item.label == "Anonymous" && item.count > 0 ? "warning" : "mutedText", "", ""))
        }

        let query = state.searchQueries[id] ?? ""
        let rawFilter = state.activeFilters[id] ?? ""
        let roleFilter = rawFilter.isEmpty ? nil : rawFilter
        let matched = screen.matching(query: query, roleFilter: roleFilter)

        if !screen.deviceLabel.isEmpty || !screen.viewControllers.isEmpty || !badges.isEmpty {
            rows.append(makeEntityHeaderRow(
                id: "\(id):si:head",
                callId: id,
                eyebrow: screen.deviceLabel,
                title: screen.viewControllers.isEmpty ? "Screen hierarchy" : screen.viewControllers,
                iconSf: "rectangle.3.group.bubble",
                iconColor: "primary",
                badges: badges,
                testId: "NativeTool.screenInspect.header"
            ))
        }

        var filters: [CmsJSON] = [
            makeFilterPill(callId: id, id: "all", label: "All", count: "\(screen.elements.count)", value: "", selected: roleFilter == nil, color: "primary", testId: "NativeTool.screenInspect.role.all")
        ]
        for bucket in screen.roleBuckets {
            let cnt = screen.elements.filter { $0.roleBucket == bucket }.count
            filters.append(makeFilterPill(
                callId: id,
                id: bucket,
                label: NativeScreenElements.bucketTitle(bucket),
                count: "\(cnt)",
                value: bucket,
                selected: roleFilter == bucket,
                color: NativeScreenElements.bucketColor(bucket),
                testId: "NativeTool.screenInspect.role.\(bucket)"
            ))
        }

        let copied = state.copiedKeys.contains("\(id):screenInspect")
        rows.append([
            "id": .string("\(id):si:toolbar"),
            "callId": .string(id),
            "rowKind": .string("searchToolbar"),
            "iconSf": .string("rectangle.3.group.bubble"),
            "iconMaterial": .string("view_quilt"),
            "title": .string("Elements"),
            "summaryText": .string(screen.elementCountText),
            "summaryTestId": .string("NativeTool.screenInspect.summary"),
            "placeholder": .string("Filter by text, #id, handle, or role"),
            "searchQuery": .string(query),
            "searchTestId": .string("NativeTool.screenInspect.search"),
            "filters": .array(filters),
            "matchText": .string("\(matched.count) matching \(matched.count == 1 ? "element" : "elements")"),
            "matchTestId": .string("NativeTool.screenInspect.matchCount"),
            "hasSort": .string("false"),
            "newestFirst": .string("true"),
            "orderLabel": .string(""),
            "sortTestId": .string(""),
            "hasCopy": .string("true"),
            "copyKey": .string("screenInspect"),
            "copyDisabled": .string(matched.isEmpty ? "true" : "false"),
            "copyIconSf": .string(copied ? "checkmark" : "doc.on.doc"),
            "copyIconMaterial": .string(copied ? "check" : "content_copy"),
            "copyLabel": .string(copied ? "Copied" : "Copy"),
            "copyTestId": .string("NativeTool.screenInspect.copy"),
        ])

        if matched.isEmpty {
            rows.append(makeBannerRow(
                id: "\(id):si:empty",
                callId: id,
                title: screen.elements.isEmpty ? "No elements captured" : "No matching elements",
                subtitle: screen.elements.isEmpty ? "" : "Try another search term or role filter.",
                color: "mutedText",
                iconSf: "text.magnifyingglass"
            ))
            if !screen.elements.isEmpty {
                rows.append(makeActionButtonRow(
                    id: "\(id):si:reset",
                    callId: id,
                    title: "Clear filters",
                    iconSf: "arrow.counterclockwise",
                    color: "primary",
                    hostAction: "toolCalls.resetFilter"
                ))
            }
        } else {
            let limit = state.visibleLimits["\(id):screenInspect"] ?? 60
            for el in matched.prefix(limit) {
                var tags: [(String, String)] = []
                if !el.identifier.isEmpty && el.primaryLabel != "#\(el.identifier)" {
                    tags.append(("#\(el.identifier)", "primary"))
                }
                if !el.className.isEmpty && el.primaryLabel != el.className {
                    tags.append((simplifySwiftUIClassName(el.className), "mutedText"))
                }
                for extra in el.extra.prefix(3) {
                    tags.append((extra, "mutedText"))
                }
                rows.append(makeItemRow(
                    id: "\(id):si:el:\(el.id)",
                    callId: id,
                    title: el.primaryLabel,
                    metaText: el.frame,
                    badgeText: el.role.isEmpty ? "" : el.role.capitalized,
                    badgeColor: NativeScreenElements.bucketColor(el.roleBucket),
                    pillText: el.handle,
                    pillColor: el.roleBucket == "button" ? "primary" : "mutedText",
                    tags: tags
                ))
            }
            if matched.count > limit {
                rows.append(makeActionButtonRow(
                    id: "\(id):si:more",
                    callId: id,
                    title: "Show more elements (\(matched.count - limit) remaining)",
                    iconSf: "ellipsis.circle",
                    color: "primary",
                    hostAction: "toolCalls.showMore",
                    actionKey: "\(id):screenInspect",
                    actionValue: "\(limit + 100)"
                ))
            }
        }

        appendParametersDisclosure(
            idPrefix: "\(id):si:params",
            callId: id,
            args: content.args,
            excluding: ["_device", "_deviceLabel", "toolSummary"],
            state: state,
            into: &rows
        )
    }

    // MARK: 3. Milestone (milestone / read_milestones)

    static func appendMilestoneRows(
        content: NativeToolContent,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        let name = NativeToolRendererKind.normalizedName(content.call.rendererName ?? content.call.toolName)

        if name == "read_milestones" {
            if let agents = content.output?.objectValue?["agents"]?.toolArray {
                for (aIdx, agentVal) in agents.enumerated() {
                    let ao = agentVal.objectValue ?? [:]
                    let goal = ao.string("goal") ?? ao.string("agentId") ?? "Agent"
                    let count = ao.double("milestoneCount").map { "\(Int($0)) milestones" } ?? ""
                    var badges: [(String, String, String, String)] = []
                    if !count.isEmpty { badges.append((count, "primary", "flag.checkered", "flag")) }
                    if let last = ao.string("lastActive") { badges.append((shortDate(last), "mutedText", "clock", "schedule")) }
                    rows.append(makeEntityHeaderRow(
                        id: "\(id):ms:ag:\(aIdx)",
                        callId: id,
                        eyebrow: ao.string("agentId") ?? "",
                        title: goal,
                        iconSf: "flag.checkered",
                        iconColor: "primary",
                        badges: badges
                    ))
                    let list = ao["milestones"]?.toolArray ?? []
                    for (mIdx, mVal) in list.prefix(30).enumerated() {
                        let mo = mVal.objectValue ?? [:]
                        let kind = mo.string("kind") ?? "delivered"
                        rows.append(makeItemRow(
                            id: "\(id):ms:ag:\(aIdx):m:\(mIdx)",
                            callId: id,
                            title: mo.string("title") ?? "Milestone",
                            subtitle: mo.string("at").map { shortDate($0) } ?? "",
                            bodyText: mo.string("detail") ?? "",
                            badgeText: kind.capitalized,
                            badgeColor: kind == "decided" ? "blue" : "success",
                            iconSf: kind == "decided" ? "checkmark.seal.fill" : "flag.checkered",
                            iconColor: kind == "decided" ? "blue" : "success"
                        ))
                    }
                }
                appendParametersDisclosure(idPrefix: "\(id):ms:params", callId: id, args: content.args, excluding: ["toolSummary"], title: "Details", state: state, into: &rows)
                return
            }
            appendResultRows(content: content, title: "Milestones", textSyntax: nil, state: state, into: &rows)
            return
        }

        let title = content.string("title")
        let detail = content.string("detail")
        let goal = content.string("goal")
        let composerGoal = content.string("composerGoal")
        let kind = content.string("kind").nilIfEmpty ?? "delivered"
        let msId = content.string("id").nilIfEmpty ?? extractToken(prefix: "ms_", from: ToolValue.plainText(content.output))

        if !title.isEmpty {
            var badges: [(String, String, String, String)] = [
                (kind.capitalized, kind == "decided" ? "blue" : "success", kind == "decided" ? "checkmark.seal.fill" : "flag.checkered", kind == "decided" ? "verified" : "flag")
            ]
            if let msId { badges.append((msId, "mutedText", "", "")) }
            rows.append(makeEntityHeaderRow(
                id: "\(id):ms:head",
                callId: id,
                eyebrow: content.string("id").isEmpty ? "Milestone recorded" : "Milestone amended",
                title: title,
                iconSf: "flag.checkered",
                iconColor: kind == "decided" ? "blue" : "success",
                badges: badges,
                testId: "NativeTool.milestone"
            ))
            if !detail.isEmpty {
                rows.append(makeMarkdownRow(id: "\(id):ms:detail", callId: id, title: "Details", content: detail, foldMode: "short"))
            }
        }

        if !goal.isEmpty || !composerGoal.isEmpty {
            rows.append(makeBannerRow(
                id: "\(id):ms:goal",
                callId: id,
                title: goal.isEmpty ? composerGoal : goal,
                subtitle: !goal.isEmpty && !composerGoal.isEmpty ? "Status bar: \(composerGoal)" : "",
                color: "primary",
                iconSf: "target",
                badgeText: !composerGoal.isEmpty ? composerGoal : "Goal",
                badgeColor: "primary",
                testId: title.isEmpty ? "NativeTool.milestone" : ""
            ))
        }

        if title.isEmpty && goal.isEmpty && composerGoal.isEmpty {
            appendResultRows(content: content, title: "Milestones", textSyntax: nil, state: state, into: &rows)
        }
    }

    // MARK: 4. Observation (observation / read_observations)

    static func appendObservationRows(
        content: NativeToolContent,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        let name = NativeToolRendererKind.normalizedName(content.call.rendererName ?? content.call.toolName)

        if name == "read_observations" {
            let q = content.string("query")
            if !q.isEmpty {
                rows.append(makeEntityHeaderRow(id: "\(id):obs:q", callId: id, eyebrow: "Search observations", title: q, iconSf: "magnifyingglass", iconColor: "primary"))
            }
            if let list = content.output?.objectValue?["observations"]?.toolArray {
                for (idx, item) in list.prefix(40).enumerated() {
                    let o = item.objectValue ?? [:]
                    let sev = o.string("severity") ?? "medium"
                    let st = o.string("status") ?? "open"
                    var tags: [(String, String)] = []
                    if let cat = o.string("category") { tags.append((cat, "mutedText")) }
                    if let kind = o.string("kind") { tags.append((kind, "mutedText")) }
                    if let oid = o.string("id") { tags.append((oid, "mutedText")) }
                    rows.append(makeItemRow(
                        id: "\(id):obs:list:\(idx)",
                        callId: id,
                        sectionTitle: idx == 0 ? "Observations (\(list.count))" : "",
                        title: o.string("title") ?? o.string("id") ?? "Observation",
                        subtitle: st.capitalized,
                        bodyText: o.string("detail") ?? "",
                        badgeText: sev.capitalized,
                        badgeColor: severityColor(sev),
                        iconSf: st == "done" ? "checkmark.circle.fill" : "eye",
                        iconColor: st == "done" ? "success" : severityColor(sev),
                        tags: tags
                    ))
                }
                return
            }
            if let text = ToolValue.plainText(content.output), !text.isEmpty {
                rows.append(makeBannerRow(id: "\(id):obs:res", callId: id, title: text, color: "mutedText", iconSf: "eye"))
            } else {
                appendResultRows(content: content, title: "Observations", textSyntax: nil, state: state, into: &rows)
            }
            return
        }

        let obsTitle = content.string("title")
        let obsId = content.string("id").nilIfEmpty ?? extractToken(prefix: "obs_", from: ToolValue.plainText(content.output))
        let severity = content.string("severity")
        let category = content.string("category")
        let kind = content.string("kind")
        let status = content.string("status")
        let detail = content.string("detail")
        let resolution = content.string("resolution")

        var badges: [(String, String, String, String)] = []
        if !severity.isEmpty { badges.append((severity.capitalized, severityColor(severity), "", "")) }
        if !status.isEmpty {
            let stColor = status == "done" ? "success" : status == "doing" ? "blue" : "warning"
            badges.append((status.capitalized, stColor, status == "done" ? "checkmark.circle.fill" : "", ""))
        }
        if !category.isEmpty { badges.append((category, "mutedText", "", "")) }
        if !kind.isEmpty { badges.append((kind, "mutedText", "", "")) }
        if let obsId { badges.append((obsId, "mutedText", "", "")) }

        if !obsTitle.isEmpty || obsId != nil || !status.isEmpty {
            let headerTitle = !obsTitle.isEmpty ? obsTitle : (status == "done" ? "Resolved observation" : status == "doing" ? "Claimed observation" : (obsId ?? "Observation"))
            rows.append(makeEntityHeaderRow(
                id: "\(id):obs:head",
                callId: id,
                eyebrow: status == "done" ? "Observation resolved" : (content.string("id").isEmpty ? "Recorded observation" : "Updated observation"),
                title: headerTitle,
                iconSf: status == "done" ? "checkmark.circle.fill" : "eye",
                iconColor: status == "done" ? "success" : severityColor(severity),
                badges: badges,
                testId: "NativeTool.observation"
            ))
            if !detail.isEmpty {
                rows.append(makeMarkdownRow(id: "\(id):obs:detail", callId: id, title: "Detail", content: detail, foldMode: "short"))
            }
            if !resolution.isEmpty {
                rows.append(makeMarkdownRow(id: "\(id):obs:resolution", callId: id, title: "Resolution", content: resolution, foldMode: "short"))
            }
            appendParametersDisclosure(
                idPrefix: "\(id):obs:other",
                callId: id,
                args: content.args,
                excluding: ["title", "id", "severity", "category", "kind", "status", "detail", "resolution", "toolSummary"],
                title: "Other fields",
                state: state,
                into: &rows
            )
        } else {
            appendResultRows(content: content, title: "Observations", textSyntax: nil, state: state, into: &rows)
        }
    }

    // MARK: 5. Schedule (ripul_schedule / schedule / schedule_report)

    static func appendScheduleRows(
        content: NativeToolContent,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        let name = NativeToolRendererKind.normalizedName(content.call.rendererName ?? content.call.toolName)

        if name == "schedule_report" {
            let outcome = content.string("outcome").lowercased()
            let (label, color, sf): (String, String, String) = {
                switch outcome {
                case "found": return ("Found · Pushed", "primary", "bell.badge")
                case "failed", "error": return ("Failed · Pushed", "error", "exclamationmark.triangle.fill")
                case "quiet": return ("Quiet · History only", "mutedText", "checkmark.circle")
                default: return (outcome.isEmpty ? "Scheduled run report" : outcome.capitalized, "mutedText", "clock.badge.checkmark")
                }
            }()
            rows.append(makeBannerRow(
                id: "\(id):sch:outcome",
                callId: id,
                title: label,
                subtitle: ToolValue.plainText(content.output) ?? "",
                color: color,
                iconSf: sf,
                testId: "NativeTool.scheduleReport"
            ))
            let summary = content.string("summary")
            if !summary.isEmpty {
                rows.append(makeMarkdownRow(id: "\(id):sch:summary", callId: id, title: "Summary", content: summary, foldMode: "none"))
            }
            let handoff = content.string("handoff", "note", "handoffNote")
            if !handoff.isEmpty {
                let key = "\(id):sch:handoff"
                let open = state.expandedSubKeys.contains(key)
                rows.append(makeDisclosureHeaderRow(id: "\(id):sch:handoffToggle", callId: id, subKey: key, title: "Handoff note", isExpanded: open))
                if open {
                    rows.append(makeMarkdownRow(id: "\(id):sch:handoffBody", callId: id, content: handoff, foldMode: "none"))
                }
            }
            return
        }

        // ripul_schedule / schedule
        let prompt = content.string("message", "Prompt", "prompt")
        let cadence: String = {
            if let v = content.string("in").nilIfEmpty { return "In \(v)" }
            if let v = content.string("at").nilIfEmpty { return "At \(v)" }
            if let v = content.string("every").nilIfEmpty { return "Every \(v)" }
            if let v = content.string("cron", "CronExpression").nilIfEmpty { return "Cron: \(v)" }
            if let s = content.args.double("DurationSeconds") { return "In \(Int(s))s" }
            return ""
        }()
        let schId = content.string("id").nilIfEmpty ?? extractToken(prefix: "sch_", from: ToolValue.plainText(content.output))
        var badges: [(String, String, String, String)] = []
        if !cadence.isEmpty { badges.append((cadence, "primary", "clock", "schedule")) }
        if content.args.bool("IsDaemon") == true { badges.append(("Daemon", "blue", "", "")) }
        if content.args.bool("ExactTiming") == true { badges.append(("Exact", "warning", "", "")) }
        if let schId { badges.append((schId, "mutedText", "", "")) }

        if !prompt.isEmpty || !cadence.isEmpty {
            let title = content.string("name", "title").nilIfEmpty ?? (cadence.isEmpty ? "Schedule" : "Scheduled wake-up · \(cadence)")
            rows.append(makeEntityHeaderRow(
                id: "\(id):sch:head",
                callId: id,
                title: title,
                iconSf: "clock.badge.checkmark",
                iconColor: "primary",
                badges: badges,
                testId: "NativeTool.schedule"
            ))
            if !prompt.isEmpty {
                rows.append(makeMarkdownRow(id: "\(id):sch:prompt", callId: id, title: "Scheduled instructions", content: prompt, foldMode: "short"))
            }
            if let outText = ToolValue.plainText(content.output), !outText.isEmpty {
                let firstLine = outText.components(separatedBy: .newlines).first ?? outText
                rows.append(makeBannerRow(id: "\(id):sch:out", callId: id, title: firstLine, color: "success", iconSf: "checkmark.circle"))
            }
        } else {
            appendResultRows(content: content, title: "Schedules", textSyntax: nil, state: state, into: &rows)
        }
    }

    // MARK: 6. Tools Discovery (find_tools / ToolSearch / discover_artefacts / iphone_inspect / device_list_targets)

    static func appendToolsRows(
        content: NativeToolContent,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        let query = content.string("query", "search")
        let requestedNames = content.args["names"]?.toolArray?.map(\.displayString) ?? []

        if !query.isEmpty || !requestedNames.isEmpty {
            let title = !query.isEmpty ? query : requestedNames.joined(separator: ", ")
            rows.append(makeEntityHeaderRow(
                id: "\(id):tools:q",
                callId: id,
                eyebrow: !requestedNames.isEmpty ? "Fetch tool schemas" : "Tool search",
                title: title,
                iconSf: "magnifyingglass",
                iconColor: "primary",
                testId: "NativeTool.tools.query"
            ))
        }

        let outObj = content.output?.objectValue

        // 1) discover_artefacts
        if let artefacts = outObj?["artefacts"]?.toolArray {
            for (idx, item) in artefacts.prefix(30).enumerated() {
                let ao = item.objectValue ?? [:]
                let surfaces = ao["availableSurfaces"]?.toolArray?.map(\.displayString) ?? []
                var tags = surfaces.map { ($0, "blue") }
                if let aid = ao.string("id") ?? ao.string("artefactId") { tags.append((aid, "mutedText")) }
                rows.append(makeItemRow(
                    id: "\(id):tools:art:\(idx)",
                    callId: id,
                    sectionTitle: idx == 0 ? "Artefacts (\(artefacts.count))" : "",
                    title: ao.string("name") ?? ao.string("title") ?? ao.string("id") ?? "Artefact",
                    bodyText: ao.string("description") ?? "",
                    badgeText: ao.string("defaultSurface") ?? "",
                    badgeColor: "primary",
                    iconSf: "sparkles.rectangle.stack",
                    iconColor: "primary",
                    tags: tags
                ))
            }
            return
        }

        // 2) device_list_targets / browser_list_targets
        if let targets = outObj?["targets"]?.toolArray ?? outObj?["devices"]?.toolArray {
            for (idx, item) in targets.prefix(30).enumerated() {
                let to = item.objectValue ?? [:]
                let available = to.bool("available") ?? true
                let handle = to.string("handle") ?? to.string("id") ?? ""
                let toolCount = to["tools"]?.toolArray?.count ?? 0
                var tags: [(String, String)] = []
                if let access = to.string("access") { tags.append((access, access == "open" ? "success" : "warning")) }
                if toolCount > 0 { tags.append(("\(toolCount) tools", "mutedText")) }
                rows.append(makeItemRow(
                    id: "\(id):tools:tgt:\(idx)",
                    callId: id,
                    sectionTitle: idx == 0 ? "Targets (\(targets.count))" : "",
                    title: to.string("label") ?? to.string("name") ?? handle,
                    subtitle: to.string("machineId") ?? to.string("platform") ?? "",
                    badgeText: available ? "Available" : "Unavailable",
                    badgeColor: available ? "success" : "mutedText",
                    pillText: handle,
                    pillColor: "primary",
                    tags: tags
                ))
            }
            return
        }

        // 3) ToolSearch tool_reference result (single object or array)
        if let outObj, outObj.string("type") == "tool_reference", let toolName = outObj.string("tool_name") {
            rows.append(makeItemRow(
                id: "\(id):tools:ref:0",
                callId: id,
                title: toolName,
                titleIsCode: true,
                badgeText: "Loaded",
                badgeColor: "success",
                iconSf: "wrench.and.screwdriver",
                iconColor: "primary"
            ))
            return
        }

        // 4) find_tools / category expansion / iphone_inspect
        let toolsList = outObj?["tools"]?.toolArray ?? []
        let moreMatches = outObj?["moreMatches"]?.toolArray ?? []
        if !toolsList.isEmpty || !moreMatches.isEmpty {
            if let message = outObj?.string("message"), !message.isEmpty {
                rows.append(makeBannerRow(id: "\(id):tools:msg", callId: id, title: message, color: "primary", iconSf: "wrench.and.screwdriver"))
            }
            for (idx, toolVal) in toolsList.prefix(25).enumerated() {
                let fields = toolVal.objectValue ?? [:]
                let rawName = fields.string("name") ?? "Tool"
                let desc = fields.string("description") ?? ""
                let schema = fields["inputSchema"]?.objectValue ?? fields["parameters"]?.objectValue
                let props = schema?["properties"]?.objectValue ?? [:]
                let requiredSet = Set(schema?["required"]?.toolArray?.compactMap(\.stringValue) ?? [])

                // Surface parameter signatures as clean typed tags (no raw JSON!)
                let sortedPropNames = props.keys.sorted { a, b in
                    let aReq = requiredSet.contains(a)
                    let bReq = requiredSet.contains(b)
                    if aReq != bReq { return aReq }
                    return a < b
                }
                let paramTags: [(String, String)] = sortedPropNames.prefix(6).map { pName in
                    let pType = props[pName]?.objectValue?.string("type") ?? "any"
                    let suffix = requiredSet.contains(pName) ? "*" : ""
                    return ("\(pName)\(suffix): \(pType)", requiredSet.contains(pName) ? "primary" : "mutedText")
                }
                let schemaKey = "\(id):tools:schema:\(idx)"
                let schemaOpen = state.expandedSubKeys.contains(schemaKey)
                var actions: [CmsJSON] = []
                if !props.isEmpty {
                    actions.append(.object([
                        "id": .string("schema"),
                        "label": .string(schemaOpen ? "Hide \(props.count) parameters" : "Show \(props.count) parameters"),
                        "hostAction": .string("toolCalls.toggleSub"),
                        "actionKey": .string(schemaKey),
                        "actionValue": .string(""),
                        "callId": .string(id),
                        "testId": .string("NativeTool.tools.schema.\(idx)"),
                    ]))
                }
                rows.append(makeItemRow(
                    id: "\(id):tools:item:\(idx)",
                    callId: id,
                    sectionTitle: idx == 0 ? "\(toolsList.count) \(toolsList.count == 1 ? "tool" : "tools") loaded" : "",
                    title: rawName,
                    titleIsCode: true,
                    bodyText: desc,
                    badgeText: fields.string("category") ?? "",
                    badgeColor: "blue",
                    iconSf: "wrench",
                    iconColor: "primary",
                    tags: paramTags,
                    actions: actions,
                    testId: idx == 0 ? "NativeTool.tools.list" : ""
                ))
                if schemaOpen {
                    for pName in sortedPropNames {
                        let po = props[pName]?.objectValue ?? [:]
                        let pType = po.string("type") ?? "any"
                        let enumVals = po["enum"]?.toolArray?.map(\.displayString) ?? []
                        var pTags: [(String, String)] = enumVals.prefix(5).map { ($0, "mutedText") }
                        if requiredSet.contains(pName) { pTags.insert(("required", "warning"), at: 0) }
                        rows.append(makeItemRow(
                            id: "\(id):tools:item:\(idx):p:\(pName)",
                            callId: id,
                            title: pName,
                            titleIsCode: true,
                            subtitle: po.string("description") ?? "",
                            badgeText: pType,
                            badgeColor: "blue",
                            tags: pTags
                        ))
                    }
                }
            }

            if !moreMatches.isEmpty {
                let moreKey = "\(id):tools:moreMatches"
                let moreOpen = state.expandedSubKeys.contains(moreKey)
                rows.append(makeDisclosureHeaderRow(
                    id: "\(id):tools:moreToggle",
                    callId: id,
                    subKey: moreKey,
                    title: "More matching tools",
                    subtitle: "\(moreMatches.count) more",
                    isExpanded: moreOpen
                ))
                if moreOpen {
                    for (idx, matchVal) in moreMatches.prefix(40).enumerated() {
                        let mo = matchVal.objectValue ?? [:]
                        rows.append(makeItemRow(
                            id: "\(id):tools:more:\(idx)",
                            callId: id,
                            title: mo.string("name") ?? "Tool",
                            titleIsCode: true,
                            subtitle: mo.string("summary") ?? "",
                            badgeText: mo.string("category") ?? "",
                            badgeColor: "mutedText",
                            iconSf: "wrench",
                            iconColor: "mutedText"
                        ))
                    }
                }
            }
            return
        }

        appendResultRows(content: content, title: "Tools", textSyntax: nil, state: state, into: &rows)
    }

    // MARK: 7. Bug Tracker (bug)

    static func appendBugRows(
        content: NativeToolContent,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        let action = content.string("action").lowercased()
        let outObj = content.output?.objectValue

        if action == "list", let bugs = outObj?["bugs"]?.toolArray ?? content.output?.toolArray {
            for (idx, item) in bugs.prefix(40).enumerated() {
                let bo = item.objectValue ?? [:]
                let code = bo.string("code") ?? bo.string("id") ?? ""
                let st = bo.string("status") ?? ""
                let sev = bo.string("severity") ?? ""
                var tags: [(String, String)] = []
                if !sev.isEmpty { tags.append((sev, severityColor(sev))) }
                if let area = bo.string("area") { tags.append((area, "mutedText")) }
                rows.append(makeItemRow(
                    id: "\(id):bug:list:\(idx)",
                    callId: id,
                    sectionTitle: idx == 0 ? "Bugs (\(bugs.count))" : "",
                    title: bo.string("title") ?? code,
                    subtitle: bo.string("summary") ?? "",
                    badgeText: st.capitalized,
                    badgeColor: bugStatusColor(st),
                    pillText: code,
                    pillColor: "error",
                    tags: tags
                ))
            }
            return
        }

        let bugObj = outObj?["bug"]?.objectValue ?? outObj ?? [:]
        let bugCode = content.string("id").nilIfEmpty ?? bugObj.string("code") ?? bugObj.string("id") ?? ""
        let bugTitle = content.string("title").nilIfEmpty ?? bugObj.string("title") ?? (bugCode.isEmpty ? "Bug" : "Bug \(bugCode)")
        let status = content.string("status").nilIfEmpty ?? bugObj.string("status") ?? ""
        let severity = content.string("severity").nilIfEmpty ?? bugObj.string("severity") ?? ""
        let priority = content.string("priority").nilIfEmpty ?? bugObj.string("priority") ?? ""

        var badges: [(String, String, String, String)] = []
        if !action.isEmpty { badges.append((action.capitalized, "primary", "", "")) }
        if !status.isEmpty { badges.append((status.capitalized, bugStatusColor(status), "", "")) }
        if !severity.isEmpty { badges.append((severity.capitalized, severityColor(severity), "", "")) }
        if !priority.isEmpty { badges.append((priority.uppercased(), "warning", "", "")) }

        rows.append(makeEntityHeaderRow(
            id: "\(id):bug:head",
            callId: id,
            title: bugTitle,
            iconSf: bugCode.isEmpty ? "ladybug" : "",
            iconColor: "error",
            pillText: bugCode,
            pillColor: "error",
            badges: badges,
            testId: "NativeTool.bug"
        ))

        let comment = content.string("comment")
        if !comment.isEmpty {
            rows.append(makeMarkdownRow(id: "\(id):bug:comment", callId: id, title: "Comment", content: comment, foldMode: "short"))
        }
        let desc = content.string("description", "body").nilIfEmpty ?? bugObj.string("description") ?? ""
        if !desc.isEmpty {
            rows.append(makeMarkdownRow(id: "\(id):bug:desc", callId: id, title: "Description", content: desc, foldMode: "short"))
        }
        if let comments = bugObj["comments"]?.toolArray, !comments.isEmpty {
            for (idx, cVal) in comments.prefix(20).enumerated() {
                let co = cVal.objectValue ?? [:]
                rows.append(makeItemRow(
                    id: "\(id):bug:c:\(idx)",
                    callId: id,
                    sectionTitle: idx == 0 ? "Comments (\(comments.count))" : "",
                    title: co.string("author") ?? co.string("by") ?? "Comment",
                    subtitle: co.string("createdAt").map { shortDate($0) } ?? "",
                    bodyText: co.string("body") ?? co.string("comment") ?? co.string("text") ?? "",
                    iconSf: "text.bubble",
                    iconColor: "mutedText"
                ))
            }
        }
        if comment.isEmpty && desc.isEmpty, let outText = ToolValue.plainText(content.output), !outText.isEmpty {
            rows.append(makeBannerRow(id: "\(id):bug:out", callId: id, title: outText, color: "success", iconSf: "checkmark.circle"))
        } else if !comment.isEmpty, let outText = ToolValue.plainText(content.output), !outText.isEmpty {
            rows.append(makeBannerRow(id: "\(id):bug:confirm", callId: id, title: outText, color: "success", iconSf: "checkmark.circle"))
        }
    }

    // MARK: 8. Questions (ask_user / AskUserQuestion / question_card)

    static func appendQuestionRows(
        content: NativeToolContent,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        let name = NativeToolRendererKind.normalizedName(content.call.rendererName ?? content.call.toolName)

        if name == "question_card" {
            let withdrawn = content.args.bool("withdraw") == true
            let cardId = content.string("id")
            let reason = content.string("reason")
            rows.append(makeBannerRow(
                id: "\(id):qc:status",
                callId: id,
                title: withdrawn ? "Question card withdrawn" : "Question card updated",
                subtitle: reason,
                color: withdrawn ? "warning" : "primary",
                iconSf: withdrawn ? "xmark.circle" : "questionmark.bubble",
                badgeText: cardId,
                badgeColor: "mutedText",
                testId: "NativeTool.questionCard"
            ))
            return
        }

        let questions = content.args["questions"]?.toolArray ?? []
        let outObj = content.output?.objectValue
        let answersMap = outObj?["answers"]?.objectValue ?? [:]
        let singleAnswer = outObj?.string("answer") ?? ""
        let waiting = outObj?.bool("cancelled") == true

        for (qIdx, qVal) in questions.enumerated() {
            let qo = qVal.objectValue ?? [:]
            let header = qo.string("header") ?? "Question \(qIdx + 1)"
            let qText = qo.string("question") ?? ""
            let multi = qo.bool("multiSelect") == true
            let chosen = answersMap.string(header) ?? answersMap.string(qText) ?? answersMap.string("\(qIdx)") ?? (questions.count == 1 ? singleAnswer : "")

            var badges: [(String, String, String, String)] = [
                (multi ? "Multi-select" : "Single choice", "blue", "", "")
            ]
            if !chosen.isEmpty {
                badges.append(("Answered", "success", "checkmark.circle.fill", "check_circle"))
            } else if waiting {
                badges.append(("Waiting on answer", "warning", "clock", "schedule"))
            }
            rows.append(makeEntityHeaderRow(
                id: "\(id):q:\(qIdx):head",
                callId: id,
                title: header,
                iconSf: "questionmark.bubble",
                iconColor: "primary",
                badges: badges,
                testId: qIdx == 0 ? "NativeTool.question" : ""
            ))
            if !qText.isEmpty {
                rows.append(makeMarkdownRow(id: "\(id):q:\(qIdx):body", callId: id, content: qText, foldMode: "none"))
            }
            if let options = qo["options"]?.toolArray {
                for (oIdx, optVal) in options.enumerated() {
                    let oo = optVal.objectValue ?? [:]
                    let label = oo.string("label") ?? optVal.displayString
                    let desc = oo.string("description") ?? ""
                    let isSelected = !chosen.isEmpty && (chosen == label || chosen.contains(label))
                    rows.append(makeItemRow(
                        id: "\(id):q:\(qIdx):opt:\(oIdx)",
                        callId: id,
                        title: label,
                        subtitle: desc,
                        badgeText: isSelected ? "Chosen" : "",
                        badgeColor: "success",
                        iconSf: isSelected ? "checkmark.circle.fill" : "circle",
                        iconColor: isSelected ? "success" : "mutedText",
                        cardTint: isSelected ? "success" : "",
                        cardBorder: isSelected ? "success" : ""
                    ))
                }
            }
        }

        if waiting {
            rows.append(makeBannerRow(
                id: "\(id):q:waiting",
                callId: id,
                title: "Question card open in chat",
                subtitle: "Waiting for the user to respond.",
                color: "warning",
                iconSf: "clock"
            ))
        } else if questions.isEmpty {
            appendResultRows(content: content, title: "Question", textSyntax: nil, state: state, into: &rows)
        }
    }

    // MARK: 10. Read Chat (read_chat)

    static func appendReadChatRows(
        content: NativeToolContent,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        let outObj = content.output?.objectValue ?? [:]
        let agentId = content.string("agentId").nilIfEmpty ?? outObj.string("agentId") ?? "Chat"
        let query = content.string("query")
        let title = outObj.string("title") ?? outObj.string("chatTitle") ?? agentId

        var badges: [(String, String, String, String)] = []
        if !query.isEmpty { badges.append(("Query: \(query)", "primary", "magnifyingglass", "search")) }
        if content.args.bool("tail") == true { badges.append(("Tail", "blue", "", "")) }
        if let line = content.args.double("line") { badges.append(("Line \(Int(line))", "mutedText", "", "")) }
        if let matches = outObj.double("matchingLines") { badges.append(("\(Int(matches)) matching", "success", "", "")) }
        if let nextOff = outObj.double("nextOffset") { badges.append(("Next offset: \(Int(nextOff))", "mutedText", "", "")) }

        rows.append(makeEntityHeaderRow(
            id: "\(id):rc:head",
            callId: id,
            eyebrow: "Read chat transcript",
            title: title,
            iconSf: "text.bubble",
            iconColor: "primary",
            badges: badges,
            testId: "NativeTool.readChat"
        ))

        if let msgs = outObj["messages"]?.toolArray ?? outObj["entries"]?.toolArray, !msgs.isEmpty {
            for (idx, mVal) in msgs.prefix(40).enumerated() {
                let mo = mVal.objectValue ?? [:]
                let role = mo.string("role") ?? mo.string("sender") ?? "message"
                let body = mo.string("text") ?? mo.string("content") ?? mVal.displayString
                let isUser = role.lowercased().contains("user") || role.lowercased().contains("human")
                rows.append(makeItemRow(
                    id: "\(id):rc:m:\(idx)",
                    callId: id,
                    title: role.capitalized,
                    subtitle: mo.string("at").map { shortDate($0) } ?? "",
                    bodyText: body,
                    iconSf: isUser ? "person.circle" : "sparkles",
                    iconColor: isUser ? "blue" : "primary"
                ))
            }
        } else if let text = outObj.string("content") ?? outObj.string("text") ?? outObj.string("transcript") ?? ToolValue.plainText(content.output), !text.isEmpty {
            rows.append(makeMarkdownRow(id: "\(id):rc:text", callId: id, title: "Transcript", content: text, foldMode: "tall"))
        } else {
            appendResultRows(content: content, title: "Transcript", textSyntax: nil, state: state, into: &rows)
        }

        let detailFields = outObj.filter { ["agentId", "capturedAt", "offset", "nextOffset", "reference", "snapshot"].contains($0.key) }
        if !detailFields.isEmpty {
            appendParametersDisclosure(idPrefix: "\(id):rc:details", callId: id, args: detailFields, title: "Details", state: state, into: &rows)
        }
    }

    // MARK: Bonus 11. Room Post & Topics (post_to_room / post_to_thread / room_topic)

    static func appendRoomPostRows(
        content: NativeToolContent,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        let name = NativeToolRendererKind.normalizedName(content.call.rendererName ?? content.call.toolName)
        let room = content.string("room", "threadId")
        let text = content.string("text", "message", "summary")
        let outText = ToolValue.plainText(content.output) ?? ""

        if name == "room_topic", content.string("action").lowercased() == "list" {
            rows.append(makeEntityHeaderRow(
                id: "\(id):rm:topicsHead",
                callId: id,
                eyebrow: "Room topics",
                title: room.isEmpty ? "Topics" : room,
                iconSf: "bubble.left.and.text.bubble.right",
                iconColor: "primary"
            ))
            let lines = outText.components(separatedBy: .newlines).filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("- ") }
            if !lines.isEmpty {
                for (idx, line) in lines.prefix(40).enumerated() {
                    let clean = String(line.trimmingCharacters(in: .whitespaces).dropFirst(2))
                    let splitDash = clean.components(separatedBy: " — ")
                    let headPart = splitDash.first ?? clean
                    let bodyPart = splitDash.count > 1 ? splitDash.dropFirst().joined(separator: " — ") : ""
                    let quotedTitle: String = {
                        if let start = headPart.firstIndex(of: "\""), let end = headPart.lastIndex(of: "\""), start < end {
                            return String(headPart[headPart.index(after: start)..<end])
                        }
                        return headPart
                    }()
                    let threadId = headPart.split(separator: " ").first.map(String.init) ?? ""
                    rows.append(makeItemRow(
                        id: "\(id):rm:topic:\(idx)",
                        callId: id,
                        title: quotedTitle,
                        bodyText: bodyPart,
                        badgeText: headPart.contains("pinned") ? "Pinned" : "",
                        badgeColor: "primary",
                        pillText: threadId.hasPrefix("thr_") ? threadId : "",
                        pillColor: "mutedText"
                    ))
                }
                return
            }
            appendResultRows(content: content, title: "Topics", textSyntax: nil, state: state, into: &rows)
            return
        }

        let failed = outText.lowercased().contains("not posted") || outText.lowercased().contains("error")
        rows.append(makeEntityHeaderRow(
            id: "\(id):rm:head",
            callId: id,
            eyebrow: name == "post_to_thread" ? "Thread reply" : "Room message",
            title: room.isEmpty ? "Room" : room,
            iconSf: "bubble.left.and.text.bubble.right",
            iconColor: failed ? "error" : "primary",
            badges: outText.isEmpty ? [] : [(failed ? "Not posted" : "Posted", failed ? "error" : "success", failed ? "exclamationmark.circle.fill" : "checkmark.circle.fill", "")]
        ))
        if !text.isEmpty {
            rows.append(makeMarkdownRow(id: "\(id):rm:body", callId: id, title: "Message", content: text, foldMode: "short"))
        }
        if failed, !outText.isEmpty {
            rows.append(makeBannerRow(id: "\(id):rm:err", callId: id, title: "Delivery error", subtitle: outText, color: "error", iconSf: "exclamationmark.triangle.fill"))
        }
    }

    // MARK: Bonus 12. Ripul Guide (ripul_guide)

    static func appendGuideRows(
        content: NativeToolContent,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        let topic = content.string("topic")
        let section = content.string("section")
        let title = [topic, section].filter { !$0.isEmpty }.joined(separator: " / ")
        rows.append(makeEntityHeaderRow(
            id: "\(id):gd:head",
            callId: id,
            eyebrow: "Ripul guide",
            title: title.isEmpty ? "Guide" : title,
            iconSf: "book.pages",
            iconColor: "primary",
            testId: "NativeTool.guide"
        ))
        if let sections = content.output?.objectValue?["sections"]?.toolArray, !sections.isEmpty {
            for (idx, sVal) in sections.enumerated() {
                let so = sVal.objectValue ?? [:]
                rows.append(makeItemRow(
                    id: "\(id):gd:s:\(idx)",
                    callId: id,
                    sectionTitle: idx == 0 ? "Sections" : "",
                    title: so.string("title") ?? so.string("id") ?? "Section",
                    subtitle: so.string("when") ?? "",
                    pillText: so.string("id") ?? "",
                    pillColor: "blue"
                ))
            }
            return
        }
        if let md = content.output?.objectValue?.string("content") ?? content.output?.objectValue?.string("markdown") ?? ToolValue.plainText(content.output), !md.isEmpty {
            rows.append(makeMarkdownRow(id: "\(id):gd:md", callId: id, content: md, foldMode: "tall"))
        } else {
            appendResultRows(content: content, title: "Guide", textSyntax: nil, state: state, into: &rows)
        }
    }

    // MARK: Bonus 13. Decision Log (decision)

    static func appendDecisionRows(
        content: NativeToolContent,
        state: ToolCallDetailsCmsState,
        into rows: inout [[String: CmsJSON]]
    ) {
        let id = content.call.id
        let chosen = content.string("chosen")
        let context = content.string("context")
        let search = content.string("search", "query")

        if !chosen.isEmpty {
            let decCode = content.string("id").nilIfEmpty ?? extractToken(prefix: "D", from: ToolValue.plainText(content.output))
            rows.append(makeEntityHeaderRow(
                id: "\(id):dec:head",
                callId: id,
                eyebrow: "Decision recorded",
                title: content.string("title").nilIfEmpty ?? "Decision",
                iconSf: "checkmark.seal.fill",
                iconColor: "success",
                pillText: decCode ?? "",
                pillColor: "success",
                testId: "NativeTool.decision"
            ))
            rows.append(makeMarkdownRow(id: "\(id):dec:chosen", callId: id, title: "Chosen", content: chosen, foldMode: "none"))
            if !context.isEmpty {
                rows.append(makeMarkdownRow(id: "\(id):dec:ctx", callId: id, title: "Context", content: context, foldMode: "short"))
            }
            return
        }

        if !search.isEmpty {
            rows.append(makeEntityHeaderRow(
                id: "\(id):dec:q",
                callId: id,
                eyebrow: "Decision lookup",
                title: search,
                iconSf: "checkmark.seal",
                iconColor: "primary"
            ))
        }
        if let list = content.output?.objectValue?["decisions"]?.toolArray, !list.isEmpty {
            for (idx, dVal) in list.prefix(30).enumerated() {
                let doObj = dVal.objectValue ?? [:]
                rows.append(makeItemRow(
                    id: "\(id):dec:item:\(idx)",
                    callId: id,
                    title: doObj.string("title") ?? doObj.string("code") ?? "Decision",
                    bodyText: doObj.string("chosen") ?? doObj.string("summary") ?? "",
                    pillText: doObj.string("code") ?? doObj.string("id") ?? "",
                    pillColor: "success"
                ))
            }
            return
        }
        if let outText = ToolValue.plainText(content.output), !outText.isEmpty {
            rows.append(makeBannerRow(id: "\(id):dec:out", callId: id, title: outText, color: "mutedText", iconSf: "checkmark.seal"))
        } else {
            appendResultRows(content: content, title: "Decisions", textSyntax: nil, state: state, into: &rows)
        }
    }

    // MARK: - Formatting helpers

    private static func severityColor(_ severity: String) -> String {
        switch severity.lowercased() {
        case "critical", "high", "p0", "p1": return "error"
        case "medium", "moderate", "p2": return "warning"
        case "low", "p3": return "blue"
        default: return "mutedText"
        }
    }

    private static func bugStatusColor(_ status: String) -> String {
        switch status.lowercased() {
        case "fixed", "verified", "closed", "done": return "success"
        case "in_progress", "doing", "active": return "blue"
        case "blocked", "reopened": return "error"
        default: return "warning"
        }
    }

    private static func shortDate(_ iso: String) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = formatter.date(from: iso) ?? ISO8601DateFormatter().date(from: iso)
        guard let date else { return iso }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    private static func extractToken(prefix: String, from text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        let pattern = prefix == "D" ? #"\bD\d+\b"# : "\\b\(NSRegularExpression.escapedPattern(for: prefix))[A-Za-z0-9_-]+"
        guard let range = text.range(of: pattern, options: .regularExpression) else { return nil }
        return String(text[range])
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
