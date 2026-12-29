import AVKit
import SwiftUI

/// Shorts, one at a time. Up and down change the Short, Select pauses.
struct ShortsPage: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var account: Account
    @State private var list: [Video] = []
    @State private var at = 0
    @State private var player = AVPlayer()
    @State private var problem = ""
    @State private var state = "loading"
    @FocusState private var focused: Bool
    private let starters = ["UCX6OQ3DkcsbYNE6H8uQQuVA", "UCY1kMZp36IQSyNx_9h4mpCg", "UCAuUUnT6oDeKwE6v1NGQxug"]

    var body: some View {
        HStack(spacing: 50) {
            Spacer()
            if list.isEmpty { VStack(spacing: 24) { if problem.isEmpty { ProgressView() } else { Text(problem).font(.system(size: 28)); Button("Try again") { Task { await load() } }.buttonStyle(Glass()) } } } else {
                let v = list[at]
                Button { select(v) } label: {
                    ZStack {
                        Pic(v.thumbs)
                        if state == "ready" { VideoSurface(player: player) } else if state == "loading" { ProgressView() } else { Text("Press Select to open in YouTube").font(.system(size: 25, weight: .semibold)).padding(20).background(.black.opacity(0.75), in: Capsule()) }
                    }
                    .frame(width: 534, height: 950).clipShape(RoundedRectangle(cornerRadius: 34)).overlay { RoundedRectangle(cornerRadius: 34).stroke(.white, lineWidth: focused ? 5 : 0) }
                }
                .buttonStyle(Bare()).focused($focused)
                .onMoveCommand { d in if d == .down { move(1) } else if d == .up { move(-1) } }
                .onPlayPauseCommand { toggle() }
                VStack(alignment: .leading, spacing: 22) {
                    Text(v.title).font(.system(size: 36, weight: .bold)).lineLimit(5)
                    Text([v.channel, v.meta].filter { !$0.isEmpty }.joined(separator: "  ·  ")).foregroundStyle(Color.grey).font(.system(size: 25))
                    Button { account.toggleLike(v) } label: { Label("Like", systemImage: "hand.thumbsup") }.buttonStyle(Glass(on: store.liked.contains(v)))
                    Button { store.toggleLater(v) } label: { Label("Watch later", systemImage: "bookmark") }.buttonStyle(Glass(on: store.later.contains(v)))
                    Button { let on = store.subs.contains { $0.id == v.channelId }; _ = on; account.toggleSub(Channel(id: v.channelId, name: v.channel, avatar: v.avatar)) } label: { Label(store.subs.contains { $0.id == v.channelId } ? "Subscribed" : "Subscribe", systemImage: "bell") }.buttonStyle(Glass())
                }
                .frame(width: 520, alignment: .leading).focusSection()
            }
            Spacer()
        }
        .frame(maxHeight: .infinity)
        .task { if list.isEmpty { await load() } }
        .task(id: list.isEmpty ? "" : list[at].id) { await show() }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { n in if n.object as? AVPlayerItem === player.currentItem { player.seek(to: .zero); player.play() } }
        .onDisappear { player.pause() }
    }
    private func load() async {
        problem = ""
        let ids = store.subs.isEmpty ? starters : store.subs.prefix(6).map(\.id)
        var all: [[Video]] = []
        for id in ids { all.append((try? await API.channelShorts(id)) ?? []) }
        list = store.allowed(mixed(all, max: 60))
        at = 0
        if list.isEmpty { problem = store.hideShorts ? "Shorts are hidden in Settings." : "Couldn't load any Shorts." }
        focused = true
    }
    private func show() async {
        guard !list.isEmpty else { return }
        player.pause()
        state = "loading"
        let item = await Playback.find(list[at].id)
        guard !Task.isCancelled else { return }
        guard let item else { state = "away"; return }
        player.replaceCurrentItem(with: item)
        player.play()
        state = "ready"
        store.remember(list[at], at: 0)
    }
    private func move(_ d: Int) { let n = at + d; if list.indices.contains(n) { at = n } }
    private func toggle() { player.timeControlStatus == .paused ? player.play() : player.pause() }
    private func select(_ v: Video) { state == "away" ? Playback.openYouTube(v, store) : toggle() }

    struct Bare: ButtonStyle { func makeBody(configuration: Configuration) -> some View { configuration.label } }
}

struct VideoSurface: UIViewRepresentable {
    let player: AVPlayer
    final class Surface: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var video: AVPlayerLayer { layer as! AVPlayerLayer }
    }
    func makeUIView(context: Context) -> Surface { let s = Surface(); s.video.player = player; s.video.videoGravity = .resizeAspectFill; return s }
    func updateUIView(_ s: Surface, context: Context) {}
}
