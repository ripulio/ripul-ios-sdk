import Foundation

/// Expand a definition into the native container model before page preflight.
/// Instances own their identifiers. Definition and caller JSON remain unchanged.
package struct CmsComponents {
    typealias Object = [String: CmsJSON]
    enum Failure: String, Error { case missing, cycle, maxDepth, tooLarge }
    private let definitions: [Object]
    private static let maxDepth = 4

    package init(_ components: [CmsJSON]?) {
        definitions = (components ?? []).compactMap(\.objectValue)
    }

    private func find(_ props: Object) -> Object? {
        let id = props.string("componentId")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let slug = props.string("componentSlug")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !id.isEmpty, let match = definitions.first(where: { $0.string("id") == id })
            ?? definitions.first(where: { $0.string("slug") == id }) { return match }
        return slug.isEmpty ? nil : definitions.first { $0.string("slug") == slug }
    }

    static func bind(_ block: Object, values: Object) -> Object {
        var props = block.object("props") ?? [:]
        for (path, key) in block.object("propBindings") ?? [:] {
            guard let name = key.stringValue, var value = values[name] else { continue }
            let parts = path.components(separatedBy: ".")
            guard parts.count <= 64, parts.allSatisfy({ !["__proto__", "constructor", "prototype"].contains($0) }) else { continue }
            var stack: [(Object, String)] = []
            var parent = props
            for part in parts {
                stack.append((parent, part))
                parent = parent.object(part) ?? [:]
            }
            for (var object, field) in stack.reversed() {
                object[field] = value
                value = .object(object)
            }
            props = value.objectValue ?? props
        }
        return props
    }

    func expand(_ props: Object, instanceId: String) throws -> Object {
        // Also bound breadth for repeated nested references.
        var remaining = 4096
        return try expand(props, id: instanceId, seen: [], remaining: &remaining)
    }

    private func expand(_ props: Object, id: String, seen: Set<String>, remaining: inout Int) throws -> Object {
        guard let def = find(props), let key = def.string("id"), let body = def.object("body") else { throw Failure.missing }
        guard !seen.contains(key) else { throw Failure.cycle }
        guard seen.count < Self.maxDepth else { throw Failure.maxDepth }
        let prefix = id.isEmpty ? "" : id + "__"
        let trail = seen.union([key])
        var values = Object()
        for property in def["properties"]?.arrayValue ?? [] {
            if let p = property.objectValue, let name = p.string("key") {
                values[name] = props[name] ?? p["defaultValue"]
            }
        }
        let names = Set((def["slots"]?.arrayValue ?? []).compactMap { $0.objectValue?.string("name") })
        let slots = props.object("slots") ?? [:]

        func transform(_ container: Object, caller: String? = nil, level: Int = 0) throws -> Object {
            guard level < 64 else { throw Failure.tooLarge }
            var result = container
            if let regions = container.object("slots") {
                result["slots"] = .object(try regions.mapValues {
                    .object(try transform($0.objectValue ?? [:], caller: caller, level: level + 1))
                })
            }
            guard let items = container["items"]?.arrayValue else { return result }
            var output = [CmsJSON]()
            for raw in items {
                remaining -= 1
                guard remaining >= 0 else { throw Failure.tooLarge }
                guard var block = raw.objectValue, let type = block.string("type") else { continue }
                let scoped = prefix + (caller ?? "") + (block.string("id") ?? String(output.count))
                let bound = caller == nil ? Self.bind(block, values: values) : block.object("props") ?? [:]
                if type == "slot" {
                    guard caller == nil, let name = bound.string("name")?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !name.isEmpty, names.isEmpty || names.contains(name) else { continue }
                    let supplied = slots[name]?.arrayValue ?? slots.object(name)?["items"]?.arrayValue ?? []
                    let valid = supplied.filter { $0.objectValue?.string("type") != nil }
                    let content = valid.isEmpty ? block.object("children") ?? [:] : ["items": .array(valid)]
                    let expanded = try transform(content, caller: valid.isEmpty ? nil : "slot_" + name + "__", level: level + 1)
                    output += expanded["items"]?.arrayValue ?? []
                } else if type == "component" {
                    do {
                        let nested = try expand(bound, id: scoped, seen: trail, remaining: &remaining)
                        output += nested["items"]?.arrayValue ?? []
                    } catch Failure.tooLarge { throw Failure.tooLarge }
                    catch { continue }
                } else {
                    block["id"] = .string(scoped)
                    block["props"] = .object(bound)
                    block.removeValue(forKey: "propBindings")
                    if let children = block.object("children") {
                        block["children"] = .object(try transform(children, caller: caller, level: level + 1))
                    }
                    output.append(.object(block))
                }
            }
            result["items"] = .array(output)
            return result
        }
        return try transform(body)
    }

    func pages(_ pages: [CmsPage], shell: String?) -> [CmsPage] {
        Self.bareShell(expanded(pages), shell: shell)
    }

    /// The shell has no masthead unless it names one: the pages it holds have theirs.
    static func bareShell(_ pages: [CmsPage], shell: String?) -> [CmsPage] {
        pages.map { page in
            guard page.id == shell, CmsMasthead.isUnset(page.masthead) else { return page }
            var view = page
            view.masthead = .bool(false)
            return view
        }
    }

    /// Each page with the site's own blocks drawn out where it placed them. This is part of
    /// reading a site (`CmsSiteSnapshot.decode`), so it belongs off the main thread.
    package func expanded(_ pages: [CmsPage]) -> [CmsPage] {
        guard !definitions.isEmpty else { return pages }
        func resolve(_ block: CmsBlock) -> CmsBlock {
            var copy = block
            if block.type == "component" {
                copy.children = nil
                if var body = try? expand(block.props, instanceId: block.id) {
                    if body["layout"] == nil { body["layout"] = .string("list") }
                    // main-thread-ok: off it whenever a site is read; on it only for an edit in the page designer
                    if let data = try? JSONEncoder().encode(body) {
                        // main-thread-ok: as above
                        copy.children = try? JSONDecoder().decode(CmsPageBlocks.self, from: data)
                    }
                }
            } else {
                copy.children = block.children.map(container)
            }
            return copy
        }
        func container(_ blocks: CmsPageBlocks) -> CmsPageBlocks {
            switch blocks {
            case let .carousel(items, frame): return .carousel(items: items.map(resolve), frame: frame)
            case let .list(items, frame): return .list(items: items.map(resolve), frame: frame)
            case let .canvas(items, columns, height, frame):
                return .canvas(items: items.map(resolve), columns: columns, rowHeight: height, frame: frame)
            case let .template(id, slots, frame): return .template(templateId: id, slots: slots.mapValues(container), frame: frame)
            case let .sidebar(variant, slots, frame): return .sidebar(variant: variant, slots: slots.mapValues(container), frame: frame)
            }
        }
        return pages.map { page in
            var view = page
            view.blocks = page.blocks.map(container)
            return view
        }
    }
}
