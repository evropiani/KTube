import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/**
 * SponsorBlock (sponsor.ajay.app): segments of videos the community marked
 * as sponsor reads, self-promotion, intros and so on, which KTube skips.
 *
 * Lookups are private: only the first four characters of the SHA-256 of the
 * video id are sent, and the server answers for every video whose hash starts
 * the same; KTube picks its own out of them.
 */
public enum SponsorCategory: String, CaseIterable, Codable, Sendable {
    case sponsor, selfpromo, interaction, intro, outro, preview, music_offtopic, filler

    public var label: String {
        switch self {
        case .sponsor: return "Sponsor"
        case .selfpromo: return "Self-promotion"
        case .interaction: return "Interaction reminder"
        case .intro: return "Intro"
        case .outro: return "Endcards & credits"
        case .preview: return "Preview & recap"
        case .music_offtopic: return "Non-music section"
        case .filler: return "Filler tangent"
        }
    }

    public var detail: String {
        switch self {
        case .sponsor: return "Paid promotions and ad reads."
        case .selfpromo: return "Unpaid plugs: merch, Patreon, other channels."
        case .interaction: return "“Like and subscribe” reminders."
        case .intro: return "Intro animations and pauses with nothing in them."
        case .outro: return "End screens and credits."
        case .preview: return "Clips of what's coming, recaps of earlier episodes."
        case .music_offtopic: return "Talking in music videos."
        case .filler: return "Tangents and jokes off the topic."
        }
    }

    /** Skipped unless turned off. */
    public static let defaults: Set<SponsorCategory> = [.sponsor, .selfpromo, .interaction]
}

public struct SponsorSegment: Codable, Hashable, Sendable {
    public var start: Double
    public var end: Double
    public var category: SponsorCategory
    public var uuid: String

    public init(start: Double, end: Double, category: SponsorCategory, uuid: String) {
        self.start = start
        self.end = end
        self.category = category
        self.uuid = uuid
    }
}

public enum SponsorBlock {
    public static func segments(videoId: String, categories: Set<SponsorCategory>, session: URLSession = .shared) async -> [SponsorSegment] {
        guard !categories.isEmpty else { return [] }
        let prefix = String(Hashing.sha256Hex(videoId).prefix(4))
        var components = URLComponents(string: "https://sponsor.ajay.app/api/skipSegments/\(prefix)")!
        let list = "[" + categories.map { "\"\($0.rawValue)\"" }.sorted().joined(separator: ",") + "]"
        components.queryItems = [
            URLQueryItem(name: "categories", value: list),
            URLQueryItem(name: "actionTypes", value: "[\"skip\"]"),
        ]
        guard let url = components.url else { return [] }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return [] }
        return parse(data, videoId: videoId)
    }

    public static func parse(_ data: Data, videoId: String) -> [SponsorSegment] {
        guard let json = try? JSON(data: data) else { return [] }
        let entry = json.array.first { $0["videoID"].string == videoId }
        guard let entry else { return [] }
        return entry["segments"].array.compactMap { s -> SponsorSegment? in
            guard let start = s[path: "segment", 0].double, let end = s[path: "segment", 1].double, end > start,
                  let category = s["category"].string.flatMap(SponsorCategory.init(rawValue:)) else { return nil }
            return SponsorSegment(start: start, end: end, category: category, uuid: s["UUID"].string ?? "")
        }
        .sorted { $0.start < $1.start }
    }
}
