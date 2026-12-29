import AVKit
import SwiftUI

/// The page for one video: play it here when that's possible, or in the YouTube app.
struct WatchPage: View {
    @State var video: Video
    @EnvironmentObject var store: Store
    @EnvironmentObject var account: Account
    @EnvironmentObject var nav: Nav
    @State private var item: AVPlayerItem?
    @State private var checking = true
    @State private var playing = false
    @State private var votes: API.Votes?
    @FocusState private var playFocused: Bool

    var body: some View {
        ZStack(alignment: .top) {
            Pic(["maxresdefault", "hq720", "mqdefault"].map { "https://i.ytimg.com/vi/\(video.id)/\($0).jpg" }).frame(width: 1920, height: 1080).clipped()
            LinearGradient(stops: [.init(color: .black.opacity(0.25), location: 0), .init(color: .black.opacity(0.65), location: 0.5), .init(color: .black.opacity(0.94), location: 1)], startPoint: .top, endPoint: .bottom)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 40) {
                    VStack(alignment: .leading, spacing: 18) {
                        Spacer(minLength: 0)
                        Text(video.title).font(.system(size: 54, weight: .bold)).lineLimit(2)
                        Text(line).font(.system(size: 26)).foregroundStyle(Color.grey)
                        buttons.padding(.top, 10)
                        if !checking, item == nil { Text("YouTube only lets this one play in its own app.").font(.system(size: 23)).foregroundStyle(Color.grey) }
                    }
                    .frame(height: 620)
                    Suggestions(video: video, pick: nil, inline: true)
                }
                .padding(.horizontal, 90).padding(.bottom, 80)
            }
        }
        .frame(width: 1920, height: 1080)
        .defaultFocus($playFocused, true)
        .task { await prepare() }
        .task { votes = await API.votes(video.id) }
        .fullScreenCover(isPresented: $playing, onDismiss: { item = nil; Task { await prepare(fresh: false) } }) {
            if let item { PlayerScreen(video: video, item: item, store: store, account: account, nav: nav) { playing = false }.ignoresSafeArea() }
        }
    }

    private var line: String {
        var parts: [String] = [video.channel, video.meta]
        if let n = votes?.likes { parts.append(count(n) + " likes") }
        if store.showDislikes, let n = votes?.dislikes { parts.append(count(n) + " dislikes") }
        return parts.filter { !$0.isEmpty }.joined(separator: "  ·  ")
    }
    private var buttons: some View {
        HStack(spacing: 18) {
            Button { play() } label: {
                HStack(spacing: 14) { if checking { ProgressView().scaleEffect(0.7).frame(width: 30, height: 30) } else { Image(systemName: item == nil ? "arrow.up.forward.app.fill" : "play.fill") }; Text(checking ? "Checking…" : item == nil ? "Play in YouTube" : "Play") }
            }.buttonStyle(Glass(hot: true)).focused($playFocused)
            Button { account.toggleLike(video) } label: { Image(systemName: store.liked.contains(video) ? "hand.thumbsup.fill" : "hand.thumbsup") }.buttonStyle(Glass(on: store.liked.contains(video))).accessibilityLabel("Like")
            Button { account.toggleDislike(video) } label: { Image(systemName: store.disliked.contains(video.id) ? "hand.thumbsdown.fill" : "hand.thumbsdown") }.buttonStyle(Glass(on: store.disliked.contains(video.id))).accessibilityLabel("Dislike")
            Button { nav.path.append(.comments(video)) } label: { Label("Comments", systemImage: "text.bubble") }.buttonStyle(Glass())
            Button { store.toggleLater(video) } label: { Label(store.later.contains(video) ? "Saved" : "Watch later", systemImage: "bookmark") }.buttonStyle(Glass(on: store.later.contains(video)))
            if !video.channelId.isEmpty { Button { nav.path.append(.channel(video.channelId, video.channel)) } label: { Label("Channel", systemImage: "person.crop.circle") }.buttonStyle(Glass()) }
        }
        .focusSection()
    }
    private func play() {
        guard !checking else { return }
        store.queue.removeAll { $0 == video }
        if item != nil { playing = true } else { Playback.openYouTube(video, store) }
    }
    private func prepare(fresh: Bool = true) async {
        checking = true
        if video.title.isEmpty, let url = URL(string: "https://www.youtube.com/oembed?format=json&url=https://www.youtube.com/watch?v=" + video.id), let (d, _) = try? await URLSession.shared.data(from: url),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { video.title = j["title"] as? String ?? ""; video.channel = j["author_name"] as? String ?? "" }
        let found = await Playback.find(video.id)
        guard !Task.isCancelled else { return }
        item = found
        checking = false
        if fresh, found == nil, store.straightToYouTube { Playback.openYouTube(video, store) }
    }
}

/// Rows of what to watch next. They load as you scroll down.
struct Suggestions: View {
    let video: Video
    let pick: ((Video) -> Void)?
    var inline = false
    @EnvironmentObject var store: Store
    @State private var like: [Video] = []

    var body: some View {
        if inline { rows } else { ScrollView { LazyVStack(alignment: .leading, spacing: 36) { rows }.padding(.horizontal, 80).padding(.vertical, 30) } }
    }
    @ViewBuilder private var rows: some View {
        if !store.queue.isEmpty { VideoRow(title: "Your queue", pick: pick) { store.queue }.id(store.queue.map(\.id)) }
        VideoRow(title: "Related to this video", pick: pick) { store.fresh(await API.related(video.id)) }
        VideoRow(title: "Up next", pick: pick) {
            let found = store.fresh(try await API.search(words(video.title))).filter { $0 != video }
            like = Array(found.prefix(5))
            return found
        }.id(video.title)
        if !video.channelId.isEmpty { VideoRow(title: "More from " + video.channel, pick: pick) { store.fresh(try await API.channel(video.channelId).videos).filter { $0 != video } } }
        if !store.subs.isEmpty { VideoRow(title: "New from your channels", pick: pick) { await store.subFeed() } }
        ForEach(like) { l in VideoRow(title: "More like “\(l.title)”", pick: pick) { store.fresh(try await API.search(words(l.title))).filter { $0 != video && $0 != l } } }
        VideoRow(title: "Trending", pick: pick) { store.fresh(try await API.trending()) }
        ForEach(topics, id: \.0) { t in VideoRow(title: t.0, pick: pick) { store.fresh(try await API.search(t.1)) } }
    }
}

struct CommentsList: View {
    let video: Video
    @State private var list: [API.Comment] = []
    @State private var next: String?
    @State private var note = "Loading comments…"
    @State private var open: Set<String> = []
    @State private var replies: [String: [API.Comment]] = [:]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if list.isEmpty { Text(note).foregroundStyle(Color.grey).font(.system(size: 28)).focusable() }
                ForEach(list) { c in
                    Button { toggle(c) } label: { row(c) }.buttonStyle(Tile())
                    if open.contains(c.id) { ForEach(replies[c.id] ?? []) { r in Button {} label: { row(r) }.buttonStyle(Tile()).padding(.leading, 90) } }
                }
                if let next { Button("More comments") { Task { await load(next) } }.buttonStyle(Glass()) }
            }
            .padding(.horizontal, 60).padding(.vertical, 24)
        }
        .task { if list.isEmpty { await load(nil) } }
    }
    private func row(_ c: API.Comment) -> some View {
        HStack(alignment: .top, spacing: 20) {
            Pic(c.thumbnail ?? "").frame(width: 60, height: 60).clipShape(Circle())
            VStack(alignment: .leading, spacing: 6) {
                Text([(c.pinned ?? false) ? "Pinned" : "", c.author ?? "", c.commentedTime ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 21, weight: .semibold)).opacity(0.65)
                Text(plainText(c.commentText ?? "")).font(.system(size: 26)).lineLimit(open.contains(c.id) ? nil : 5)
                HStack(spacing: 20) { if let n = c.likeCount, n > 0 { Label(count(n), systemImage: "hand.thumbsup") }; if c.repliesPage != nil { Text(open.contains(c.id) ? "Hide replies" : "Show replies") } }.font(.system(size: 21)).opacity(0.65)
            }
        }
        .multilineTextAlignment(.leading)
    }
    private func load(_ page: String?) async {
        do {
            let r = try await API.comments(video.id, page: page)
            let have = Set(list.map(\.id))
            list += (r.comments ?? []).filter { !have.contains($0.id) }
            next = r.nextpage
            if list.isEmpty { note = "No comments, or they're turned off." }
        } catch { note = error.localizedDescription }
    }
    private func toggle(_ c: API.Comment) {
        if open.remove(c.id) != nil { return }
        open.insert(c.id)
        guard replies[c.id] == nil, let p = c.repliesPage else { return }
        Task { replies[c.id] = (try? await API.comments(video.id, page: p))?.comments ?? [] }
    }
}
