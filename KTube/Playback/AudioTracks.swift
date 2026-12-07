import AVFoundation

/** An audio language of the video playing, as the player lists it. */
struct AudioChoice: Identifiable, Equatable {
    /** The player's name for it, which is also how it's picked. */
    let id: String
    /** The language: "American English". */
    let title: String
    /** original, dubbed, dubbed-auto (YouTube's AI) or descriptive. */
    let kind: String?

    var isOriginal: Bool { kind == "original" }

    var detail: String? {
        switch kind {
        case "original": return "Original"
        case "dubbed": return "Dubbed"
        case "dubbed-auto": return "Dubbed by YouTube's AI"
        case "descriptive": return "Audio description"
        default: return nil
        }
    }
}

/** The audio languages of a dubbed video, and switching between them. */
enum AudioTracks {
    /** The item's audio languages and the one playing; nil when there's only one. */
    @MainActor
    static func load(_ item: AVPlayerItem) async -> (choices: [AudioChoice], selected: String?)? {
        guard let group = try? await item.asset.loadMediaSelectionGroup(for: .audible), group.options.count > 1 else { return nil }
        let choices = group.options.map(choice)
        // The original first, then as YouTube lists them.
        let sorted = choices.filter(\.isOriginal) + choices.filter { !$0.isOriginal }
        let selected = item.currentMediaSelection.selectedMediaOption(in: group)?.displayName
        return (sorted, selected)
    }

    @MainActor
    static func select(_ id: String, in item: AVPlayerItem) async {
        guard let group = try? await item.asset.loadMediaSelectionGroup(for: .audible),
              let option = group.options.first(where: { $0.displayName == id }) else { return }
        item.select(option, in: group)
    }

    /** YouTube's names end in " - original", " - dubbed" or " - dubbed-auto". */
    static func choice(_ option: AVMediaSelectionOption) -> AudioChoice {
        let name = option.displayName
        let lower = name.lowercased()
        for kind in ["dubbed-auto", "original", "descriptive", "dubbed"] where lower.hasSuffix(kind) {
            let title = String(name.dropLast(kind.count)).trimmingCharacters(in: CharacterSet(charactersIn: " -–"))
            return AudioChoice(id: name, title: title.isEmpty ? name : title, kind: kind)
        }
        return AudioChoice(id: name, title: name, kind: nil)
    }
}
