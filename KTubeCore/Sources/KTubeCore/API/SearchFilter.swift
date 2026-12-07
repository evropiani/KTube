import Foundation

/**
 * Search filters, encoded the way youtube.com encodes them: a small protobuf
 * message (sort, then upload date, type, duration and features), base64 in
 * the request's `params`.
 */
public struct SearchFilter: Equatable, Hashable, Sendable, Codable {
    public enum Sort: Int, CaseIterable, Codable, Sendable {
        case relevance = 0, rating = 1, uploadDate = 2, viewCount = 3
        public var label: String {
            switch self {
            case .relevance: return "Relevance"
            case .rating: return "Rating"
            case .uploadDate: return "Upload date"
            case .viewCount: return "View count"
            }
        }
    }

    public enum Kind: Int, CaseIterable, Codable, Sendable {
        case all = 0, video = 1, channel = 2, playlist = 3, movie = 4, shorts = 9
        public var label: String {
            switch self {
            case .all: return "All"
            case .video: return "Videos"
            case .channel: return "Channels"
            case .playlist: return "Playlists"
            case .movie: return "Movies"
            case .shorts: return "Shorts"
            }
        }
    }

    public enum UploadDate: Int, CaseIterable, Codable, Sendable {
        case any = 0, hour = 1, today = 2, week = 3, month = 4, year = 5
        public var label: String {
            switch self {
            case .any: return "Any time"
            case .hour: return "Last hour"
            case .today: return "Today"
            case .week: return "This week"
            case .month: return "This month"
            case .year: return "This year"
            }
        }
    }

    public enum Duration: Int, CaseIterable, Codable, Sendable {
        case any = 0, short = 1, long = 2, medium = 3
        public var label: String {
            switch self {
            case .any: return "Any length"
            case .short: return "Under 4 minutes"
            case .medium: return "4–20 minutes"
            case .long: return "Over 20 minutes"
            }
        }
    }

    public var sort: Sort
    public var kind: Kind
    public var uploadDate: UploadDate
    public var duration: Duration
    public var live: Bool
    public var hd: Bool

    public init(sort: Sort = .relevance, kind: Kind = .all, uploadDate: UploadDate = .any, duration: Duration = .any, live: Bool = false, hd: Bool = false) {
        self.sort = sort
        self.kind = kind
        self.uploadDate = uploadDate
        self.duration = duration
        self.live = live
        self.hd = hd
    }

    public var isDefault: Bool { self == SearchFilter() }

    /** The base64 `params` for the request, or nil for a plain search. */
    public var params: String? {
        var filters = Proto()
        if uploadDate != .any { filters.varint(1, uploadDate.rawValue) }
        if kind != .all { filters.varint(2, kind.rawValue) }
        if duration != .any { filters.varint(3, duration.rawValue) }
        if hd { filters.varint(4, 1) }
        if live { filters.varint(8, 1) }
        var message = Proto()
        if sort != .relevance { message.varint(1, sort.rawValue) }
        if !filters.bytes.isEmpty { message.bytes(2, filters.bytes) }
        guard !message.bytes.isEmpty else { return nil }
        return Data(message.bytes).base64EncodedString()
    }
}

/** Just enough protobuf to write varints and nested messages. */
public struct Proto {
    public private(set) var bytes: [UInt8] = []

    public init() {}

    public mutating func varint(_ field: Int, _ value: Int) {
        writeVarint(UInt64(field << 3))
        writeVarint(UInt64(value))
    }

    public mutating func bytes(_ field: Int, _ value: [UInt8]) {
        writeVarint(UInt64(field << 3 | 2))
        writeVarint(UInt64(value.count))
        bytes.append(contentsOf: value)
    }

    public mutating func string(_ field: Int, _ value: String) {
        bytes(field, Array(value.utf8))
    }

    private mutating func writeVarint(_ value: UInt64) {
        var v = value
        while v >= 0x80 {
            bytes.append(UInt8(v & 0x7f) | 0x80)
            v >>= 7
        }
        bytes.append(UInt8(v))
    }
}
