import SwiftUI

/**
 * What a double tap on a Short shows where the finger was, as it likes the
 * Short: one of five, picked at random each time.
 */
enum LikeAnimation: CaseIterable {
    /** A big thumbs up pops in with a wiggle and floats away. */
    case thumbsUp
    /** A heart, tilted, drops onto the screen and rises off it. */
    case heart
    /** A thumbs up with confetti bursting out of it. */
    case confetti
    /** A stream of small hearts swaying up the screen. */
    case risingHearts
    /** Rings spread out from a thumbs up, like a drop in water. */
    case ripple

    /** How long it plays, in seconds. */
    var duration: Double {
        switch self {
        case .thumbsUp, .heart, .ripple: return 0.9
        case .confetti: return 1.0
        case .risingHearts: return 1.5
        }
    }

    /** The symbol it shows with Reduce motion, in place of the animation. */
    var symbol: String {
        switch self {
        case .heart, .risingHearts: return "heart.fill"
        default: return "hand.thumbsup.fill"
        }
    }

    @MainActor private static var last: LikeAnimation?

    /** One at random, never the same twice in a row. */
    @MainActor
    static func pick() -> LikeAnimation {
        let next = allCases.filter { $0 != last }.randomElement() ?? .thumbsUp
        last = next
        return next
    }
}

/** One animation playing at a point on the Short. */
struct LikeBurst: Identifiable, Equatable {
    let id = UUID()
    let style: LikeAnimation
    let point: CGPoint
    let start = Date()
    /** Reduce motion: the symbol fades in and out where it is. */
    let reduced: Bool
    /** The tilt and the particles' paths come from this, so they hold still from frame to frame. */
    let seed = UInt64.random(in: 1...UInt64.max)

    var duration: Double { reduced ? 0.8 : style.duration }
}

/** The animations playing on a Short; they let every touch through. */
struct LikeBurstLayer: View {
    let bursts: [LikeBurst]

    var body: some View {
        TimelineView(.animation) { context in
            ZStack {
                ForEach(bursts) { burst in
                    let t = min(1, max(0, context.date.timeIntervalSince(burst.start) / burst.duration))
                    LikeBurstView(burst: burst, t: t)
                        .position(burst.point)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/** One animation at a moment [t] from 0 (the tap) to 1 (gone). */
private struct LikeBurstView: View {
    let burst: LikeBurst
    let t: Double

    var body: some View {
        if burst.reduced {
            ReducedBurst(symbol: burst.style.symbol, t: t)
        } else {
            switch burst.style {
            case .thumbsUp: ThumbsUpBurst(t: t, seed: burst.seed)
            case .heart: HeartBurst(t: t, seed: burst.seed)
            case .confetti: ConfettiBurst(t: t, seed: burst.seed)
            case .risingHearts: RisingHeartsBurst(t: t, seed: burst.seed)
            case .ripple: RippleBurst(t: t)
            }
        }
    }
}

// ------------------------------------------------------------ the styles --

private enum LikeColors {
    static let orange = Color(argb: KColors.orange)
    static let amber = Color(argb: 0xFFB13D)
    static let pink = Color(argb: 0xFF2D55)
    static let rose = Color(argb: 0xFF6B8E)
    static let red = Color(argb: 0xFF3B30)
    static let purple = Color(argb: 0xBF5AF2)
    static let yellow = Color(argb: 0xFFD60A)
    static let cyan = Color(argb: 0x5AC8FA)
    static let green = Color(argb: 0x45D67A)
}

private struct ThumbsUpBurst: View {
    let t: Double
    let seed: UInt64

    var body: some View {
        var random = SeededRandom(seed)
        let tilt = random.range(-12, 12)
        let pop = Ease.outBack(Ease.span(t, 0, 0.32), 2.2)
        let settle = Ease.span(t, 0.12, 0.6)
        // Swings in from the left and wobbles to rest, a thumbs up given with a flick.
        let swing = -32 * (1 - Ease.outCubic(Ease.span(t, 0, 0.3)))
        let wobble = sin(settle * .pi * 3) * 10 * (1 - settle)
        let leave = Ease.inCubic(Ease.span(t, 0.62, 1))
        let scale = CGFloat(max(0.001, pop * (1 + 0.25 * leave)))
        let angle: Double = tilt + swing + wobble
        Image(systemName: "hand.thumbsup.fill")
            .font(.system(size: 96, weight: .semibold))
            .foregroundStyle(LinearGradient(colors: [LikeColors.amber, LikeColors.orange], startPoint: .top, endPoint: .bottom))
            .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
            .scaleEffect(scale, anchor: .bottom)
            .rotationEffect(.degrees(angle), anchor: .bottom)
            .offset(y: CGFloat(-90 * leave))
            .opacity(Ease.span(t, 0, 0.06) * (1 - leave))
    }
}

private struct HeartBurst: View {
    let t: Double
    let seed: UInt64

    var body: some View {
        var random = SeededRandom(seed)
        let tilt = random.range(-22, 22)
        // Drops from big onto the screen, squashes a little, then rises off it growing.
        let land = Ease.outCubic(Ease.span(t, 0, 0.2))
        let squash = sin(Ease.span(t, 0.2, 0.4) * .pi) * 0.12
        let leave = Ease.span(t, 0.55, 1)
        let scale = CGFloat((1.7 - 0.7 * land) * (1 + squash) * (1 + 0.7 * Ease.inOut(leave)))
        Image(systemName: "heart.fill")
            .font(.system(size: 100))
            .foregroundStyle(LinearGradient(colors: [LikeColors.rose, LikeColors.pink], startPoint: .top, endPoint: .bottom))
            .shadow(color: LikeColors.pink.opacity(0.45), radius: 14)
            .scaleEffect(scale)
            .rotationEffect(.degrees(tilt))
            .offset(y: CGFloat(-140 * Ease.inOut(leave)))
            .opacity(land * (1 - Ease.inCubic(leave)))
    }
}

private struct ConfettiBurst: View {
    let t: Double
    let seed: UInt64

    private static let palette = [LikeColors.orange, LikeColors.yellow, LikeColors.pink, LikeColors.cyan, LikeColors.green, LikeColors.purple, Color.white]

    var body: some View {
        var random = SeededRandom(seed)
        let count = 18
        let turn = random.range(0, 2 * .pi)
        let pieces: [Piece] = (0..<count).map { i in
            Piece(
                angle: turn + Double(i) / Double(count) * 2 * .pi + random.range(-0.18, 0.18),
                distance: random.range(80, 160),
                size: random.range(7, 12),
                spin: random.range(-600, 600),
                shape: i % 3,
                color: Self.palette[Int(random.range(0, Double(Self.palette.count) - 0.001))]
            )
        }
        let p = Ease.span(t, 0.03, 1)
        let reach = Ease.outCubic(p)
        let fall = 70 * p * p
        ZStack {
            ForEach(pieces.indices, id: \.self) { i in
                let piece = pieces[i]
                let x = CGFloat(cos(piece.angle) * piece.distance * reach)
                let y = CGFloat(sin(piece.angle) * piece.distance * reach + fall)
                piece.view
                    .rotationEffect(.degrees(piece.spin * p))
                    .scaleEffect(CGFloat(min(1, p * 8)))
                    .offset(x: x, y: y)
                    .opacity(1 - Ease.span(p, 0.55, 1))
            }
            Image(systemName: "hand.thumbsup.fill")
                .font(.system(size: 70, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.35), radius: 10, y: 3)
                .scaleEffect(max(0.001, Ease.outBack(Ease.span(t, 0, 0.26), 2.4)))
                .opacity(1 - Ease.span(t, 0.55, 0.85))
        }
    }

    private struct Piece {
        let angle: Double
        let distance: Double
        let size: Double
        let spin: Double
        let shape: Int
        let color: Color

        @ViewBuilder var view: some View {
            switch shape {
            case 0: Circle().fill(color).frame(width: size, height: size)
            case 1: RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: size * 0.55, height: size * 1.4)
            default: Image(systemName: "star.fill").font(.system(size: size * 1.3)).foregroundStyle(color)
            }
        }
    }
}

private struct RisingHeartsBurst: View {
    let t: Double
    let seed: UInt64

    private static let palette = [LikeColors.pink, LikeColors.red, LikeColors.orange, LikeColors.purple, LikeColors.yellow, LikeColors.rose]

    var body: some View {
        var random = SeededRandom(seed)
        let hearts: [Floater] = (0..<8).map { i in
            Floater(
                delay: Double(i) * 0.06,
                rise: random.range(180, 290),
                drift: random.range(-34, 34),
                sway: random.range(10, 24),
                waves: random.range(1.4, 2.4),
                phase: random.range(0, 2 * .pi),
                size: random.range(22, 40),
                color: Self.palette[i % Self.palette.count]
            )
        }
        ZStack {
            ForEach(hearts.indices, id: \.self) { i in
                let heart = hearts[i]
                let p = Ease.span(t, heart.delay, heart.delay + 0.58)
                let wave: Double = p * .pi * heart.waves + heart.phase
                let sway: Double = (sin(wave) - sin(heart.phase)) * heart.sway
                let x = CGFloat(sway + heart.drift * p)
                let y = CGFloat(-heart.rise * p * (2 - p))
                let grow = CGFloat(max(0.001, Ease.outBack(Ease.span(p, 0, 0.22))))
                Image(systemName: "heart.fill")
                    .font(.system(size: CGFloat(heart.size)))
                    .foregroundStyle(heart.color)
                    .shadow(color: .black.opacity(0.25), radius: 4)
                    .scaleEffect(grow)
                    .rotationEffect(.degrees(cos(wave) * 14))
                    .offset(x: x, y: y)
                    .opacity(p > 0 ? 1 - Ease.span(p, 0.55, 1) : 0)
            }
        }
    }

    private struct Floater {
        let delay: Double
        let rise: Double
        let drift: Double
        let sway: Double
        let waves: Double
        let phase: Double
        let size: Double
        let color: Color
    }
}

private struct RippleBurst: View {
    let t: Double

    var body: some View {
        let glow = Ease.span(t, 0, 0.55)
        let glowSize = CGFloat(2 * (12 + 74 * Ease.outCubic(glow)))
        ZStack {
            Circle()
                .fill(LikeColors.orange.opacity(0.32 * (1 - glow)))
                .frame(width: glowSize, height: glowSize)
            ForEach(0..<3, id: \.self) { i in
                let p = Ease.span(t, Double(i) * 0.13, Double(i) * 0.13 + 0.62)
                let size = CGFloat(2 * (20 + 125 * Ease.outCubic(p)))
                let line = CGFloat(0.5 + 4 * (1 - p))
                Circle()
                    .stroke(i == 1 ? LikeColors.orange : Color.white, lineWidth: line)
                    .frame(width: size, height: size)
                    .opacity(p > 0 ? 0.9 * (1 - p) : 0)
            }
            Image(systemName: "hand.thumbsup.fill")
                .font(.system(size: 72, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.35), radius: 10, y: 3)
                .scaleEffect(max(0.001, Ease.outBack(Ease.span(t, 0.02, 0.3), 2.5)))
                .opacity(1 - Ease.span(t, 0.62, 0.95))
        }
    }
}

/** Reduce motion: the symbol fades in and out, without moving or growing. */
private struct ReducedBurst: View {
    let symbol: String
    let t: Double

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 84, weight: .semibold))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.35), radius: 10, y: 3)
            .opacity(min(Ease.span(t, 0, 0.2), 1 - Ease.span(t, 0.65, 1)))
    }
}

#if DEBUG
/** For CI's screenshots: each animation at three moments, side by side. */
struct LikeAnimationGallery: View {
    private static let moments: [Double] = [0.12, 0.35, 0.65]

    var body: some View {
        VStack(spacing: 6) {
            ForEach(LikeAnimation.allCases, id: \.self) { style in
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(describing: style))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.7))
                    HStack(spacing: 0) {
                        ForEach(Self.moments, id: \.self) { t in
                            // In an overlay, so the animation's own size never widens the cell.
                            Color.clear
                                .frame(maxWidth: .infinity)
                                .frame(height: 130)
                                .overlay {
                                    LikeBurstView(burst: LikeBurst(style: style, point: .zero, reduced: false), t: t)
                                        .scaleEffect(0.42)
                                        .offset(y: style == .risingHearts ? 50 : 0)
                                }
                                .clipped()
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 60)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.black)
    }
}
#endif

// --------------------------------------------------------------- helpers --

/** Easing curves on 0…1. */
enum Ease {
    /** Where [t] is between [a] and [b], from 0 to 1. */
    static func span(_ t: Double, _ a: Double, _ b: Double) -> Double {
        min(1, max(0, (t - a) / (b - a)))
    }

    static func outCubic(_ x: Double) -> Double { 1 - pow(1 - x, 3) }

    static func inCubic(_ x: Double) -> Double { x * x * x }

    static func inOut(_ x: Double) -> Double {
        x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2
    }

    /** Goes past 1 and comes back; [overshoot] says how far. */
    static func outBack(_ x: Double, _ overshoot: Double = 1.70158) -> Double {
        let c = overshoot + 1
        return 1 + c * pow(x - 1, 3) + overshoot * pow(x - 1, 2)
    }
}

/** Numbers that look random but come out the same for the same seed (SplitMix64). */
struct SeededRandom {
    private var state: UInt64

    init(_ seed: UInt64) { state = seed }

    /** 0 up to 1. */
    mutating func next() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) / Double(UInt64(1) << 53)
    }

    mutating func range(_ low: Double, _ high: Double) -> Double {
        low + (high - low) * next()
    }
}
