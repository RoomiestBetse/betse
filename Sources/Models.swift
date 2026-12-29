import Foundation

struct Video: Codable, Identifiable, Hashable {
    var id: String
    var title: String
    var channel = ""
    var channelId = ""
    var avatar = ""
    var date = ""
    var dur = 0            // seconds, -1 when live
    var views = 0
    var short = false
    var pos: Double = 0    // where you stopped watching
    var account = false    // came from your YouTube account

    var isLive: Bool { dur < 0 && !short }
    static func == (a: Video, b: Video) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    var meta: String {
        [views > 0 ? count(views) + (isLive ? " watching" : " views") : "", date].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    var thumbs: [String] { ["hq720", "mqdefault"].map { "https://i.ytimg.com/vi/\(id)/\($0).jpg" } }
}

struct Channel: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var avatar = ""
    var subId = ""         // YouTube's own id for the subscription, when it came from your account
}

struct Playlist: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var items: [Video] = []
    var size = 0
}

func count(_ n: Int) -> String {
    let d = Double(n)
    func short(_ x: Double, _ s: String) -> String { (x >= 100 || x == x.rounded(.down) ? String(Int(x)) : String(format: "%.1f", x)) + s }
    if d >= 1e9 { return short(d / 1e9, "B") }
    if d >= 1e6 { return short(d / 1e6, "M") }
    if d >= 1e3 { return short(d / 1e3, "K") }
    return String(n)
}

func clock(_ s: Int) -> String {
    let s = max(0, s), h = s / 3600, m = s % 3600 / 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s % 60) : String(format: "%d:%02d", m, s % 60)
}

/// The first few words of a title, used to look for similar videos.
func words(_ title: String) -> String {
    let clean = String(title.map { $0.isLetter || $0.isNumber ? $0 : " " })
    let w = clean.split(separator: " ").prefix(6).joined(separator: " ")
    return w.isEmpty ? "popular videos" : w
}

/// Takes one from each list in turn, without repeats.
func mixed(_ lists: [[Video]], max: Int = 40) -> [Video] {
    var seen = Set<String>(), out: [Video] = []
    for i in 0..<30 { for l in lists where i < l.count && seen.insert(l[i].id).inserted { out.append(l[i]) } }
    return Array(out.prefix(max))
}

func plainText(_ html: String) -> String {
    var t = html.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
    t = t.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
    for (a, b) in [("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&nbsp;", " "), ("&amp;", "&")] { t = t.replacingOccurrences(of: a, with: b) }
    return t
}
