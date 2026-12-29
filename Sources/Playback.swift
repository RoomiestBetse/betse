import AVKit
import SwiftUI

/// Finds something the Apple TV can play itself. YouTube only hands out whole files for some videos
/// (live streams, most Shorts, a few others). For the rest this returns nil and the YouTube app takes over.
enum Playback {
    struct Format: Decodable {
        struct Track: Decodable { var audioIsDefault: Bool? }
        var url, mimeType, contentLength: String?
        var height, bitrate: Int?
        var audioTrack: Track?
    }
    struct Player: Decodable {
        struct Details: Decodable { var isLive: Bool? }
        struct Streams: Decodable { var hlsManifestUrl: String?; var formats, adaptiveFormats: [Format]? }
        var videoDetails: Details?
        var streamingData: Streams?
    }

    static func find(_ id: String) async -> AVPlayerItem? {
        if let item = await direct(id) { return item }
        return await backup(id)
    }

    private static func direct(_ id: String) async -> AVPlayerItem? {
        var req = URLRequest(url: URL(string: "https://www.youtube.com/youtubei/v1/player")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 10
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("com.google.android.youtube/20.10.38 (Linux; Android 11)", forHTTPHeaderField: "User-Agent")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["videoId": id, "context": ["client": ["clientName": "ANDROID", "clientVersion": "20.10.38", "androidSdkVersion": 30, "hl": "en", "gl": "US"] as [String: Any]]] as [String: Any])
        guard let (d, _) = try? await URLSession.shared.data(for: req), let s = (try? JSONDecoder().decode(Player.self, from: d))?.streamingData else { return nil }
        if let hls = s.hlsManifestUrl.flatMap(URL.init(string:)) { return AVPlayerItem(url: hls) }
        let all = (s.adaptiveFormats ?? []).filter { $0.url != nil }
        let picture = all.filter { ($0.mimeType ?? "").contains("avc1") && ($0.height ?? 0) <= 1080 }.max { ($0.height ?? 0, $0.bitrate ?? 0) < ($1.height ?? 0, $1.bitrate ?? 0) }
        let sound = all.filter { ($0.mimeType ?? "").hasPrefix("audio/mp4") && $0.audioTrack?.audioIsDefault != false }.max { ($0.bitrate ?? 0) < ($1.bitrate ?? 0) }
        guard let picture, let sound else { return nil }
        async let a = whole(picture)
        async let b = whole(sound)
        guard let v = await a, let au = await b else { return nil }
        return try? await join(v, au)
    }

    /// The address, but only if YouTube will serve the file right to its end.
    private static func whole(_ f: Format) async -> URL? {
        guard let u = f.url.flatMap(URL.init(string:)), let n = Int(f.contentLength ?? ""), n > 2 else { return nil }
        var req = URLRequest(url: u)
        req.timeoutInterval = 8
        req.setValue("bytes=\(n - 2)-\(n - 1)", forHTTPHeaderField: "Range")
        guard let (_, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 206 else { return nil }
        return u
    }

    private static func join(_ video: URL, _ audio: URL) async throws -> AVPlayerItem? {
        let v = AVURLAsset(url: video), a = AVURLAsset(url: audio), mix = AVMutableComposition()
        guard let vt = try await v.loadTracks(withMediaType: .video).first, let at = try await a.loadTracks(withMediaType: .audio).first,
              let mv = mix.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let ma = mix.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        let vd = try await v.load(.duration), ad = try await a.load(.duration), length = CMTimeMinimum(vd, ad)
        try mv.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: vt, at: .zero)
        try ma.insertTimeRange(CMTimeRange(start: .zero, duration: length), of: at, at: .zero)
        return AVPlayerItem(asset: mix)
    }

    // MARK: backup servers (Piped, then Invidious), all asked at once
    private struct PipedStreams: Decodable { var hls: String? }
    private struct InvidiousVideo: Decodable { struct F: Decodable { var url, type: String? }; var formatStreams: [F]? }
    private static let invidious = ["https://inv.nadeko.net", "https://invidious.nerdvpn.de", "https://invidious.f5.si"]

    private static func backup(_ id: String) async -> AVPlayerItem? {
        let url = await withTaskGroup(of: URL?.self) { g -> URL? in
            for s in API.servers { g.addTask { let r: PipedStreams? = await json(s + "/streams/" + id); return r?.hls.flatMap(URL.init(string:)) } }
            for s in invidious { g.addTask { let r: InvidiousVideo? = await json(s + "/api/v1/videos/" + id); return r?.formatStreams?.last(where: { ($0.type ?? "").contains("mp4") })?.url.flatMap(URL.init(string:)) } }
            for await u in g { if let u { g.cancelAll(); return u } }
            return nil
        }
        return url.map { AVPlayerItem(url: $0) }
    }
    private static func json<T: Decodable>(_ address: String) async -> T? {
        guard let u = URL(string: address) else { return nil }
        var req = URLRequest(url: u)
        req.timeoutInterval = 6
        guard let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }

    // MARK: YouTube app
    static let links = ["youtube://watch/", "youtube://watch?v=", "youtube://www.youtube.com/watch?v=", "https://www.youtube.com/watch?v="]

    @MainActor
    static func openYouTube(_ v: Video, _ store: Store) {
        store.remember(v, at: 0)
        guard let u = URL(string: links[store.linkStyle % links.count] + v.id) else { return }
        UIApplication.shared.open(u, options: [:]) { ok in
            if !ok { Task { @MainActor in store.say("Couldn't open YouTube. Is the YouTube app installed on this Apple TV?") } }
        }
    }
}

/// Parts of a video that viewers marked as sponsors.
struct Sponsor: Decodable {
    var segment: [Double]
    var actionType: String?

    static func load(_ id: String) async -> [Sponsor] {
        var c = URLComponents(string: "https://sponsor.ajay.app/api/skipSegments")!
        c.queryItems = [URLQueryItem(name: "videoID", value: id), URLQueryItem(name: "categories", value: "[\"sponsor\",\"selfpromo\",\"interaction\"]")]
        guard let (d, _) = try? await URLSession.shared.data(from: c.url!) else { return [] }
        return ((try? JSONDecoder().decode([Sponsor].self, from: d)) ?? []).filter { $0.segment.count == 2 && ($0.actionType ?? "skip") == "skip" }
    }
}

/// Apple's own TV player, with betse's suggestions and comments in the panel below the video.
struct PlayerScreen: UIViewControllerRepresentable {
    let video: Video
    let item: AVPlayerItem
    let store: Store
    let account: Account
    let nav: Nav
    let close: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {}
    static func dismantleUIViewController(_ vc: AVPlayerViewController, coordinator: Coordinator) { coordinator.stop() }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController(), c = context.coordinator
        func info(_ id: AVMetadataIdentifier, _ text: String) -> AVMetadataItem {
            let m = AVMutableMetadataItem()
            m.identifier = id
            m.value = text as NSString
            m.extendedLanguageTag = "und"
            return m
        }
        item.externalMetadata = [info(.commonIdentifierTitle, video.title), info(.iTunesMetadataTrackSubTitle, video.channel)]
        vc.player = c.player
        func panel<V: View>(_ title: String, _ view: V) -> UIViewController {
            let h = UIHostingController(rootView: view.environmentObject(store).environmentObject(account).environmentObject(nav))
            h.title = title
            h.view.backgroundColor = .clear
            h.preferredContentSize = CGSize(width: 0, height: 480)
            return h
        }
        let pick: (Video) -> Void = { v in close(); nav.path.append(.watch(v)) }
        vc.customInfoViewControllers = [panel("Up next", Suggestions(video: video, pick: pick)), panel("Comments", CommentsList(video: video))]
        c.menu(vc)
        c.start()
        return vc
    }

    @MainActor
    final class Coordinator: NSObject {
        let p: PlayerScreen, player: AVPlayer
        private var ticker: Any?, ended: NSObjectProtocol?, sponsors: [Sponsor] = [], loop = false, sleep: Task<Void, Never>?, sleepAtEnd = false, minutes = 0, n = 0

        init(_ p: PlayerScreen) { self.p = p; player = AVPlayer(playerItem: p.item) }

        func start() {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try? AVAudioSession.sharedInstance().setActive(true)
            if let old = p.store.history.first(where: { $0 == p.video }), !p.video.isLive, old.pos > 10, old.pos < Double(max(p.video.dur, old.dur)) - 15 {
                player.seek(to: CMTime(seconds: old.pos, preferredTimescale: 600))
            } else { p.store.remember(p.video, at: 0) }
            player.play()
            if p.store.skipSponsors, !p.video.isLive { Task { sponsors = await Sponsor.load(p.video.id) } }
            ticker = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] t in MainActor.assumeIsolated { self?.tick(t.seconds) } }
            ended = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: p.item, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.finish() } }
        }
        private func tick(_ now: Double) {
            guard now.isFinite else { return }
            n += 1
            if n % 20 == 0, !p.video.isLive { p.store.remember(p.video, at: now) }
            if let i = sponsors.firstIndex(where: { now >= $0.segment[0] && now < $0.segment[1] - 0.5 }) {
                let end = sponsors.remove(at: i).segment[1]
                player.seek(to: CMTime(seconds: end, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            }
        }
        private func finish() {
            if loop { player.seek(to: .zero); player.play(); return }
            p.store.remember(p.video, at: 0)
            let next = p.store.autoplay && !sleepAtEnd ? p.store.queue.first : nil
            p.close()
            if let next { p.store.queue.removeFirst(); p.nav.path.append(.watch(next)) }
        }
        func stop() {
            let now = player.currentTime().seconds
            if now.isFinite, !p.video.isLive, now < (p.item.duration.seconds.isFinite ? p.item.duration.seconds - 2 : .infinity) { p.store.remember(p.video, at: now) }
            if let ticker { player.removeTimeObserver(ticker) }
            if let ended { NotificationCenter.default.removeObserver(ended) }
            ticker = nil; ended = nil
            sleep?.cancel()
            player.pause()
            player.replaceCurrentItem(with: nil)
        }
        func menu(_ vc: AVPlayerViewController) {
            let v = p.video, store = p.store, account = p.account
            let like = UIAction(title: "Like", image: UIImage(systemName: store.liked.contains(v) ? "hand.thumbsup.fill" : "hand.thumbsup")) { [weak self, weak vc] _ in account.toggleLike(v); if let vc { self?.menu(vc) } }
            let save = UIAction(title: "Watch later", image: UIImage(systemName: store.later.contains(v) ? "bookmark.fill" : "bookmark")) { [weak self, weak vc] _ in store.toggleLater(v); if let vc { self?.menu(vc) } }
            let repeatIt = UIAction(title: "Loop", image: UIImage(systemName: loop ? "repeat.circle.fill" : "repeat")) { [weak self, weak vc] _ in self?.loop.toggle(); if let vc { self?.menu(vc) } }
            let times = [0, 15, 30, 45, 60, -1].map { m in
                UIAction(title: m == 0 ? "Off" : m < 0 ? "End of video" : "\(m) minutes", state: m == minutes ? .on : .off) { [weak self, weak vc] _ in self?.sleepIn(m); if let vc { self?.menu(vc) } }
            }
            vc.transportBarCustomMenuItems = [like, save, repeatIt, UIMenu(title: "Sleep timer", image: UIImage(systemName: minutes == 0 ? "moon" : "moon.fill"), options: .singleSelection, children: times)]
        }
        private func sleepIn(_ m: Int) {
            minutes = m
            sleepAtEnd = m < 0
            sleep?.cancel()
            guard m > 0 else { return }
            sleep = Task { [weak self] in
                try? await Task.sleep(for: .seconds(m * 60))
                if !Task.isCancelled { self?.player.pause() }
            }
        }
    }
}
