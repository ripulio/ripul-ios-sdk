import Foundation
import RipulCmsCore

/// Reading and writing a whole site's JSON quickly.
///
/// `CmsJSON`'s own `Codable` tries each type in turn for every value, which is
/// fine for a row and slow for a definition of a megabyte (WAC's). This goes
/// through `JSONSerialization` instead. Both are called off the main thread.
enum SiteJSON {
    static func decode(_ data: Data) throws -> CmsJSON {
        value(try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) // main-thread-ok: called by an actor and by SitesClient's requests
    }

    static func encode(_ json: CmsJSON, readable: Bool = false) throws -> Data {
        try JSONSerialization.data(withJSONObject: any(json), // main-thread-ok: called by an actor and by SitesClient's requests
                                   options: readable ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]
                                                     : [.withoutEscapingSlashes, .fragmentsAllowed])
    }

    static func value(_ any: Any) -> CmsJSON {
        switch any {
        case let text as String: return .string(text)
        case let number as NSNumber:
            // A JSON `true` arrives as a number too; only its type tells them apart.
            return CFGetTypeID(number) == CFBooleanGetTypeID() ? .bool(number.boolValue) : .number(number.doubleValue)
        case let object as [String: Any]: return .object(object.mapValues(value))
        case let list as [Any]: return .array(list.map(value))
        default: return .null
        }
    }

    static func any(_ json: CmsJSON) -> Any {
        switch json {
        case .string(let text): return text
        case .number(let number):
            // Whole numbers go back as they came: 12, not 12.0.
            if number == number.rounded(), abs(number) < 9_007_199_254_740_992 { return NSNumber(value: Int64(number)) }
            return NSNumber(value: number)
        case .bool(let flag): return NSNumber(value: flag)
        case .object(let object): return object.mapValues(any)
        case .array(let list): return list.map(any)
        case .null: return NSNull()
        }
    }
}

/// One step into a JSON value: an object's key, or a list's position.
public enum SiteKey: Hashable, Sendable, ExpressibleByStringLiteral, ExpressibleByIntegerLiteral {
    case key(String)
    case index(Int)

    public init(stringLiteral value: String) { self = .key(value) }
    public init(integerLiteral value: Int) { self = .index(value) }
}

public extension CmsJSON {
    /// The value at a path, or nil when anything on the way is missing.
    subscript(path: [SiteKey]) -> CmsJSON? {
        path.reduce(Optional(self)) { json, step in
            switch step {
            case .key(let key): return json?.objectValue?[key]
            case .index(let index):
                guard let list = json?.arrayValue, list.indices.contains(index) else { return nil }
                return list[index]
            }
        }
    }

    /// This value with the one at `path` replaced, or taken away when nil. Objects
    /// missing on the way are made, except to take away what was never there; a position a
    /// list does not have changes nothing, except the one after its last, which adds to it.
    func setting(_ path: ArraySlice<SiteKey>, to value: CmsJSON?) -> CmsJSON? {
        guard let step = path.first else { return value }
        let rest = path.dropFirst()
        switch step {
        case .key(let key):
            var object = objectValue ?? [:]
            if value == nil, object[key] == nil { return self }
            if let next = (object[key] ?? .null).setting(rest, to: value) {
                object[key] = next
            } else {
                object.removeValue(forKey: key)
            }
            return .object(object)
        case .index(let index):
            var list = arrayValue ?? []
            guard index >= 0, index <= list.count, value != nil || index < list.count else { return self }
            let next = (index < list.count ? list[index] : .null).setting(rest, to: value)
            if let next {
                if index < list.count { list[index] = next } else { list.append(next) }
            } else if index < list.count {
                list.remove(at: index)
            }
            return .array(list)
        }
    }
}
