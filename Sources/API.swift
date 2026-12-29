import Foundation

struct Oops: LocalizedError {
    let text: String
    var code = ""
    var errorDescription: String? { text }
}

/// Browsing data (search, trending, channels, comments) from public Piped servers.
enum API {
    static let servers = ["https://pipedapi.ducks.party", "https://api.piped.private.coffee"]
    private static var best = 0

    static func get<T: Decodable>(_ path: String, _ query: [String: String] = [:], good: (T) -> Bool = { _ in true }) async throws -> T {
        var last: Error = Oops(text: "Couldn't load this. Check your internet connection.")
        for i in 0..<servers.count {
            try Task.checkCancellation()
            let n = (best + i) % servers.count
            var parts = URLComponents(string: servers[n] + path)!
            if !query.isEmpty { parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
            // "+" has to be escaped by hand or it's read as a space
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            var req = URLRequest(url: parts.url!)
            req.timeoutInterval = 12
            do {
                let (data, res) = try await URLSession.shared.data(for: req)
                guard (res as? HTTPURLResponse)?.statusCode == 200 else { throw Oops(text: "The video list isn't available right now. Try again in a moment.") }
                let out = try JSONDecoder().decode(T.self, from: data)
                if good(out) { best = n; return out }
            } catch let e as CancellationError { throw e } catch { if error is DecodingError { last = Oops(text: "The video list came back in a form betse couldn't read.") } else { last = error } }
        }
        throw last
    }

    struct Item: Decodable {
        var url, title, uploaderName, uploaderUrl, uploaderAvatar, uploadedDate: String?
        var duration, views: Int?
        var isShort: Bool?

        var video: Video? {
            guard let url, let title, let r = url.range(of: "v=") else { return nil }
            let id = String(url[r.upperBound...].prefix(11))
            guard id.count == 11 else { return nil }
            return Video(id: id, title: title, channel: uploaderName ?? "", channelId: (uploaderUrl ?? "").replacingOccurrences(of: "/channel/", with: ""),
                         avatar: uploaderAvatar ?? "", date: uploadedDate ?? "", dur: duration ?? 0, views: max(0, views ?? 0), short: isShort ?? false)
        }
    }
    struct Items: Decodable { var items: [Item]? }
    struct Tab: Decodable { var name, data: String? }
    struct ChannelPage: Decodable {
        var id, name, avatarUrl, bannerUrl, description, nextpage: String?
        var subscriberCount: Int?
        var relatedStreams: [Item]?
        var tabs: [Tab]?
        var videos: [Video] {
            (relatedStreams ?? []).compactMap(\.video).map { v in
                var v = v
                if v.channel.isEmpty { v.channel = name ?? "" }
                if v.channelId.isEmpty { v.channelId = id ?? "" }
                if v.avatar.isEmpty { v.avatar = avatarUrl ?? "" }
                return v
            }
        }
    }
    struct Content: Decodable { var content: [Item]? }
    struct Mix: Decodable { var relatedStreams: [Item]? }
    struct Comment: Decodable, Identifiable {
        var commentId, author, thumbnail, commentText, commentedTime, repliesPage: String?
        var likeCount: Int?
        var pinned, hearted: Bool?
        var id: String { commentId ?? (author ?? "") + (commentText ?? "") }
    }
    struct Comments: Decodable { var comments: [Comment]?; var nextpage: String?; var commentCount: Int? }
    struct Votes: Decodable { var likes, dislikes, viewCount: Int? }

    static func search(_ q: String) async throws -> [Video] {
        let r: Items = try await get("/search", ["q": q, "filter": "videos"], good: { !($0.items ?? []).isEmpty })
        return (r.items ?? []).compactMap(\.video)
    }
    static func suggestions(_ q: String) async -> [String] { (try? await get("/suggestions", ["query": q])) ?? [] }
    static func trending() async throws -> [Video] {
        let r: [Item] = try await get("/trending", ["region": "US"], good: { !$0.isEmpty })
        return r.compactMap(\.video)
    }
    static func channel(_ id: String) async throws -> ChannelPage { try await get("/channel/" + id) }
    static func channelShorts(_ id: String) async throws -> [Video] {
        let page = try await channel(id)
        guard let data = page.tabs?.first(where: { $0.name == "shorts" })?.data else { return [] }
        let c: Content = try await get("/channels/tabs", ["data": data])
        return (c.content ?? []).compactMap(\.video).map { v in
            var v = v
            v.short = true
            if v.channel.isEmpty { v.channel = page.name ?? "" }
            if v.channelId.isEmpty { v.channelId = id }
            if v.avatar.isEmpty { v.avatar = page.avatarUrl ?? "" }
            return v
        }
    }
    /// YouTube's mix for one video. Many videos don't have one.
    static func related(_ id: String) async -> [Video] {
        let r: Mix? = try? await get("/playlists/RD" + id)
        return (r?.relatedStreams ?? []).compactMap(\.video).filter { $0.id != id }
    }
    static func comments(_ id: String, page: String? = nil) async throws -> Comments {
        if let page { return try await get("/nextpage/comments/" + id, ["nextpage": page]) }
        return try await get("/comments/" + id)
    }
    static func votes(_ id: String) async -> Votes? {
        guard let url = URL(string: "https://returnyoutubedislikeapi.com/votes?videoId=" + id), let (d, _) = try? await URLSession.shared.data(from: url) else { return nil }
        return try? JSONDecoder().decode(Votes.self, from: d)
    }
}
