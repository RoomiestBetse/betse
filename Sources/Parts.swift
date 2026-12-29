import SwiftUI

extension Color {
    static let page = Color(red: 0x14 / 255, green: 0x0C / 255, blue: 0x24 / 255)
    static let panel = Color(red: 0x1C / 255, green: 0x1C / 255, blue: 0x1E / 255)
    static let hot = Color(red: 1, green: 0x2D / 255, blue: 0x55 / 255)
    static let glass = Color.white.opacity(0.22)
    static let grey = Color(red: 0xAA / 255, green: 0xAA / 255, blue: 0xAA / 255)
}

/// Pictures from the web, remembered while betse is open. Tries each address in turn.
struct Pic: View {
    let urls: [String]
    @State private var image: UIImage?
    private static let cache: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.countLimit = 300; return c }()

    init(_ urls: [String]) { self.urls = urls }
    init(_ url: String) { urls = [url] }

    var body: some View {
        ZStack {
            Color.white.opacity(0.08)
            if let image { Image(uiImage: image).resizable().aspectRatio(contentMode: .fill) }
        }
        .task(id: urls) {
            for u in urls {
                if let hit = Self.cache.object(forKey: u as NSString) { image = hit; return }
                guard let url = URL(string: u), let (d, r) = try? await URLSession.shared.data(from: url), (r as? HTTPURLResponse)?.statusCode == 200, let i = UIImage(data: d) else { continue }
                Self.cache.setObject(i, forKey: u as NSString)
                image = i
                return
            }
        }
    }
}

/// Glass button that turns solid white when selected.
struct Glass: ButtonStyle {
    var hot = false, on = false
    func makeBody(configuration: Configuration) -> some View { Look(hot: hot, on: on, pressed: configuration.isPressed, label: configuration.label) }

    struct Look<L: View>: View {
        let hot, on, pressed: Bool
        let label: L
        @Environment(\.isFocused) private var focused
        var body: some View {
            label
                .font(.system(size: 27, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 28).padding(.vertical, 15)
                .foregroundStyle(focused || on ? Color.panel : .white)
                .background(focused ? Color.white : hot ? .hot : on ? .white.opacity(0.85) : .glass, in: Capsule())
                .scaleEffect(pressed ? 0.97 : focused ? 1.08 : 1)
                .animation(.easeOut(duration: 0.15), value: focused)
        }
    }
}

/// Lines in lists and settings.
struct Tile: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Look(pressed: configuration.isPressed, label: configuration.label) }
    struct Look<L: View>: View {
        let pressed: Bool
        let label: L
        @Environment(\.isFocused) private var focused
        var body: some View {
            label
                .font(.system(size: 28, weight: .medium))
                .padding(.horizontal, 32).padding(.vertical, 22)
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(focused ? Color.panel : .white)
                .background(focused ? Color.white : .panel, in: RoundedRectangle(cornerRadius: 28))
                .scaleEffect(pressed ? 0.98 : focused ? 1.02 : 1)
                .animation(.easeOut(duration: 0.15), value: focused)
        }
    }
}

struct CardStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Look(pressed: configuration.isPressed, label: configuration.label) }
    struct Look<L: View>: View {
        let pressed: Bool
        let label: L
        @Environment(\.isFocused) private var focused
        var body: some View {
            label
                .background(focused ? Color.white : .clear, in: RoundedRectangle(cornerRadius: 22))
                .clipShape(RoundedRectangle(cornerRadius: 22))
                .shadow(color: .black.opacity(focused ? 0.6 : 0), radius: 24, y: 12)
                .scaleEffect(pressed ? 1 : focused ? 1.06 : 1)
                .animation(.easeOut(duration: 0.18), value: focused)
        }
    }
}

struct CardLabel: View {
    let v: Video
    let watched: Double
    @Environment(\.isFocused) private var focused
    var body: some View {
        let width: CGFloat = v.short ? 236 : 440
        VStack(alignment: .leading, spacing: 0) {
            Pic(v.thumbs)
                .frame(width: width, height: v.short ? 360 : 248)
                .clipShape(RoundedRectangle(cornerRadius: 22))
                .overlay(alignment: .bottomTrailing) {
                    if v.isLive || v.dur > 0 {
                        Text(v.isLive ? "LIVE" : clock(v.dur)).font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 4).background(v.isLive ? Color.hot : .black.opacity(0.8), in: RoundedRectangle(cornerRadius: 8)).padding(12)
                    }
                }
                .overlay(alignment: .bottomLeading) { if watched > 0 { Rectangle().fill(Color(red: 1, green: 0, blue: 0.2)).frame(width: width * min(1, watched), height: 6) } }
                .clipShape(RoundedRectangle(cornerRadius: 22))
            HStack(alignment: .top, spacing: 14) {
                if !v.short, !v.avatar.isEmpty { Pic(v.avatar).frame(width: 46, height: 46).clipShape(Circle()) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(v.title).font(.system(size: 25, weight: .semibold)).lineLimit(2, reservesSpace: true).foregroundStyle(focused ? Color.panel : .white)
                    Group {
                        if !v.short { Text(v.channel.isEmpty ? " " : v.channel) }
                        Text(v.meta.isEmpty ? " " : v.meta)
                    }
                    .font(.system(size: 21)).lineLimit(1).foregroundStyle(focused ? Color.black.opacity(0.6) : .grey)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
        }
        .frame(width: width, alignment: .leading)
        .multilineTextAlignment(.leading)
    }
}

struct VideoCard: View {
    let v: Video
    var pick: ((Video) -> Void)?
    @EnvironmentObject var store: Store
    @EnvironmentObject var account: Account
    @EnvironmentObject var nav: Nav

    var body: some View {
        let old = store.history.first { $0 == v }
        Button { if let pick { pick(v) } else { nav.path.append(.watch(v)) } } label: {
            CardLabel(v: v, watched: old.map { $0.dur > 0 ? $0.pos / Double($0.dur) : 0 } ?? 0)
        }
        .buttonStyle(CardStyle())
        .contextMenu { VideoMenu(v: v) }
    }
}

/// Hold Select on any video.
struct VideoMenu: View {
    let v: Video
    @EnvironmentObject var store: Store
    @EnvironmentObject var account: Account
    @EnvironmentObject var nav: Nav
    var body: some View {
        Button { store.playNext(v) } label: { Label("Play next", systemImage: "text.insert") }
        Button { store.addToQueue(v) } label: { Label("Add to queue", systemImage: "text.append") }
        Button { store.toggleLater(v) } label: { Label(store.later.contains(v) ? "Remove from Watch later" : "Watch later", systemImage: "bookmark") }
        Menu {
            ForEach(store.lists) { l in Button(l.name) { store.add(v, to: l) } }
            Button { store.newList(with: v) } label: { Label("New playlist", systemImage: "plus") }
        } label: { Label("Save to playlist", systemImage: "list.bullet") }
        if !v.channelId.isEmpty { Button { nav.path.append(.channel(v.channelId, v.channel)) } label: { Label("Go to channel", systemImage: "person.crop.circle") } }
        Button { store.hide(v) } label: { Label("Not interested", systemImage: "eye.slash") }
        if !v.channelId.isEmpty { Button(role: .destructive) { store.block(v) } label: { Label("Don't recommend channel", systemImage: "nosign") } }
    }
}

/// One sideways row of videos. It loads when you get near it.
struct VideoRow: View {
    let title: String
    var pick: ((Video) -> Void)?
    let load: () async throws -> [Video]
    @EnvironmentObject var store: Store
    @State private var items: [Video]?
    @State private var problem: String?

    var body: some View {
        let list = store.allowed(items ?? [])
        VStack(alignment: .leading, spacing: 14) {
            if let problem {
                Text(title).font(.system(size: 34, weight: .bold))
                HStack(spacing: 24) { Text(problem).foregroundStyle(Color.grey).font(.system(size: 25)); Button("Try again") { Task { await run() } }.buttonStyle(Glass()) }
            } else if items == nil {
                Text(title).font(.system(size: 34, weight: .bold))
                HStack(spacing: 36) { ForEach(0..<4, id: \.self) { _ in RoundedRectangle(cornerRadius: 22).fill(.white.opacity(0.08)).frame(width: 440, height: 248) } }.frame(height: 384, alignment: .top)
            } else if !list.isEmpty {
                Text(title).font(.system(size: 34, weight: .bold)).lineLimit(1)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 36) { ForEach(list) { VideoCard(v: $0, pick: pick) } }
                }
                .scrollClipDisabled()
            } else { Color.clear.frame(height: 1) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusSection()
        .task { if items == nil { await run() } }
    }
    private func run() async {
        problem = nil
        do { items = try await load() } catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }
}

struct VideoGrid: View {
    let videos: [Video]
    var empty = "Nothing here yet."
    @EnvironmentObject var store: Store
    var body: some View {
        let list = store.allowed(videos), wide = list.contains { !$0.short }
        if list.isEmpty { Text(empty).foregroundStyle(Color.grey).font(.system(size: 28)).padding(.vertical, 60) } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: wide ? 440 : 236), spacing: 32, alignment: .top)], alignment: .leading, spacing: 40) { ForEach(list) { VideoCard(v: $0) } }
                .focusSection()
        }
    }
}

/// A page of videos that has to be fetched first.
struct Fetched: View {
    var empty = "Nothing here yet."
    let load: () async throws -> [Video]
    @State private var items: [Video]?
    @State private var problem: String?
    var body: some View {
        Group {
            if let problem { VStack(alignment: .leading, spacing: 24) { Text(problem).font(.system(size: 28)); Button("Try again") { Task { await run() } }.buttonStyle(Glass()) } } else if let items { VideoGrid(videos: items, empty: empty) } else { ProgressView().frame(maxWidth: .infinity, minHeight: 400) }
        }
        .task { if items == nil { await run() } }
    }
    private func run() async {
        problem = nil
        do { items = try await load() } catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }
}

/// Standard page: dark purple, a title, and scrolling content.
struct Page<C: View>: View {
    var title = ""
    @ViewBuilder let content: C
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 44) {
                if !title.isEmpty { Text(title).font(.system(size: 52, weight: .bold)) }
                content
            }
            .padding(.vertical, 60).padding(.leading, 60).padding(.trailing, 80)
        }
        .scrollClipDisabled()
    }
}
