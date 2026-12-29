import SwiftUI
import Security

/// Google's official sign-in for TVs: a code is shown here and entered on your phone.
@MainActor
final class Account: ObservableObject {
    enum Step: Equatable { case out, getting, code(String, String, Date), loading, signedIn, trouble(String) }
    @Published var step: Step = .out
    @Published var name = UserDefaults.standard.string(forKey: "betse.me") ?? ""
    @Published var avatar = UserDefaults.standard.string(forKey: "betse.face") ?? ""

    let store: Store
    private var access = "", until = Date.distantPast, run: Task<Void, Never>?
    private var sending: Task<Void, Never>?
    private var newSubs: [String: String] = [:]

    /// Added to the finished app on your own PC, never kept in the public project.
    private let keys: (id: String, secret: String)? = {
        guard let u = Bundle.main.url(forResource: "google-keys", withExtension: "json"), let d = try? Data(contentsOf: u),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: String], let id = j["id"], let s = j["secret"] else { return nil }
        return (id, s)
    }()
    var hasKeys: Bool { keys != nil }
    var signedIn: Bool { step == .signedIn }

    init(store: Store) {
        self.store = store
        if hasKeys, Vault.read() != nil { step = .signedIn; Task { try? await sync() } }
    }

    // MARK: signing in
    func begin() {
        run?.cancel()
        run = Task { await signIn() }
    }
    func cancel() { run?.cancel(); step = .out }

    private func signIn() async {
        guard let keys else { return }
        step = .getting
        do {
            let (s, r) = try await form("device/code", ["client_id": keys.id, "scope": "https://www.googleapis.com/auth/youtube"])
            guard s == 200, let device = r["device_code"] as? String, let code = r["user_code"] as? String else {
                throw Oops(text: r["error_description"] as? String ?? "Google didn't accept betse's keys.")
            }
            let end = Date().addingTimeInterval(r["expires_in"] as? Double ?? 1800)
            step = .code(code, (r["verification_url"] ?? r["verification_uri"]) as? String ?? "https://www.google.com/device", end)
            var gap = r["interval"] as? Double ?? 5
            while Date() < end {
                try await Task.sleep(for: .seconds(gap))
                guard let (s, r) = try? await form("token", ["client_id": keys.id, "client_secret": keys.secret, "device_code": device, "grant_type": "urn:ietf:params:oauth:grant-type:device_code"]) else { try Task.checkCancellation(); continue }
                if s == 200, let refresh = r["refresh_token"] as? String {
                    keep(r)
                    guard Vault.write(refresh) else { throw Oops(text: "This Apple TV couldn't save your sign-in.") }
                    step = .loading
                    do { try await sync() } catch { store.say(error.localizedDescription) }
                    step = .signedIn
                    return
                }
                switch r["error"] as? String {
                case "authorization_pending": continue
                case "slow_down": gap += 5
                case "access_denied": throw Oops(text: "Sign-in was cancelled.")
                default: throw Oops(text: r["error_description"] as? String ?? "Sign-in failed. Try again.")
                }
            }
            throw Oops(text: "That code ran out.")
        } catch is CancellationError {} catch { if !Task.isCancelled { step = .trouble(error.localizedDescription) } }
    }

    func signOut() {
        if let old = Vault.read() { Task { _ = try? await form("revoke", ["token": old]) } }
        forget()
        store.say("Signed out")
    }
    private func forget() {
        Vault.clear()
        access = ""; until = .distantPast; name = ""; avatar = ""; step = .out
        UserDefaults.standard.removeObject(forKey: "betse.me"); UserDefaults.standard.removeObject(forKey: "betse.face")
        store.subs.removeAll { !$0.subId.isEmpty }
        store.liked.removeAll { $0.account }
        store.youtubeLists = []
    }

    private func form(_ path: String, _ fields: [String: String]) async throws -> (Int, [String: Any]) {
        var safe = CharacterSet.alphanumerics
        safe.insert(charactersIn: "-._~")
        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/" + path)!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = fields.map { $0.key + "=" + ($0.value.addingPercentEncoding(withAllowedCharacters: safe) ?? "") }.joined(separator: "&").data(using: .utf8)
        let (d, res) = try await URLSession.shared.data(for: req)
        return ((res as? HTTPURLResponse)?.statusCode ?? 0, (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:])
    }
    private func keep(_ r: [String: Any]) {
        access = r["access_token"] as? String ?? ""
        until = Date().addingTimeInterval((r["expires_in"] as? Double ?? 3600) - 60)
    }
    private func token(force: Bool = false) async throws -> String {
        if !force, !access.isEmpty, Date() < until { return access }
        guard let keys, let refresh = Vault.read() else { throw Oops(text: "You're signed out.") }
        let (s, r) = try await form("token", ["client_id": keys.id, "client_secret": keys.secret, "refresh_token": refresh, "grant_type": "refresh_token"])
        if s == 200 { keep(r); return access }
        if r["error"] as? String == "invalid_grant" { forget(); throw Oops(text: "Your sign-in expired. Please sign in again.") }
        throw Oops(text: "Google isn't answering right now.")
    }

    // MARK: YouTube
    @discardableResult
    private func yt(_ path: String, _ q: [String: String], method: String = "GET", body: [String: Any]? = nil) async throws -> [String: Any] {
        var parts = URLComponents(string: "https://www.googleapis.com/youtube/v3/" + path)!
        parts.queryItems = q.map { URLQueryItem(name: $0.key, value: $0.value) }
        for again in [false, true] {
            var req = URLRequest(url: parts.url!)
            req.httpMethod = method
            req.setValue("Bearer " + (try await token(force: again)), forHTTPHeaderField: "Authorization")
            if let body {
                req.httpBody = try JSONSerialization.data(withJSONObject: body)
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            let (d, res) = try await URLSession.shared.data(for: req)
            let status = (res as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 && !again { continue }
            if (200..<300).contains(status) { return (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:] }
            let text = String(decoding: d, as: UTF8.self)
            if text.contains("quotaExceeded") { throw Oops(text: "YouTube's daily limit is used up. Try again tomorrow.") }
            if text.contains("accessNotConfigured") || text.contains("SERVICE_DISABLED") { throw Oops(text: "Turn on YouTube Data API v3 for your Google project, then refresh.") }
            throw Oops(text: "YouTube said no (error \(status)).")
        }
        throw Oops(text: "YouTube said no.")
    }
    private func every(_ path: String, _ q: [String: String], pages: Int) async throws -> [[String: Any]] {
        var out: [[String: Any]] = [], next: String?
        for _ in 0..<pages {
            var q = q
            q["maxResults"] = "50"
            if let next { q["pageToken"] = next }
            let d = try await yt(path, q)
            out += d["items"] as? [[String: Any]] ?? []
            next = d["nextPageToken"] as? String
            if next == nil { break }
        }
        return out
    }
    private func picture(_ snippet: [String: Any]) -> String {
        let t = snippet["thumbnails"] as? [String: [String: Any]] ?? [:]
        return (t["medium"] ?? t["high"] ?? t["default"])?["url"] as? String ?? ""
    }
    private func video(_ x: [String: Any]) -> Video? {
        guard let id = x["id"] as? String, let n = x["snippet"] as? [String: Any] else { return nil }
        let live = n["liveBroadcastContent"] as? String == "live"
        let length = (x["contentDetails"] as? [String: Any])?["duration"] as? String ?? ""
        let views = (x["statistics"] as? [String: Any])?["viewCount"] as? String ?? ""
        var date = ""
        if let p = n["publishedAt"] as? String, let d = ISO8601DateFormatter().date(from: p) { date = RelativeDateTimeFormatter().localizedString(for: d, relativeTo: Date()) }
        return Video(id: id, title: n["title"] as? String ?? "", channel: n["channelTitle"] as? String ?? "", channelId: n["channelId"] as? String ?? "",
                     date: date, dur: live ? -1 : Self.seconds(length), views: Int(views) ?? 0, account: true)
    }
    static func seconds(_ iso: String) -> Int {
        var total = 0, n = 0
        for c in iso {
            if let d = c.wholeNumberValue { n = n * 10 + d; continue }
            switch c { case "D": total += n * 86400; case "H": total += n * 3600; case "M": total += n * 60; case "S": total += n; default: break }
            n = 0
        }
        return total
    }

    func sync() async throws {
        let me = try await yt("channels", ["part": "snippet", "mine": "true"])
        let s = (me["items"] as? [[String: Any]])?.first?["snippet"] as? [String: Any] ?? [:]
        name = s["title"] as? String ?? "Your account"
        avatar = picture(s)
        UserDefaults.standard.set(name, forKey: "betse.me"); UserDefaults.standard.set(avatar, forKey: "betse.face")
        let subs = try await every("subscriptions", ["part": "snippet", "mine": "true", "order": "alphabetical"], pages: 20).compactMap { x -> Channel? in
            guard let n = x["snippet"] as? [String: Any], let id = (n["resourceId"] as? [String: Any])?["channelId"] as? String else { return nil }
            return Channel(id: id, name: n["title"] as? String ?? "", avatar: picture(n), subId: x["id"] as? String ?? "account")
        }
        let ids = Set(subs.map(\.id))
        store.subs = subs + store.subs.filter { $0.subId.isEmpty && !ids.contains($0.id) }
        let likes = try await every("videos", ["part": "snippet,contentDetails,statistics", "myRating": "like"], pages: 4).compactMap(video)
        store.liked = likes + store.liked.filter { !$0.account && !likes.contains($0) }
        store.youtubeLists = try await every("playlists", ["part": "snippet,contentDetails", "mine": "true"], pages: 4).compactMap { x in
            guard let id = x["id"] as? String else { return nil }
            return Playlist(id: id, name: (x["snippet"] as? [String: Any])?["title"] as? String ?? "", size: (x["contentDetails"] as? [String: Any])?["itemCount"] as? Int ?? 0)
        }
    }
    func videos(in list: String) async throws -> [Video] {
        let ids = try await every("playlistItems", ["part": "contentDetails", "playlistId": list], pages: 4).compactMap { ($0["contentDetails"] as? [String: Any])?["videoId"] as? String }
        var found: [String: Video] = [:]
        for i in stride(from: 0, to: ids.count, by: 50) {
            let d = try await yt("videos", ["part": "snippet,contentDetails,statistics", "id": ids[i..<min(i + 50, ids.count)].joined(separator: ",")])
            for x in d["items"] as? [[String: Any]] ?? [] { if let v = video(x) { found[v.id] = v } }
        }
        return ids.compactMap { found[$0] }
    }

    // MARK: changes — made here first, then on YouTube one at a time. If YouTube refuses, they're undone.
    private func send(_ work: @escaping () async throws -> Void, undo: @escaping () -> Void) {
        guard signedIn else { return }
        let before = sending
        sending = Task {
            await before?.value
            do { try await work() } catch { undo(); store.say("Not saved to YouTube: " + error.localizedDescription) }
        }
    }
    func toggleSub(_ c: Channel) {
        if let old = store.subs.first(where: { $0.id == c.id }) {
            store.subs.removeAll { $0.id == c.id }
            store.say("Unsubscribed from " + c.name)
            send({ [self] in
                let id = newSubs[c.id] ?? old.subId
                if !id.isEmpty { try await yt("subscriptions", ["id": id], method: "DELETE"); newSubs[c.id] = nil }
            }, undo: { [self] in store.subs.insert(old, at: 0) })
        } else {
            store.subs.insert(c, at: 0)
            store.say("Subscribed to " + c.name)
            send({ [self] in
                let r = try await yt("subscriptions", ["part": "snippet"], method: "POST", body: ["snippet": ["resourceId": ["kind": "youtube#channel", "channelId": c.id]]])
                newSubs[c.id] = r["id"] as? String
                if let i = store.subs.firstIndex(where: { $0.id == c.id }) { store.subs[i].subId = r["id"] as? String ?? "" }
            }, undo: { [self] in store.subs.removeAll { $0.id == c.id } })
        }
    }
    func toggleLike(_ v: Video) {
        let on = !store.liked.contains(v), likes = store.liked, dislikes = store.disliked
        store.liked.removeAll { $0 == v }
        if on { store.liked.insert(v, at: 0); store.disliked.removeAll { $0 == v.id } }
        store.say(on ? "Liked" : "Like removed")
        send({ [self] in try await yt("videos/rate", ["id": v.id, "rating": on ? "like" : "none"], method: "POST") }, undo: { [self] in store.liked = likes; store.disliked = dislikes })
    }
    func toggleDislike(_ v: Video) {
        let on = !store.disliked.contains(v.id), likes = store.liked, dislikes = store.disliked
        store.disliked.removeAll { $0 == v.id }
        if on { store.disliked.insert(v.id, at: 0); store.liked.removeAll { $0 == v } }
        store.say(on ? "Disliked" : "Dislike removed")
        send({ [self] in try await yt("videos/rate", ["id": v.id, "rating": on ? "dislike" : "none"], method: "POST") }, undo: { [self] in store.liked = likes; store.disliked = dislikes })
    }
}

/// The sign-in is kept in the Apple TV's keychain.
enum Vault {
    private static let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "betse.google", kSecAttrAccount as String: "refresh"]
    static func read() -> String? {
        var q = base, out: CFTypeRef?
        q[kSecReturnData as String] = true
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func write(_ s: String) -> Bool {
        clear()
        var q = base
        q[kSecValueData as String] = Data(s.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
    static func clear() { SecItemDelete(base as CFDictionary) }
}
