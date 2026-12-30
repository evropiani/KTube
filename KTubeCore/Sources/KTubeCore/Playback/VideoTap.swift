import Foundation

/** What a tap on a video does, with a video open in the player already. */
public enum VideoTap: Equatable, Sendable {
    /** It's another one, or has to be opened anew: it plays. */
    case play
    /** It's the one in the player: its page opens, and it goes on where it is. */
    case open
    /** The same, tapped in a playlist it didn't play from: that playlist's videos come after it. */
    case openInPlaylist(String)

    /**
     * [open] is the video in the player and [openPlaylist] the playlist it
     * plays from. It [goesOn] unless it has ended or can't be played. A tap
     * on a link to a moment ([start]) opens the video at that moment.
     */
    public static func on(_ id: String, playlist: String?, at start: Double?, open: String?, openPlaylist: String?, goesOn: Bool) -> VideoTap {
        guard id == open, goesOn, start == nil else { return .play }
        guard let playlist, playlist != openPlaylist else { return .open }
        return .openInPlaylist(playlist)
    }
}
