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

    /** What a video can play this way: its H.264 sizes (best fps for each) and one AAC audio. */
    public struct Choice: Equatable, Sendable {
        public let videos: [StreamFormat]
        public let audio: StreamFormat
    }

    /**
     * The formats to play [info] from, or nil when it can't be played this
     * way: live streams, dubbed videos (their languages are picked in
     * YouTube's playlists), or files without an index.
     */
    public static func choice(_ info: StreamInfo) -> Choice? {
        guard !info.isLive, !info.isUpcoming else { return nil }
        func indexed(_ f: StreamFormat) -> Bool {
            guard let i = f.initRange, let x = f.indexRange else { return false }
            return i.lowerBound == 0 && x.lowerBound > i.upperBound && x.count > 32
        }
        let audios = info.formats.filter { !$0.hasVideo && $0.mimeType == "audio/mp4" && $0.codecs.hasPrefix("mp4a") && indexed($0) }
        // More than one language: YouTube's playlists, where they can be chosen.
        guard Set(audios.compactMap(\.audioTrackName)).count <= 1 else { return nil }
        guard let audio = audios.filter(\.isDefaultAudioTrack).max(by: { $0.bitrate < $1.bitrate }) ?? audios.max(by: { $0.bitrate < $1.bitrate }) else { return nil }
        var best: [Int: StreamFormat] = [:]
        for f in info.formats where f.hasVideo && !f.hasAudio && f.mimeType == "video/mp4" && f.codecs.hasPrefix("avc1") && indexed(f) {
            let side = min(f.width ?? 0, f.height ?? 0)
            guard side > 0 else { continue }
            if let have = best[side], ((have.fps ?? 0), have.bitrate) >= ((f.fps ?? 0), f.bitrate) { continue }
            best[side] = f
        }
        guard !best.isEmpty else { return nil }
        let videos = best.values.sorted { min($0.width ?? 0, $0.height ?? 0) < min($1.width ?? 0, $1.height ?? 0) }
        return Choice(videos: videos, audio: audio)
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
     * The master playlist: one version per video size, all with the audio,
     * the one to start with first (the biggest up to [maxShortSide], nil:
     * 1080p), the sizes above [dropAbove] left out if given (unless that
     * leaves none). [uri] names each format's own playlist.
     */
    public static func masterPlaylist(_ choice: Choice, maxShortSide: Int?, dropAbove: Int? = nil, uri: (StreamFormat) -> String) -> String {
        func side(_ f: StreamFormat) -> Int { min(f.width ?? 0, f.height ?? 0) }
        var videos = choice.videos
        if let dropAbove {
            let kept = videos.filter { side($0) <= dropAbove }
            if !kept.isEmpty { videos = kept }
        }
        let limit = maxShortSide ?? 1080
        let first = videos.filter { side($0) <= limit }.max { side($0) < side($1) } ?? videos.min { side($0) < side($1) }
        let ordered = (first.map { [$0] } ?? []) + videos.filter { $0 != first }
        let audio = choice.audio
        var lines = [
            "#EXTM3U",
            "#EXT-X-VERSION:7",
            "#EXT-X-INDEPENDENT-SEGMENTS",
            "#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID=\"audio\",NAME=\"Default\",DEFAULT=YES,AUTOSELECT=YES,URI=\"\(uri(audio))\"",
        ]
        for v in ordered {
            var info = "#EXT-X-STREAM-INF:BANDWIDTH=\(max(1, v.bitrate + audio.bitrate)),CODECS=\"\(v.codecs),\(audio.codecs)\""
            if let w = v.width, let h = v.height { info += ",RESOLUTION=\(w)x\(h)" }
            if let fps = v.fps, fps > 0 { info += ",FRAME-RATE=\(fps)" }
            info += ",AUDIO=\"audio\""
            lines.append(info)
            lines.append(uri(v))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
