import SwiftUI
import AVKit

/// Playback screen. Strategy:
/// 1. Try to get direct stream URLs from a Piped instance (ad-free, native AVPlayer).
/// 2. If all instances fail, fall back to the YouTube embedded player in a
///    WKWebView (embeds are treated more leniently than the main site).
struct PlayerView: View {
    let videoID: String
    let title: String

    @State private var player: AVPlayer?
    @State private var loadState: LoadState = .loading

    enum LoadState {
        case loading
        case native(AVPlayer)
        case embed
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
            case .embed:
                EmbeddedYouTubePlayer(videoID: videoID)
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
        // All Piped instances failed → embedded player fallback.
        loadState = .embed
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

/// Fallback: YouTube's embed player inside a WKWebView.
struct EmbeddedYouTubePlayer: View {
    let videoID: String

    var body: some View {
        WebView(url: URL(string: "https://www.youtube.com/embed/\(videoID)?autoplay=1")!)
            .ignoresSafeArea()
    }
}

#if canImport(UIKit)
import WebKit
import UIKit

struct WebView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.scrollView.isScrollEnabled = false
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        uiView.load(URLRequest(url: url))
    }
}
#endif