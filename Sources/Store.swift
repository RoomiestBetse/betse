import SwiftUI

/// Everything betse remembers on this Apple TV.
@MainActor
final class Store: ObservableObject {
    @Published var history: [Video] { didSet { save("history", history) } }
    @Published var later: [Video] { didSet { save("later", later) } }
    @Published var liked: [Video] { didSet { save("liked", liked.filter { !$0.account }) } }
    @Published var disliked: [String] { didSet { save("disliked", disliked) } }
    @Published var subs: [Channel] { didSet { save("subs", subs.filter { $0.subId.isEmpty }) } }
    @Published var lists: [Playlist] { didSet { save("lists", lists) } }
    @Published var queue: [Video] { didSet { save("queue", queue) } }
    @Published var hidden: [String] { didSet { save("hidden", hidden) } }
    @Published var blocked: [Channel] { didSet { save("blocked", blocked) } }
    @Published var searches: [String] { didSet { save("searches", searches) } }
    @Published var youtubeLists: [Playlist] = []
    @Published var toast = ""
    private var toastTask: Task<Void, Never>?

    @AppStorage("hideShorts") var hideShorts = false
    @AppStorage("hideLive") var hideLive = false
    @AppStorage("hideWatched") var hideWatched = false
    @AppStorage("sponsor") var skipSponsors = true
    @AppStorage("dislikes") var showDislikes = true
    @AppStorage("autoplay") var autoplay = true
    @AppStorage("straight") var straightToYouTube = false
    @AppStorage("linkStyle") var linkStyle = 0

    init() {
        history = Self.load("history"); later = Self.load("later"); liked = Self.load("liked"); disliked = Self.load("disliked")
        subs = Self.load("subs"); lists = Self.load("lists"); queue = Self.load("queue"); hidden = Self.load("hidden")
        blocked = Self.load("blocked"); searches = Self.load("searches")
    }

    private static func load<T: Decodable>(_ key: String) -> [T] {
        guard let d = UserDefaults.standard.data(forKey: "betse." + key) else { return [] }
        return (try? JSONDecoder().decode([T].self, from: d)) ?? []
    }
    // Apple TV gives apps very little permanent space, so every list is capped.
    private func save<T: Encodable>(_ key: String, _ list: [T]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(Array(list.prefix(150))), forKey: "betse." + key)
    }

    func say(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task { try? await Task.sleep(for: .seconds(2.5)); if !Task.isCancelled { toast = "" } }
    }

    func allowed(_ list: [Video]) -> [Video] {
        let h = Set(hidden), b = Set(blocked.map(\.id))
        return list.filter { !h.contains($0.id) && !b.contains($0.channelId) && !(hideShorts && $0.short) && !(hideLive && $0.isLive) }
    }
    func fresh(_ list: [Video]) -> [Video] {
        let ok = allowed(list)
        guard hideWatched else { return ok }
        let seen = Set(history.map(\.id))
        return ok.filter { !seen.contains($0.id) }
    }

    func remember(_ v: Video, at pos: Double) {
        var v = v
        v.pos = pos
        history = [v] + history.filter { $0.id != v.id }.prefix(149)
    }
    var unfinished: [Video] { allowed(history.filter { $0.pos > 10 && $0.dur > 0 && $0.pos < Double($0.dur) - 15 }) }

    func toggleLater(_ v: Video) {
        if later.contains(v) { later.removeAll { $0 == v }; say("Removed from Watch later") } else { later.insert(v, at: 0); say("Saved to Watch later") }
    }
    func playNext(_ v: Video) { queue = [v] + queue.filter { $0 != v }; say("Playing next") }
    func addToQueue(_ v: Video) { queue = queue.filter { $0 != v } + [v]; say("Added to queue") }
    func hide(_ v: Video) { hidden.insert(v.id, at: 0); say("Hidden. You won't see this one again") }
    func block(_ v: Video) { blocked.insert(Channel(id: v.channelId, name: v.channel, avatar: v.avatar), at: 0); say("No more from " + v.channel) }
    func add(_ v: Video, to list: Playlist) {
        guard let i = lists.firstIndex(where: { $0.id == list.id }) else { return }
        lists[i].items = [v] + lists[i].items.filter { $0 != v }
        say("Saved to " + list.name)
    }
    func newList(with v: Video) {
        lists.append(Playlist(id: UUID().uuidString, name: "Playlist \(lists.count + 1)", items: [v]))
        say("Saved to " + lists[lists.count - 1].name)
    }

    // MARK: rows
    func subFeed() async -> [Video] {
        let ids = subs.prefix(12).map(\.id)
        let all = await withTaskGroup(of: (Int, [Video]).self) { g in
            for (i, id) in ids.enumerated() { g.addTask { (i, Array(((try? await API.channel(id))?.videos ?? []).prefix(8))) } }
            var out = [(Int, [Video])]()
            for await r in g { out.append(r) }
            return out.sorted { $0.0 < $1.0 }.map(\.1)
        }
        return fresh(mixed(all, max: 48))
    }
    func forYou() async -> [Video] {
        let taste = Array(liked.prefix(2)) + history.filter { !$0.short }.prefix(3)
        let seen = Set(taste.map(\.id) + history.map(\.id) + disliked)
        var all: [[Video]] = []
        for t in taste { all.append((try? await API.search(words(t.title))) ?? []) }
        return allowed(mixed(all).filter { !seen.contains($0.id) })
    }
}
