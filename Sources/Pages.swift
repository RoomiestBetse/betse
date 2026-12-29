import CoreImage.CIFilterBuiltins
import SwiftUI

let topics = [("Music", "music mix 2026"), ("Gaming", "gaming"), ("News", "news today"), ("Sports", "sports highlights"), ("Comedy", "comedy"), ("Technology", "tech review"), ("Cooking", "cooking recipe")]

struct HomePage: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Nav
    var body: some View {
        Page {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 18) { ForEach(topics, id: \.0) { t in Button(t.0) { nav.path.append(.topic(t.0)) }.buttonStyle(Glass()) } }
            }
            .scrollClipDisabled().focusSection()
            if !store.unfinished.isEmpty { VideoRow(title: "Continue watching") { store.unfinished }.id(store.unfinished.map(\.id)) }
            if !store.history.isEmpty || !store.liked.isEmpty { VideoRow(title: "For you") { await store.forYou() } }
            if !store.subs.isEmpty { VideoRow(title: "New from your channels") { await store.subFeed() }.id(store.subs.count) }
            VideoRow(title: "Trending") { store.fresh(try await API.trending()) }
            ForEach(topics, id: \.0) { t in VideoRow(title: t.0) { store.fresh(try await API.search(t.1)) } }
        }
    }
}

struct SearchPage: View {
    @EnvironmentObject var store: Store
    @State private var text = ""
    @State private var ideas: [String] = []
    @State private var results: [Video]?
    @State private var busy = false
    @State private var problem = ""
    @State private var order = "Best match"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 36) {
                if busy { ProgressView().frame(maxWidth: .infinity, minHeight: 300) } else if !problem.isEmpty { Text(problem).font(.system(size: 28)) } else if let results {
                    HStack(spacing: 18) { ForEach(["Best match", "Most viewed", "Short", "Long"], id: \.self) { o in Button(o) { order = o }.buttonStyle(Glass(on: order == o)) } }.focusSection()
                    VideoGrid(videos: sorted(results), empty: "Nothing found. Try other words.")
                } else if text.isEmpty, !store.searches.isEmpty {
                    Text("Recent searches").font(.system(size: 34, weight: .bold))
                    ForEach(store.searches.prefix(8), id: \.self) { q in Button { text = q; Task { await run(q) } } label: { Label(q, systemImage: "clock") }.buttonStyle(Tile()) }
                    Button("Clear searches") { store.searches = [] }.buttonStyle(Glass())
                }
            }
            .padding(60)
        }
        .searchable(text: $text, prompt: "Search YouTube")
        .searchSuggestions { ForEach(ideas.prefix(8), id: \.self) { Text($0).searchCompletion($0) } }
        .onSubmit(of: .search) { Task { await run(text) } }
        .task(id: text) {
            let q = text.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty else { ideas = []; results = nil; return }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let found = await API.suggestions(q)
            if !Task.isCancelled { ideas = found }
            try? await Task.sleep(for: .milliseconds(700))
            if !Task.isCancelled { await run(q, remember: false) }
        }
    }
    private func sorted(_ v: [Video]) -> [Video] {
        switch order {
        case "Most viewed": v.sorted { $0.views > $1.views }
        case "Short": v.filter { $0.dur > 0 && $0.dur < 240 }
        case "Long": v.filter { $0.dur > 1200 }
        default: v
        }
    }
    private func run(_ q: String, remember: Bool = true) async {
        let q = q.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        if remember { store.searches = [q] + store.searches.filter { $0 != q }.prefix(19) }
        if results == nil { busy = true }
        problem = ""
        do { let r = try await API.search(q); if !Task.isCancelled { results = r } } catch { if !Task.isCancelled { problem = error.localizedDescription } }
        busy = false
    }
}

struct SubsPage: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Nav
    var body: some View {
        Page(title: "Subscriptions") {
            if store.subs.isEmpty { Text("Channels you subscribe to will show up here.").foregroundStyle(Color.grey).font(.system(size: 28)) } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 20) {
                        ForEach(store.subs) { c in
                            Button { nav.path.append(.channel(c.id, c.name)) } label: { HStack(spacing: 14) { Pic(c.avatar).frame(width: 48, height: 48).clipShape(Circle()); Text(c.name) } }.buttonStyle(Glass())
                        }
                    }
                }
                .scrollClipDisabled().focusSection()
                Fetched(empty: "No new videos right now.") { await store.subFeed() }.id(store.subs.count)
            }
        }
    }
}

struct LibraryPage: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Nav
    var body: some View {
        Page(title: "Library") {
            HStack(spacing: 18) {
                Button("Watch later · \(store.later.count)") { nav.path.append(.saved("later")) }.buttonStyle(Glass())
                Button("Liked · \(store.liked.count)") { nav.path.append(.saved("liked")) }.buttonStyle(Glass())
                Button("Queue · \(store.queue.count)") { nav.path.append(.saved("queue")) }.buttonStyle(Glass())
            }.focusSection()
            if !store.lists.isEmpty || !store.youtubeLists.isEmpty {
                Text("Playlists").font(.system(size: 34, weight: .bold))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 480), spacing: 24)], spacing: 24) {
                    ForEach(store.lists) { l in Button { nav.path.append(.list(l.id)) } label: { line(l.name, "\(l.items.count) videos") }.buttonStyle(Tile()) }
                    ForEach(store.youtubeLists) { l in Button { nav.path.append(.youtubeList(l.id, l.name)) } label: { line(l.name, "\(l.size) videos on YouTube") }.buttonStyle(Tile()) }
                }.focusSection()
            }
            ForEach([("Queue", store.queue), ("Watch later", store.later), ("Liked", store.liked)], id: \.0) { name, list in
                if !list.isEmpty { VideoRow(title: name) { Array(list.prefix(20)) }.id(name + "\(list.count)" + (list.first?.id ?? "")) }
            }
            if store.queue.isEmpty && store.later.isEmpty && store.liked.isEmpty { Text("Hold Select on any video to save it here.").foregroundStyle(Color.grey).font(.system(size: 28)) }
        }
    }
    private func line(_ a: String, _ b: String) -> some View { VStack(alignment: .leading, spacing: 4) { Text(a).lineLimit(1); Text(b).font(.system(size: 21)).opacity(0.6) } }
}

struct SavedPage: View {
    let kind: String
    @EnvironmentObject var store: Store
    var body: some View {
        let list = kind == "history" ? store.history : kind == "later" ? store.later : kind == "queue" ? store.queue : store.liked
        Page(title: ["history": "History", "later": "Watch later", "queue": "Queue"][kind] ?? "Liked videos") {
            if !list.isEmpty, kind != "liked" {
                Button("Clear all") { if kind == "history" { store.history = [] } else if kind == "later" { store.later = [] } else { store.queue = [] } }.buttonStyle(Glass()).focusSection()
            }
            VideoGrid(videos: list)
        }
    }
}

struct ListPage: View {
    let id: String
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Nav
    @State private var name = ""
    var body: some View {
        if let l = store.lists.first(where: { $0.id == id }) {
            Page(title: l.name) {
                HStack(spacing: 18) {
                    if let first = l.items.first { Button("Play all") { store.queue = Array(l.items.dropFirst()); nav.path.append(.watch(first)) }.buttonStyle(Glass(hot: true)) }
                    Button("Delete playlist") { nav.path.removeLast(); store.lists.removeAll { $0.id == id } }.buttonStyle(Glass())
                    TextField("Rename", text: $name).frame(width: 420).onSubmit { if !name.isEmpty, let i = store.lists.firstIndex(where: { $0.id == id }) { store.lists[i].name = name; name = "" } }
                }.focusSection()
                VideoGrid(videos: l.items)
            }
        }
    }
}

struct YouTubeListPage: View {
    let id, name: String
    @EnvironmentObject var account: Account
    var body: some View { Page(title: name) { Fetched(empty: "This playlist is empty.") { try await account.videos(in: id) } } }
}

struct ChannelPage: View {
    let id, name: String
    @EnvironmentObject var store: Store
    @EnvironmentObject var account: Account
    @State private var page: API.ChannelPage?
    @State private var problem = ""
    @State private var tab = "Videos"
    var body: some View {
        Page {
            HStack(spacing: 34) {
                Pic(page?.avatarUrl ?? "").frame(width: 150, height: 150).clipShape(Circle())
                VStack(alignment: .leading, spacing: 8) {
                    Text(page?.name ?? name).font(.system(size: 52, weight: .bold))
                    if let n = page?.subscriberCount, n > 0 { Text(count(n) + " subscribers").foregroundStyle(Color.grey).font(.system(size: 26)) }
                }
            }
            HStack(spacing: 18) {
                let on = store.subs.contains { $0.id == id }
                Button(on ? "Subscribed" : "Subscribe") { account.toggleSub(Channel(id: id, name: page?.name ?? name, avatar: page?.avatarUrl ?? "")) }.buttonStyle(Glass(hot: !on))
                ForEach(["Videos", "Shorts", "About"], id: \.self) { t in Button(t) { tab = t }.buttonStyle(Glass(on: tab == t)) }
            }.focusSection()
            if tab == "Shorts" { Fetched(empty: "No Shorts from this channel.") { try await API.channelShorts(id) } } else if tab == "About" {
                Text(page?.description.flatMap { $0.isEmpty ? nil : $0 } ?? "This channel has no description.").font(.system(size: 27)).frame(maxWidth: 1300, alignment: .leading).focusable()
            } else if let page { VideoGrid(videos: page.videos, empty: "No videos yet.") } else if !problem.isEmpty { Text(problem).font(.system(size: 28)) } else { ProgressView().frame(maxWidth: .infinity, minHeight: 400) }
        }
        .task { do { page = try await API.channel(id) } catch { problem = error.localizedDescription } }
    }
}

struct SettingsPage: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Page(title: "Settings") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 700), spacing: 26)], spacing: 26) {
                toggle("Skip sponsors", "In videos that play inside betse", $store.skipSponsors)
                toggle("Show dislikes", "Estimates from Return YouTube Dislike", $store.showDislikes)
                toggle("Play the queue", "Start the next queued video by itself", $store.autoplay)
                toggle("Open YouTube straight away", "Skip betse's page when a video needs the YouTube app", $store.straightToYouTube)
                toggle("Hide Shorts", "", $store.hideShorts)
                toggle("Hide live streams", "", $store.hideLive)
                toggle("Hide watched videos", "", $store.hideWatched)
                Button { store.linkStyle = (store.linkStyle + 1) % Playback.links.count } label: { line("YouTube link type", "Change this if YouTube opens without the video", "\(store.linkStyle + 1) of \(Playback.links.count)") }.buttonStyle(Tile())
                Button { store.hidden = []; store.blocked = []; store.say("Everything is visible again") } label: { line("Unhide everything", "Hidden videos and channels", "\(store.hidden.count + store.blocked.count)") }.buttonStyle(Tile())
                Button { store.history = []; store.say("History cleared") } label: { line("Clear history", "Only on this Apple TV", "\(store.history.count)") }.buttonStyle(Tile())
            }.focusSection()
        }
    }
    private func toggle(_ a: String, _ b: String, _ on: Binding<Bool>) -> some View {
        Button { on.wrappedValue.toggle() } label: { line(a, b, on.wrappedValue ? "On" : "Off") }.buttonStyle(Tile())
    }
    private func line(_ a: String, _ b: String, _ value: String) -> some View {
        HStack { VStack(alignment: .leading, spacing: 4) { Text(a); if !b.isEmpty { Text(b).font(.system(size: 21)).opacity(0.6).lineLimit(1) } }; Spacer(); Text(value).opacity(0.7) }.frame(minHeight: 64)
    }
}

struct AccountPage: View {
    @EnvironmentObject var account: Account
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Nav
    var body: some View {
        Page(title: "Account") {
            HStack(spacing: 80) {
                Group {
                    if case .code(_, let url, _) = account.step, let q = Self.qr(url) {
                        VStack(spacing: 20) { Image(uiImage: q).interpolation(.none).resizable().frame(width: 340, height: 340).padding(28).background(.white, in: RoundedRectangle(cornerRadius: 32)); Text("Scan with your phone").foregroundStyle(Color.grey) }
                    } else if account.signedIn, !account.avatar.isEmpty { Pic(account.avatar).frame(width: 260, height: 260).clipShape(Circle()) } else { Logo(size: 260) }
                }
                .frame(width: 440)
                VStack(alignment: .leading, spacing: 26) { details }.frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: 29)).padding(60).frame(minHeight: 620).background(Color.panel.opacity(0.86), in: RoundedRectangle(cornerRadius: 40)).focusSection()
        }
    }
    @ViewBuilder private var details: some View {
        switch account.step {
        case .out:
            title("Sign in to betse")
            Text("Use your own subscriptions, liked videos and playlists. betse never sees your Google password.")
            if account.hasKeys { Button("Sign in with Google") { account.begin() }.buttonStyle(Glass(hot: true)) } else {
                Text("This copy of betse doesn't have your Google keys yet. Add them on your PC with finish-app.py, then install it again. Everything else works without signing in.").foregroundStyle(Color.grey)
                Button("Go to Home") { nav.section = .home }.buttonStyle(Glass())
            }
        case .getting: title("Getting your code…"); ProgressView()
        case .code(let code, let url, let end):
            title("Enter this code")
            Text("Scan the square, or go to **\(url.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "www.", with: ""))** on any device.")
            Text(code).font(.system(size: 92, weight: .bold, design: .monospaced))
            HStack(spacing: 8) { Text("This code works for"); Text(timerInterval: Date()...max(Date(), end), countsDown: true) }.foregroundStyle(Color.grey).font(.system(size: 24))
            Button("Cancel") { account.cancel() }.buttonStyle(Glass())
        case .loading: title("You're in"); Text("Loading your channels, likes and playlists…"); ProgressView()
        case .trouble(let why): title("That didn't work"); Text(why); HStack(spacing: 18) { Button("Try again") { account.begin() }.buttonStyle(Glass(hot: true)); Button("Not now") { account.cancel() }.buttonStyle(Glass()) }
        case .signedIn:
            title(account.name)
            Text("\(store.subs.filter { !$0.subId.isEmpty }.count) subscriptions  ·  \(store.liked.filter(\.account).count) liked videos  ·  \(store.youtubeLists.count) playlists")
            HStack(spacing: 18) {
                Button("Start watching") { nav.section = .home }.buttonStyle(Glass(hot: true))
                Button("Refresh") { Task { do { try await account.sync(); store.say("Up to date") } catch { store.say(error.localizedDescription) } } }.buttonStyle(Glass())
                Button("Sign out") { account.signOut() }.buttonStyle(Glass())
            }
        }
    }
    private func title(_ t: String) -> some View { Text(t).font(.system(size: 52, weight: .bold)) }
    static func qr(_ text: String) -> UIImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        guard let o = f.outputImage, let c = CIContext().createCGImage(o, from: o.extent) else { return nil }
        return UIImage(cgImage: c)
    }
}
