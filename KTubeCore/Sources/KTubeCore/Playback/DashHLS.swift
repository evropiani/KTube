import Foundation

/**
 * HLS playlists made on the phone from YouTube's plain video and audio files.
 *
 * Those files are fragmented MP4: a header, an index (the `sidx` box: where
 * each few seconds of the file start, in bytes), then the pieces. Read the
 * index once and each piece is a byte range of the file, which AVPlayer can
 * stream as HLS (`EXT-X-BYTERANGE`), switching sizes as it does with
 * YouTube's own playlists.
 *
 * Why not YouTube's HLS playlists: on some networks YouTube refuses their
 * pieces, or answers them slowly, and AVPlayer waits on them for ever. The
 * plain files are the ones KTube checks before playing (and the ones yt-dlp
 * downloads), and a jump to minute 10 is one byte range away.
 */
public enum DashHLS {
    public struct Segment: Equatable, Sendable {
        public let offset: Int64
        public let size: Int64
        public let duration: Double

        public init(offset: Int64, size: Int64, duration: Double) {
            self.offset = offset
            self.size = size
            self.duration = duration
        }
    }

    /**
     * What a video can play this way: its H.264 sizes (best fps for each) and
     * its AAC audio, one per language for a dubbed video.
     */
    public struct Choice: Equatable, Sendable {
        public let videos: [StreamFormat]
        /** The original language (or the only one). */
        public let audio: StreamFormat
        /** Every language, the original first. */
        public let audios: [StreamFormat]

        public init(videos: [StreamFormat], audio: StreamFormat, audios: [StreamFormat]? = nil) {
            self.videos = videos
            self.audio = audio
            self.audios = audios ?? [audio]
        }
    }

    /**
     * The formats to play [info] from, or nil when it can't be played this
     * way: live streams, or files without an index. Dubbed videos play this
     * way too: each language is an audio of the playlist, picked in the
     * player as with YouTube's own playlists. (Until 1.8.6 they went to
     * YouTube's playlists, whose pieces often didn't come: by late 2026 YouTube
     * dubs many big channels' videos.)
     */
    public static func choice(_ info: StreamInfo) -> Choice? {
        guard !info.isLive, !info.isUpcoming else { return nil }
        let audios = audioChoices(info)
        guard let audio = audios.first else { return nil }
        var best: [Int: StreamFormat] = [:]
        for f in info.formats where f.hasVideo && !f.hasAudio && f.mimeType == "video/mp4" && f.codecs.hasPrefix("avc1") && indexed(f) {
            let side = min(f.width ?? 0, f.height ?? 0)
            guard side > 0 else { continue }
            if let have = best[side], ((have.fps ?? 0), have.bitrate) >= ((f.fps ?? 0), f.bitrate) { continue }
            best[side] = f
        }
        guard !best.isEmpty else { return nil }
        let videos = best.values.sorted { min($0.width ?? 0, $0.height ?? 0) < min($1.width ?? 0, $1.height ?? 0) }
        return Choice(videos: videos, audio: audio, audios: audios)
    }

    /** Why [info] can't play from its files (for the Playback log), nil when it can. */
    public static func whyNot(_ info: StreamInfo) -> String? {
        if info.isLive || info.isUpcoming { return "live" }
        if audioChoices(info).isEmpty { return "no AAC audio with an index" }
        if choice(info) == nil { return "no H.264 video with an index" }
        return nil
    }

    private static func indexed(_ f: StreamFormat) -> Bool {
        guard let i = f.initRange, let x = f.indexRange else { return false }
        return i.lowerBound == 0 && x.lowerBound > i.upperBound && x.count > 32
    }

    /** The best AAC audio of each language, the original (or the default) first, then as YouTube lists them. */
    static func audioChoices(_ info: StreamInfo) -> [StreamFormat] {
        let audios = info.formats.filter { !$0.hasVideo && $0.mimeType == "audio/mp4" && $0.codecs.hasPrefix("mp4a") && indexed($0) }
        var order: [String] = []
        var best: [String: StreamFormat] = [:]
        for f in audios {
            let name = f.audioTrackName ?? ""
            if let have = best[name] {
                if f.bitrate > have.bitrate { best[name] = f }
            } else {
                order.append(name)
                best[name] = f
            }
        }
        let list = order.compactMap { best[$0] }
        guard list.count > 1 else { return list }
        func rank(_ f: StreamFormat) -> Int {
            if isOriginal(f) { return 2 }
            return f.isDefaultAudioTrack ? 1 : 0
        }
        let top = list.max { rank($0) < rank($1) }!
        return [top] + list.filter { $0 != top }
    }

    /** YouTube's track names end in "original", "dubbed", "dubbed-auto" or "descriptive". */
    static func isOriginal(_ f: StreamFormat) -> Bool {
        (f.audioTrackName ?? "").lowercased().hasSuffix("original")
    }

    /**
     * The audio a dubbed video starts with: the language asked for (its dub,
     * or the original if that's the language), else the original.
     */
    public static func startAudio(_ choice: Choice, preference: HLSMaster.AudioPreference) -> StreamFormat {
        guard choice.audios.count > 1, case .language(let code) = preference else { return choice.audio }
        func base(_ code: String) -> String {
            code.lowercased().split(separator: "-").first.map(String.init) ?? code.lowercased()
        }
        let want = base(code)
        let matching = choice.audios.filter {
            base($0.audioLanguage ?? "") == want && !($0.audioTrackName ?? "").lowercased().hasSuffix("descriptive")
        }
        return matching.first(where: isOriginal) ?? matching.first ?? choice.audio
    }

    /**
     * The name a format's playlist goes by: its itag, and for the languages
     * after the first also its place, as every language's file is itag 140.
     */
    public static func key(_ f: StreamFormat, in choice: Choice) -> String {
        if !f.hasVideo, let index = choice.audios.firstIndex(of: f), index > 0 { return "\(f.itag)-\(index)" }
        return String(f.itag)
    }

    // ------------------------------------------------------------ the index --

    /**
     * The pieces listed in a `sidx` box at the start of [data], which holds
     * the file's bytes from [start] on (the format's `indexRange`).
     */
    public static func segments(index data: Data, start: Int64) -> [Segment]? {
        let b = [UInt8](data)
        func u32(_ i: Int) -> UInt64 { (UInt64(b[i]) << 24) | (UInt64(b[i + 1]) << 16) | (UInt64(b[i + 2]) << 8) | UInt64(b[i + 3]) }
        func u64(_ i: Int) -> UInt64 { (u32(i) << 32) | u32(i + 4) }
        // Find the sidx box (it should be first; skip anything before it).
        var at = 0
        while at + 8 <= b.count {
            var size = u32(at)
            let type = String(decoding: b[(at + 4)..<(at + 8)], as: UTF8.self)
            var header = 8
            if size == 1, at + 16 <= b.count {
                size = u64(at + 8)
                header = 16
            }
            guard size >= UInt64(header), size <= UInt64(Int32.max) else { return nil }
            if type == "sidx" {
                return sidx(b, at: at, header: header, boxSize: size, start: start)
            }
            at += Int(size)
        }
        return nil
    }

    private static func sidx(_ b: [UInt8], at: Int, header: Int, boxSize: UInt64, start: Int64) -> [Segment]? {
        func u16(_ i: Int) -> UInt64 { (UInt64(b[i]) << 8) | UInt64(b[i + 1]) }
        func u32(_ i: Int) -> UInt64 { (UInt64(b[i]) << 24) | (UInt64(b[i + 1]) << 16) | (UInt64(b[i + 2]) << 8) | UInt64(b[i + 3]) }
        func u64(_ i: Int) -> UInt64 { (u32(i) << 32) | u32(i + 4) }
        var p = at + header
        guard p + 12 <= b.count else { return nil }
        let version = b[p]
        p += 4 // version and flags
        p += 4 // reference_ID
        let timescale = u32(p)
        p += 4
        guard timescale > 0 else { return nil }
        let firstOffset: UInt64
        if version == 0 {
            guard p + 8 <= b.count else { return nil }
            firstOffset = u32(p + 4)
            p += 8
        } else {
            guard p + 16 <= b.count else { return nil }
            firstOffset = u64(p + 8)
            p += 16
        }
        guard firstOffset < 1 << 40 else { return nil }
        guard p + 4 <= b.count else { return nil }
        p += 2 // reserved
        let count = Int(u16(p))
        p += 2
        guard count > 0, p + count * 12 <= b.count else { return nil }
        // Offsets count from the first byte after the sidx box.
        var offset = start + Int64(at) + Int64(boxSize) + Int64(firstOffset)
        var out: [Segment] = []
        out.reserveCapacity(count)
        for _ in 0..<count {
            let word = u32(p)
            // A reference to another index (type 1) isn't something YouTube sends; give up on it.
            guard word & 0x8000_0000 == 0 else { return nil }
            let size = Int64(word & 0x7FFF_FFFF)
            let duration = Double(u32(p + 4)) / Double(timescale)
            out.append(Segment(offset: offset, size: size, duration: duration))
            offset += size
            p += 12
        }
        return out
    }

    // ---------------------------------------------------------- playlists --

    /** The playlist of one file: its header as EXT-X-MAP, then every piece as a byte range. */
    public static func mediaPlaylist(url: URL, initRange: ClosedRange<Int64>, segments: [Segment]) -> String {
        let link = url.absoluteString
        let target = Int((segments.map(\.duration).max() ?? 5).rounded(.up))
        var lines = [
            "#EXTM3U",
            "#EXT-X-VERSION:7",
            "#EXT-X-TARGETDURATION:\(max(1, target))",
            "#EXT-X-MEDIA-SEQUENCE:0",
            "#EXT-X-PLAYLIST-TYPE:VOD",
            "#EXT-X-INDEPENDENT-SEGMENTS",
            "#EXT-X-MAP:URI=\"\(link)\",BYTERANGE=\"\(initRange.upperBound - initRange.lowerBound + 1)@\(initRange.lowerBound)\"",
        ]
        lines.reserveCapacity(lines.count + segments.count * 3 + 1)
        for s in segments {
            lines.append("#EXTINF:\(String(format: "%.3f", s.duration)),")
            lines.append("#EXT-X-BYTERANGE:\(s.size)@\(s.offset)")
            lines.append(link)
        }
        lines.append("#EXT-X-ENDLIST")
        return lines.joined(separator: "\n") + "\n"
    }

    /**
     * The same playlist for KTube's own loader: the header and each piece
     * have an address of their own under [folder] ("137/init.mp4",
     * "137/0.mp4", ...), relative to the playlist's.
     */
    public static func localMediaPlaylist(folder: String, segments: [Segment]) -> String {
        let target = Int((segments.map(\.duration).max() ?? 5).rounded(.up))
        var lines = [
            "#EXTM3U",
            "#EXT-X-VERSION:7",
            "#EXT-X-TARGETDURATION:\(max(1, target))",
            "#EXT-X-MEDIA-SEQUENCE:0",
            "#EXT-X-PLAYLIST-TYPE:VOD",
            "#EXT-X-INDEPENDENT-SEGMENTS",
            "#EXT-X-MAP:URI=\"\(folder)/init.mp4\"",
        ]
        lines.reserveCapacity(lines.count + segments.count * 2 + 1)
        for (n, s) in segments.enumerated() {
            lines.append("#EXTINF:\(String(format: "%.3f", s.duration)),")
            lines.append("\(folder)/\(n).mp4")
        }
        lines.append("#EXT-X-ENDLIST")
        return lines.joined(separator: "\n") + "\n"
    }

    /** The piece playing at [seconds]. */
    public static func piece(at seconds: Double, in segments: [Segment]) -> Int {
        var end = 0.0
        for (n, s) in segments.enumerated() {
            end += s.duration
            if seconds < end { return n }
        }
        return max(0, segments.count - 1)
    }

    // -------------------------------------------------------------- sizes --

    /** One size a video can play at, with what it needs, sound included (bits per second). */
    public struct Size: Equatable, Sendable {
        public let itag: Int
        /** The shorter side: 1080 for 1920×1080, and for an upright 1080×1920 too. */
        public let side: Int
        /** For the busiest few seconds: the playlist's BANDWIDTH. */
        public let peak: Int
        /** Over the whole video: the playlist's AVERAGE-BANDWIDTH. */
        public let average: Int
    }

    static func side(_ f: StreamFormat) -> Int { min(f.width ?? 0, f.height ?? 0) }

    /** What a size needs with the audio: its peak, and its average (never above the peak). */
    static func needs(_ video: StreamFormat, _ audio: StreamFormat) -> (peak: Int, average: Int) {
        let peak = max(1, video.bitrate + audio.bitrate)
        return (peak, min(peak, max(1, video.averageNeed + audio.averageNeed)))
    }

    /**
     * The video sizes, those above [dropAbove] and below [dropBelow] left out
     * if given (unless that leaves none).
     */
    static func kept(_ choice: Choice, dropAbove: Int?, dropBelow: Int? = nil) -> [StreamFormat] {
        var videos = choice.videos
        if let dropAbove {
            let kept = videos.filter { side($0) <= dropAbove }
            if !kept.isEmpty { videos = kept }
        }
        if let dropBelow {
            let kept = videos.filter { side($0) >= dropBelow }
            if !kept.isEmpty { videos = kept }
        }
        return videos
    }

    /** The sizes a master playlist made with [dropAbove] and [dropBelow] offers, smallest first. */
    public static func sizes(_ choice: Choice, dropAbove: Int? = nil, dropBelow: Int? = nil) -> [Size] {
        kept(choice, dropAbove: dropAbove, dropBelow: dropBelow)
            .map { v in
                let need = needs(v, choice.audio)
                return Size(itag: v.itag, side: side(v), peak: need.peak, average: need.average)
            }
            .sorted { $0.side < $1.side }
    }

    /** A connection this fast carries [size] with room to spare, to start on or stay at. */
    public static func carries(_ bitsPerSecond: Double, _ size: Size) -> Bool {
        Double(size.average) * 1.5 <= bitsPerSecond
    }

    /** A connection this fast carries [size] with more room still: enough to step up to it. */
    public static func carriesEasily(_ bitsPerSecond: Double, _ size: Size) -> Bool {
        Double(size.average) * 1.8 <= bitsPerSecond && Double(size.peak) <= bitsPerSecond
    }

    /**
     * The size to start on, up to [limit]: the biggest that [bitsPerSecond]
     * (what the connection managed lately) carries, the smallest if none
     * does; [unknown] while nothing has been measured yet.
     */
    public static func startSide(_ sizes: [Size], bitsPerSecond: Double?, limit: Int, unknown: Int = 720) -> Int {
        let allowed = sizes.filter { $0.side <= limit }
        guard let smallest = allowed.first ?? sizes.first else { return min(limit, unknown) }
        guard let bitsPerSecond, bitsPerSecond > 0 else {
            return allowed.last { $0.side <= unknown }?.side ?? smallest.side
        }
        return allowed.last { carries(bitsPerSecond, $0) }?.side ?? smallest.side
    }

    /**
     * The smallest size worth offering when starting on [start]: two sizes
     * below it, and never above 360p. Apple's player sometimes opens on the
     * smallest size whatever it's told, and climbs from there; on a
     * connection that carries 1080p, 144p only makes for a blurry start.
     * Nil: keep them all.
     */
    public static func floorSide(_ sizes: [Size], start: Int) -> Int? {
        let below = sizes.filter { $0.side < start }
        guard below.count >= 2 else { return nil }
        let floor = min(360, below[below.count - 2].side)
        return sizes.contains { $0.side < floor } ? floor : nil
    }

    /**
     * The master playlist: one version per video size, all with the audio,
     * the one to start with first (the biggest up to [maxShortSide], nil:
     * 1080p), the sizes above [dropAbove] and below [dropBelow] left out if
     * given (unless that leaves none). [single]: that one size only, so the
     * player never changes it (a quality picked by hand). [uri] names each
     * format's own playlist.
     */
    public static func masterPlaylist(_ choice: Choice, maxShortSide: Int?, dropAbove: Int? = nil, dropBelow: Int? = nil, single: Bool = false, audio preference: HLSMaster.AudioPreference = .original, uri: (StreamFormat) -> String) -> String {
        let videos = kept(choice, dropAbove: dropAbove, dropBelow: dropBelow)
        let limit = maxShortSide ?? 1080
        let first = videos.filter { side($0) <= limit }.max { side($0) < side($1) } ?? videos.min { side($0) < side($1) }
        let ordered = (first.map { [$0] } ?? []) + (single ? [] : videos.filter { $0 != first })
        let audio = choice.audio
        var lines = [
            "#EXTM3U",
            "#EXT-X-VERSION:7",
            "#EXT-X-INDEPENDENT-SEGMENTS",
        ]
        if choice.audios.count > 1 {
            // A dubbed video: every language, YouTube's names (the player's menu reads
            // "original", "dubbed" from them), only the one to start with picked on its own.
            let start = startAudio(choice, preference: preference)
            for track in choice.audios {
                let on = track == start ? "YES" : "NO"
                let name = (track.audioTrackName ?? "Audio \(track.itag)").replacingOccurrences(of: "\"", with: "'")
                var line = "#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"audio\",NAME=\"\(name)\""
                if let language = track.audioLanguage, !language.isEmpty { line += ",LANGUAGE=\"\(language)\"" }
                line += ",DEFAULT=\(on),AUTOSELECT=\(on),URI=\"\(uri(track))\""
                lines.append(line)
            }
        } else {
            lines.append("#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"audio\",NAME=\"Default\",DEFAULT=YES,AUTOSELECT=YES,URI=\"\(uri(audio))\"")
        }
        for v in ordered {
            // The peak as BANDWIDTH, as the HLS rules ask, and what it needs on average:
            // with the peak alone a size looks heavier than it is.
            let need = needs(v, audio)
            var info = "#EXT-X-STREAM-INF:BANDWIDTH=\(need.peak),AVERAGE-BANDWIDTH=\(need.average),CODECS=\"\(v.codecs),\(audio.codecs)\""
            if let w = v.width, let h = v.height { info += ",RESOLUTION=\(w)x\(h)" }
            if let fps = v.fps, fps > 0 { info += ",FRAME-RATE=\(fps)" }
            info += ",AUDIO=\"audio\""
            lines.append(info)
            lines.append(uri(v))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
