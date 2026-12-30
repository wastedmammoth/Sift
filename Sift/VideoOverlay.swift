import AVFoundation
import Photos
import SwiftUI

/// Sits on top of a video's still frame. Tap to play or pause.
/// There are no scrubbing controls, so swiping still works anywhere on the card.
struct VideoOverlay: View {
    let asset: PHAsset
    /// True while a sheet covers the card.
    let isCovered: Bool

    @State private var player: AVPlayer?
    @State private var isPlaying = false
    @State private var isLoading = false
    @State private var failed = false

    var body: some View {
        ZStack {
            if let player {
                PlayerSurface(player: player)
            }
            if isLoading {
                ProgressView()
                    .controlSize(.large)
            } else if failed {
                Text("Couldn't load this video. Tap to try again.")
                    .font(.subheadline.weight(.medium))
                    .padding(12)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
            } else if !isPlaying {
                Image(systemName: "play.fill")
                    .font(.title)
                    .foregroundStyle(.white)
                    .frame(width: 72, height: 72)
                    .background(.black.opacity(0.55), in: Circle())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { toggle() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isPlaying ? "Pause video" : "Play video")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { toggle() }
        .onChange(of: isCovered) { _, covered in
            if covered { pause() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { note in
            guard let player, let item = note.object as? AVPlayerItem, item === player.currentItem else { return }
            player.seek(to: .zero)
            isPlaying = false
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            pause()
        }
        .task(id: isLoading) {
            if isLoading { await load() }
        }
        .onDisappear { pause() }
    }

    private func toggle() {
        if isLoading { return }
        if isPlaying {
            pause()
        } else if player != nil {
            play()
        } else {
            failed = false
            isLoading = true // starts load(), which is cancelled if the card goes away
        }
    }

    private func load() async {
        let video = await PhotoLibrary.video(for: asset)
        guard !Task.isCancelled else { return }
        if let video {
            player = AVPlayer(playerItem: AVPlayerItem(asset: video))
            if !isCovered { play() }
        } else {
            failed = true
        }
        isLoading = false
    }

    private func play() {
        // Lets sound play even when the phone is on silent.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        player?.play()
        isPlaying = true
    }

    private func pause() {
        player?.pause()
        isPlaying = false
    }
}

private struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.isUserInteractionEnabled = false
        view.playerLayer.videoGravity = .resizeAspect
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        view.playerLayer.player = player
    }
}

extension PHAsset {
    /// "0:42", or nil for photos.
    var durationText: String? {
        guard mediaType == .video else { return nil }
        let total = Int(duration.rounded())
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = String(format: "%02d", total % 60)
        if hours > 0 {
            return "\(hours):" + String(format: "%02d", minutes) + ":" + seconds
        }
        return "\(minutes):" + seconds
    }
}
