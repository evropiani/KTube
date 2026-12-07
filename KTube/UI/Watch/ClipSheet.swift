import SwiftUI
import UIKit

/**
 * Clip: pick a part of the video (up to three minutes) and save it as a video
 * of its own. The part plays over and over while you choose.
 */
struct ClipSheet: View {
    @Environment(\.theme) private var theme
    @Environment(\.dismiss) private var dismiss
    @State private var start: Double = 0
    @State private var end: Double = 30
    @State private var window: ClosedRange<Double> = 0...180
    @State private var ready = false
    @State private var resultURL: URL?

    var body: some View {
        let c = theme.colors
        let model = AppModel.shared
        let player = model.player
        let clips = model.clips
        VStack(spacing: 0) {
            SheetHeader(title: "Clip", subtitle: "\(Format.clock(end - start)) long")
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if player.video?.isLive == true {
                        EmptyState(icon: "scissors", title: "Live streams can't be clipped", message: "Clip it once the stream has ended.")
                    } else if ready {
                        HStack {
                            TimeBox(title: "Start", time: start) { start = max(window.lowerBound, min(player.time, end - ClipExporter.minLength)); preview() }
                            Spacer()
                            TimeBox(title: "End", time: end) { end = min(window.upperBound, max(player.time, start + ClipExporter.minLength)); preview() }
                        }
                        ClipRangePicker(start: $start, end: $end, window: window) { preview() }
                            .frame(height: 64)
                        HStack(spacing: 10) {
                            Nudge(icon: "gobackward", title: "Earlier") { shiftWindow(-90) }
                                .disabled(window.lowerBound <= 0)
                            Spacer()
                            Text("\(Format.clock(window.lowerBound)) – \(Format.clock(window.upperBound))")
                                .font(KFont.labelSmall.monospacedDigit())
                                .foregroundStyle(c.ink3)
                            Spacer()
                            Nudge(icon: "goforward", title: "Later") { shiftWindow(90) }
                                .disabled(window.upperBound >= player.duration)
                        }
                        Text("Tap Start or End to set it to where the video is now. The part you pick plays over and over until you save.")
                            .font(KFont.labelMedium)
                            .foregroundStyle(c.ink3)

                        Picker("Quality", selection: Binding(
                            get: { model.settings.settings.clipQuality },
                            set: { value in model.settings.update { $0.clipQuality = value } }
                        )) {
                            ForEach([VideoQuality.p1080, .p720, .p480, .p360]) { q in Text(q.label).tag(q) }
                        }
                        .pickerStyle(.segmented)
                        Toggle("Save to Photos too", isOn: Binding(
                            get: { model.settings.settings.clipsToPhotos },
                            set: { value in model.settings.update { $0.clipsToPhotos = value } }
                        ))
                        .tint(c.accent)
                        .font(KFont.bodyMedium)

                        if clips.working {
                            VStack(alignment: .leading, spacing: 8) {
                                ProgressView(value: max(0.05, clips.progress))
                                    .tint(c.accent)
                                HStack {
                                    Text("Making the clip…").font(KFont.labelMedium).foregroundStyle(c.ink2)
                                    Spacer()
                                    Button("Cancel") { clips.cancel() }.font(KFont.labelLarge)
                                }
                            }
                        } else if let resultURL {
                            HStack(spacing: 10) {
                                WideButton(title: "Share Clip", icon: "square.and.arrow.up", prominent: true) {
                                    model.ui.shareItem = ShareItem(items: [resultURL])
                                    dismiss()
                                }
                                WideButton(title: "New Clip", icon: "scissors", prominent: false) {
                                    self.resultURL = nil
                                }
                            }
                        } else {
                            WideButton(title: "Save Clip", icon: "scissors", prominent: true) { save() }
                        }
                        Button {
                            if let video = player.video {
                                model.ui.shareItem = ShareItem(items: [Links.share(videoId: video.id, at: Int(start))])
                                dismiss()
                            }
                        } label: {
                            Label("Share a link from \(Format.clock(start)) instead", systemImage: "link")
                                .font(KFont.labelLarge)
                                .foregroundStyle(c.accent)
                        }
                    } else {
                        ProgressView().frame(maxWidth: .infinity).padding(30)
                    }
                }
                .padding(16)
            }
        }
        .background(c.background)
        .onAppear(perform: setUp)
        .onDisappear { AppModel.shared.player.loopRange = nil }
    }

    private func setUp() {
        let player = AppModel.shared.player
        let duration = max(player.duration, 1)
        let now = player.time
        start = max(0, now - 10)
        end = min(duration, start + 30)
        if end - start < 30 { start = max(0, end - 30) }
        let center = (start + end) / 2
        let lower = max(0, min(center - 90, duration - 180))
        window = lower...min(duration, lower + 180)
        ready = true
        preview()
    }

    private func shiftWindow(_ by: Double) {
        let duration = max(AppModel.shared.player.duration, 1)
        let lower = max(0, min(window.lowerBound + by, duration - 180))
        window = lower...min(duration, lower + 180)
        let length = end - start
        start = max(window.lowerBound, min(start + by, window.upperBound - length))
        end = min(window.upperBound, start + length)
        preview()
    }

    private func preview() {
        let player = AppModel.shared.player
        player.loopRange = start...end
        if player.time < start || player.time > end { player.seek(to: start) }
        if !player.isPlaying { player.resume() }
    }

    private func save() {
        let model = AppModel.shared
        guard let video = model.player.video else { return }
        model.clips.export(video, range: start...end, stream: model.player.stream) { url in
            resultURL = url
        }
    }
}

private struct TimeBox: View {
    @Environment(\.theme) private var theme
    let title: String
    let time: Double
    let action: () -> Void

    var body: some View {
        let c = theme.colors
        Button {
            Haptics.select()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(KFont.labelSmall).foregroundStyle(c.ink3)
                Text(Format.clock(time)).font(.system(size: 22, weight: .bold).monospacedDigit()).foregroundStyle(c.ink)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(c.glassStrong))
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityHint("Sets the \(title.lowercased()) to where the video is now.")
    }
}

private struct Nudge: View {
    @Environment(\.theme) private var theme
    let icon: String
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(KFont.labelLarge)
                .foregroundStyle(theme.colors.accent)
        }
    }
}

/** A strip of pictures from the video with the chosen part framed; drag either end. */
private struct ClipRangePicker: View {
    @Environment(\.theme) private var theme
    @Binding var start: Double
    @Binding var end: Double
    let window: ClosedRange<Double>
    let changed: () -> Void

    var body: some View {
        let c = theme.colors
        let player = AppModel.shared.player
        let span = max(1, window.upperBound - window.lowerBound)
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let x0 = CGFloat((start - window.lowerBound) / span) * width
            let x1 = CGFloat((end - window.lowerBound) / span) * width
            ZStack(alignment: .topLeading) {
                // The pictures along the window.
                HStack(spacing: 0) {
                    let count = 8
                    ForEach(0..<count, id: \.self) { i in
                        let t = window.lowerBound + span * (Double(i) + 0.5) / Double(count)
                        if let board = player.stream?.storyboard, let frame = board.frame(at: t) {
                            StoryboardFrame(url: frame.url, column: frame.column, row: frame.row, board: board, width: width / CGFloat(count))
                                .frame(width: width / CGFloat(count), height: height)
                                .clipped()
                        } else {
                            Rectangle().fill(c.glassStrong).frame(width: width / CGFloat(count), height: height)
                        }
                    }
                }
                .frame(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                // Dimmed outside the clip.
                Rectangle().fill(.black.opacity(0.55)).frame(width: max(0, x0), height: height)
                Rectangle().fill(.black.opacity(0.55)).frame(width: max(0, width - x1), height: height).offset(x: x1)
                // The frame around the clip.
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(c.accent, lineWidth: 3)
                    .frame(width: max(8, x1 - x0), height: height)
                    .offset(x: x0)
                    .allowsHitTesting(false)
                // Where the video is now.
                if player.time >= window.lowerBound && player.time <= window.upperBound {
                    Rectangle().fill(.white)
                        .frame(width: 2, height: height + 8)
                        .offset(x: CGFloat((player.time - window.lowerBound) / span) * width - 1, y: -4)
                        .allowsHitTesting(false)
                }
                handle(at: x0, height: height) { x in
                    let t = window.lowerBound + Double(max(0, min(width, x)) / width) * span
                    start = max(window.lowerBound, min(t, end - ClipExporter.minLength))
                    if end - start > ClipExporter.maxLength { end = start + ClipExporter.maxLength }
                }
                handle(at: x1, height: height) { x in
                    let t = window.lowerBound + Double(max(0, min(width, x)) / width) * span
                    end = min(window.upperBound, max(t, start + ClipExporter.minLength))
                    if end - start > ClipExporter.maxLength { start = end - ClipExporter.maxLength }
                }
            }
            .coordinateSpace(name: "clipstrip")
        }
    }

    private func handle(at x: CGFloat, height: CGFloat, move: @escaping (CGFloat) -> Void) -> some View {
        Capsule()
            .fill(theme.colors.accent)
            .frame(width: 12, height: height + 12)
            .overlay(Capsule().fill(.white).frame(width: 3, height: 18))
            .frame(width: 44, height: height + 12)
            .contentShape(Rectangle())
            .offset(x: x - 22, y: -6)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("clipstrip"))
                    .onChanged { value in move(value.location.x) }
                    .onEnded { _ in
                        Haptics.select()
                        changed()
                    }
            )
    }
}
