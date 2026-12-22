import Foundation

/**
 * A JSON value to walk without a schema. YouTube's responses are deep, change
 * shape often and differ between clients, so KTube reads them by path and by
 * searching for the renderers it knows rather than decoding fixed types.
 * Every lookup on a missing key or a wrong type gives `.null`, never a crash.
 */
public enum JSON: Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSON])
    case object([String: JSON])

    public init(data: Data) throws {
        let raw = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        self = JSON(any: raw)
    }

    public init(any value: Any?) {
        switch value {
        case nil: self = .null
        case let v as NSNull: _ = v; self = .null
        case let v as String: self = .string(v)
        case let v as NSNumber:
            // NSNumber hides booleans; JSONSerialization makes them with the
            // char type, which no JSON number gets.
            if String(cString: v.objCType) == "c" {
                self = .bool(v.boolValue)
            } else {
                self = .number(v.doubleValue)
            }
        case let v as Bool: self = .bool(v)
        case let v as Int: self = .number(Double(v))
        case let v as Double: self = .number(v)
        case let v as [Any]: self = .array(v.map { JSON(any: $0) })
        case let v as [String: Any]: self = .object(v.mapValues { JSON(any: $0) })
        default: self = .null
        }
    }

    public subscript(key: String) -> JSON {
        if case .object(let o) = self { return o[key] ?? .null }
        return .null
    }

    public subscript(index: Int) -> JSON {
        if case .array(let a) = self, index >= 0, index < a.count { return a[index] }
        return .null
    }

    /** A path of keys and indexes: `json[path: "a", 0, "b"]`. */
    public subscript(path parts: Any...) -> JSON {
        var current = self
        for part in parts {
            if let key = part as? String {
                current = current[key]
            } else if let index = part as? Int {
                current = current[index]
            } else {
                return .null
            }
        }
        return current
    }

    public var isNull: Bool { if case .null = self { return true }; return false }
    public var exists: Bool { !isNull }

    /** Whether [n] can be a whole number at all: turning a bigger one into an Int stops the app. */
    private static func fits(_ n: Double) -> Bool { n.isFinite && abs(n) < 9e18 }

    public var string: String? {
        switch self {
        case .string(let s): return s
        case .number(let n): return n == n.rounded() && Self.fits(n) ? String(Int64(n)) : String(n)
        case .bool(let b): return b ? "true" : "false"
        default: return nil
        }
    }

    public var int: Int? {
        switch self {
        case .number(let n): return Self.fits(n) ? Int(n) : nil
        case .string(let s): return Int(s)
        case .bool(let b): return b ? 1 : 0
        default: return nil
        }
    }

    public var int64: Int64? {
        switch self {
        case .number(let n): return Self.fits(n) ? Int64(n) : nil
        case .string(let s): return Int64(s)
        default: return nil
        }
    }

    public var double: Double? {
        switch self {
        case .number(let n): return n
        case .string(let s): return Double(s)
        default: return nil
        }
    }

    public var bool: Bool? {
        switch self {
        case .bool(let b): return b
        case .number(let n): return n != 0
        case .string(let s): return s == "true" ? true : (s == "false" ? false : nil)
        default: return nil
        }
    }

    public var array: [JSON] {
        if case .array(let a) = self { return a }
        return []
    }

    public var object: [String: JSON] {
        if case .object(let o) = self { return o }
        return [:]
    }

    /** The only key of a one-key object (`{"videoRenderer": {...}}` → "videoRenderer"). */
    public var soleKey: String? {
        if case .object(let o) = self, o.count == 1 { return o.keys.first }
        return nil
    }

    /**
     * YouTube's text, in any of its shapes: `{"simpleText"}`, `{"runs": [{"text"}]}`,
     * `{"content"}` (the newer attributed strings), or a plain string.
     */
    public var text: String? {
        switch self {
        case .string(let s): return s
        case .object(let o):
            if let s = o["simpleText"]?.string { return s }
            if let runs = o["runs"], case .array(let parts) = runs {
                let joined = parts.compactMap { $0["text"].string }.joined()
                return joined.isEmpty ? nil : joined
            }
            if let s = o["content"]?.string { return s }
            return nil
        default: return nil
        }
    }

    /** Every value under a key named [key], anywhere below, in document order. */
    public func findAll(_ key: String, limit: Int = .max) -> [JSON] {
        var found: [JSON] = []
        collect(key, into: &found, limit: limit)
        return found
    }

    /** The first value under a key named [key], anywhere below. */
    public func find(_ key: String) -> JSON {
        findAll(key, limit: 1).first ?? .null
    }

    private func collect(_ key: String, into found: inout [JSON], limit: Int) {
        guard found.count < limit else { return }
        switch self {
        case .object(let o):
            // Keys in a stable order would cost a sort per object; dictionaries
            // from JSONSerialization keep no order anyway, so document order is
            // only guaranteed through arrays, which is where it matters.
            if let hit = o[key] {
                found.append(hit)
                if found.count >= limit { return }
            }
            for (k, v) in o where k != key {
                v.collect(key, into: &found, limit: limit)
                if found.count >= limit { return }
            }
        case .array(let a):
            for v in a {
                v.collect(key, into: &found, limit: limit)
                if found.count >= limit { return }
            }
        default:
            return
        }
    }

    /** Back to Foundation objects, for JSONSerialization. */
    public var any: Any {
        switch self {
        case .null: return NSNull()
        case .bool(let b): return b
        case .number(let n): return n == n.rounded() && abs(n) < 9e15 ? Int64(n) as Any : n as Any
        case .string(let s): return s
        case .array(let a): return a.map { $0.any }
        case .object(let o): return o.mapValues { $0.any }
        }
    }

    public func data() -> Data {
        (try? JSONSerialization.data(withJSONObject: any, options: [.fragmentsAllowed])) ?? Data()
    }
}
