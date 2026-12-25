import AVKit
import AppKit
import LayerCore
import SwiftUI

/// One player per visible item. Scope access remains live while the player
/// uses the original. Never start playback because the user pressed Space.
@MainActor
final class Playback: ObservableObject {
    let player = AVPlayer()
    #if DEBUG || LAYER_QA
    static weak var active: Playback?
    #endif
    private var observer: Any?
    private var status: NSKeyValueObservation?
    private var failed: NSKeyValueObservation?
    private var lease: FileLease?
    @Published private(set) var started = false
    @Published private(set) var playing = false
    @Published private(set) var problem = false
    @Published private(set) var time: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var cover: CGImage?

    func setup(_ file: FileLease, card: Card, video: Bool) async {
        release()
        lease = file
        #if DEBUG || LAYER_QA
        Self.active = self
        #endif
        started = false
        problem = false
        time = 0
        duration = 0
        cover = FilePreviews.shared.cached(card)?.image
        let asset = AVURLAsset(url: file.url)
        let item = AVPlayerItem(asset: asset)
        player.replaceCurrentItem(with: item)
        failed = item.observe(\.status, options: [.initial, .new]) { [weak self] observed, _ in
            guard observed.status == .failed else { return }
            Task { @MainActor in
                if self?.player.currentItem === observed { self?.problem = true }
            }
        }
        status = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] p, _ in
            Task { @MainActor in
                if p.timeControlStatus == .playing { self?.started = true }
                self?.playing = p.timeControlStatus != .paused
            }
        }
        if !video {
            observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 6), queue: .main) {
                [weak self] stamp in
                guard stamp.seconds.isFinite else { return }
                MainActor.assumeIsolated { self?.time = max(0, stamp.seconds) }
            }
        }
        let length = (try? await asset.load(.duration))?.seconds ?? 0
        guard !Task.isCancelled else { return }
        if length.isFinite, length > 0, length < 1e9 { duration = length }
        if cover == nil { cover = await FilePreviews.shared.load(card)?.image }
        guard !Task.isCancelled, video else { return }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = .init(width: 2360, height: 1600)
        let when = CMTime(seconds: min(0.35, duration * 0.07), preferredTimescale: 600)
        if let poster = try? await generator.image(at: when), !Task.isCancelled, !started { cover = poster.image }
    }
    func toggle() {
        if playing {
            player.pause()
            return
        }
        if duration > 0 && player.currentTime().seconds >= duration - 0.03 { seek(0) }
        player.play()
    }
    func seek(_ t: Double) {
        time = max(0, min(t, duration))
        player.seek(to: CMTime(seconds: time, preferredTimescale: 600))
    }
    func release() {
        if let observer {
            player.removeTimeObserver(observer)
            self.observer = nil
        }
        status = nil
        failed = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        lease = nil
        #if DEBUG || LAYER_QA
        if Self.active === self { Self.active = nil }
        #endif
        cover = nil
    }
}

struct MediaPlayer: View {
    let card: Card
    let lease: FileLease
    var video: Bool
    let useQuickLook: () -> Void
    @StateObject private var playback = Playback()
    @EnvironmentObject private var controls: PreviewControls
    @State private var seekTo: Double?
    @State private var volume = 1.0

    var body: some View {
        ZStack {
            if video {
                QuickPlayer(player: playback.player)
                if !playback.started && !playback.problem {
                    Button {
                        playback.toggle()
                    } label: {
                        ZStack {
                            Color.black
                            if let cover = playback.cover {
                                Image(decorative: cover, scale: 1).resizable().interpolation(.high).scaledToFit()
                            }
                            Image(systemName: "play.fill").font(.system(size: 26, weight: .semibold))
                                .offset(x: 2).frame(width: 74, height: 74)
                                .background(.black.opacity(0.46), in: Circle()).frosted(37, tint: 0.25, interactive: true)
                                .shadow(color: .black.opacity(0.21), radius: 10, y: 5)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("播放视频")
                }
            } else {
                audio
            }
            if playback.problem {
                VStack(spacing: 16) {
                    Text("当前音视频无法播放").font(.headline)
                    Button("试用系统快速查看", action: useQuickLook)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(0x17191C))
            }
        }
        .task(id: lease.url) { await playback.setup(lease, card: card, video: video) }
        .onReceive(controls.action) { event in if case .play = event { playback.toggle() } }
        .onDisappear { playback.release() }
    }
    private func time(_ t: Double) -> String {
        guard t.isFinite, t >= 0, t < 1e9 else { return "––:––" }
        let x = Int(t)
        return x >= 3600
            ? String(format: "%d:%02d:%02d", x / 3600, x / 60 % 60, x % 60) : String(format: "%d:%02d", x / 60, x % 60)
    }
    private var audio: some View {
        GeometryReader { proxy in
            let coverSize = min(245, max(64, proxy.size.height - 256))
            ZStack {
                LinearGradient(
                    colors: [Color(0x314858), Color(0x111824)], startPoint: .topLeading, endPoint: .bottomTrailing)
                if let cover = playback.cover {
                    Image(decorative: cover, scale: 1).resizable().scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height).clipped().blur(radius: 54).opacity(0.42)
                }
                VStack(spacing: 16) {
                    if proxy.size.height >= 312 {
                        Group {
                            if let cover = playback.cover {
                                Image(decorative: cover, scale: 1).resizable().scaledToFill()
                            } else {
                                Image(systemName: "waveform").font(.system(size: coverSize * 0.36, weight: .regular))
                                    .frame(width: coverSize, height: coverSize).frosted(coverSize * 0.12, tint: 0.22)
                            }
                        }.frame(width: coverSize, height: coverSize)
                            .clipShape(RoundedRectangle(cornerRadius: coverSize * 0.12)).shadow(
                                color: .black.opacity(0.3), radius: 18, y: 8)
                    }
                    Text(card.title).font(.title2.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                    VStack(spacing: 3) {
                        Slider(
                            value: Binding(
                                get: { min(seekTo ?? playback.time, max(0.01, playback.duration)) },
                                set: { seekTo = $0 }), in: 0...max(0.01, playback.duration),
                            onEditingChanged: { active in
                                if !active, let seekTo {
                                    playback.seek(seekTo)
                                    self.seekTo = nil
                                }
                            }
                        ).disabled(playback.duration <= 0).tint(.white).accessibilityLabel("播放进度")
                        HStack {
                            Text(time(seekTo ?? playback.time))
                            Spacer()
                            Text(time(playback.duration))
                        }
                        .font(.system(size: 12)).monospacedDigit().foregroundStyle(.white.opacity(0.85))
                    }
                    HStack(spacing: 20) {
                        ToolButton("gobackward.10", "后退十秒", side: 42, point: 23) { playback.seek(playback.time - 10) }
                        ToolButton(
                            playback.playing ? "pause.fill" : "play.fill", playback.playing ? "暂停" : "播放",
                            side: 56, point: 23
                        ) { playback.toggle() }.frosted(28, tint: 0.25, interactive: true)
                        ToolButton("goforward.10", "前进十秒", side: 42, point: 23) { playback.seek(playback.time + 10) }
                    }
                    if proxy.size.height > 220 {
                        HStack(spacing: 10) {
                            Image(systemName: "speaker.fill")
                            Slider(value: $volume, in: 0...1).tint(.white).controlSize(.small).accessibilityLabel("播放器音量")
                                .onChange(of: volume) { _, v in playback.player.volume = Float(v) }
                            Image(systemName: "speaker.wave.3.fill")
                        }.frame(width: 228).foregroundStyle(.white.opacity(0.7))
                    }
                }.padding(22).frame(maxWidth: 490)
            }.frame(width: proxy.size.width, height: proxy.size.height).clipped()
        }
    }
}

private struct QuickPlayer: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .floating
        view.showsFullScreenToggleButton = false
        view.showsSharingServiceButton = false
        view.showsFrameSteppingButtons = true
        view.videoGravity = .resizeAspect
        return view
    }
    func updateNSView(_ view: AVPlayerView, context: Context) { if view.player !== player { view.player = player } }
    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) { view.player = nil }
}
