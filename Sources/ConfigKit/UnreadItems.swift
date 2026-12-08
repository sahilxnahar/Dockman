import Foundation

/// Any JSON value, kept verbatim so an item this version can't read survives a save.
public indirect enum JSONValue: Codable, Equatable, Sendable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n): try c.encode(n)
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }
}

/// A Dock item from a newer (or damaged) config: not shown, written back where it was.
public struct UnreadItem: Equatable, Sendable {
    public var index: Int
    public var raw: JSONValue
}

struct LossyItem: Decodable {
    let item: DockItem?
    let raw: JSONValue?
    init(from decoder: Decoder) throws {
        var decoded = try? DockItem(from: decoder)
        // Spacer width comes from disk, sync or import: bound it like the Appearance sizes.
        if case .spacer(let p)? = decoded { decoded = .spacer(points: Appearance.clamp(p, 1, 400)) }
        item = decoded
        raw = item == nil ? try? JSONValue(from: decoder) : nil
    }
}

private enum StoredItem: Encodable {
    case known(DockItem), unread(JSONValue)
    func encode(to encoder: Encoder) throws {
        switch self {
        case .known(let i): try i.encode(to: encoder)
        case .unread(let r): try r.encode(to: encoder)
        }
    }
}

extension DockModel {
    /// `items` with each unread item put back at its original position (clamped if the Dock got shorter).
    func storedItems() -> [some Encodable] {
        var out = items.map(StoredItem.known)
        for u in unreadItems.sorted(by: { $0.index < $1.index }) {
            out.insert(.unread(u.raw), at: min(max(u.index, 0), out.count))
        }
        return out
    }
}
