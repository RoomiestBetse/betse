import SwiftUI
import AVKit

/// Playback screen. Strategy:
/// 1. Try Piped instances for direct stream URLs (ad-free native playback).
/// 2. Fall back to Invidious instances.
/// 3. If everything fails, show a retry screen.
///
/// Note: no WKWebView fallback here — WebKit is not available on tvOS.
struct PlayerView: View {
    let videoID: String
    let title: String

    @State private var player: AVPlayer?
    @State private var loadState: LoadState = .loading

    enum LoadState {
        case loading
        case native(AVPlayer)
        case failed
    }

    var body: some View {
        ZStack {
            switch loadState {
            case .loading:
                ProgressView("Finding stream…")
                    .foregroundStyle(.secondary)
            case .native(let player):
                PlayerViewControllerRepresentable(player: player)
                    .ignoresSafeArea()
            case .failed:
                VStack(spacing: 12) {
                    Text("Couldn't load this video").font(.headline)
                    Text("All backends failed — try again in a moment.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Retry") { Task { await loadStream() } }
                }
            }
        }
        .navigationTitle(title)
        .task { await loadStream() }
    }

    private func loadStream() async {
        loadState = .loading

        // Layer 1: Piped instances
        for instance in PipedClient.fallbackInstances {
            guard let url = URL(string: instance) else { continue }
            do {
                let streams = try await PipedClient(baseURL: url).streams(videoID: videoID)
                if let videoURL = URL(string: streams.video) {
                    let player = AVPlayer(url: videoURL)
                    loadState = .native(player)
                    player.play()
                    return
                }
            } catch { continue }
        }

        // Layer 2: Invidious instances
        do {
            let streams = try await InvidiousClient.streams(videoID: videoID)
            if let videoURL = URL(string: streams.video) {
                let player = AVPlayer(url: videoURL)
                loadState = .native(player)
                player.play()
                return
            }
        } catch { /* fall through */ }

        loadState = .failed
    }
}

/// AVPlayerViewController wrapper — the standard tvOS way to do video playback.
/// Gives us native tvOS playback UI (and PiP-style behavior on tvOS 15+).
struct PlayerViewControllerRepresentable: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.player = player
        return vc
    }

    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {
        vc.player = player
    }
}