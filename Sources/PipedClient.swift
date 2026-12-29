import Foundation

// A video result from Piped search/trending endpoints.
struct VideoPreview: Identifiable, Codable, Hashable {
    let url: String?          // e.g. "/watch?v=abc123"
    let title: String?
    let uploaderName: String?
    let thumbnail: String?
    let duration: Int?        // seconds

    var id: String { url ?? UUID().uuidString }

    /// Extracts the 11-char YouTube video ID from "/watch?v=abc123".
    var videoID: String? {
        guard let url else { return nil }
        let parts = url.components(separatedBy: "v=")
        guard parts.count > 1 else { return nil }
        let id = parts[1].components(separatedBy: "&").first ?? ""
        return id.count == 11 ? id : nil
    }
}

struct SearchResponse: Codable {
    let items: [VideoPreview]
}

// One audio/video stream entry from Piped's /streams endpoint.
struct PipedStream: Codable, Hashable {
    let url: String?
    let bitrate: Int?
    let quality: String?
    let mimeType: String?
}

struct PipedStreamsResponse: Codable {
    let audioStreams: [PipedStream]?
    let videoStreams: [PipedStream]?
}

enum PipedError: Error {
    case badStatus(Int)
    case noStreams
}

/// Client for Piped API instances. The instance list is fetched from a
/// GitHub-hosted JSON file so we can fix dead instances without shipping
/// a new app build (free accounts expire in 7 days, so rebuilding is cheap
/// anyway, but this avoids App Store-style review delays).
final class PipedClient {
    /// Live instances as of Dec 2026. Kept in sync with the remote list below.
    static let fallbackInstances = [
        "https://pipedapi.ducks.party",
        "https://api.piped.private.coffee",
    ]

    /// Remote list URL (we'll create this repo once GitHub is set up).
    static let remoteListURL = URL(string: "https://raw.githubusercontent.com/RoomiestBetse/betze-instances/main/instances.json")

    let baseURL: URL

    init(baseURL: URL) {
        self.baseURL = baseURL
    }

    // MARK: - Endpoints

    func search(_ query: String) async throws -> [VideoPreview] {
        let response: SearchResponse = try await get("search", query: [
            "q": query,
            "filter": "videos",   // Piped requires the filter param
        ])
        return response.items
    }

    func trending(region: String = "US") async throws -> [VideoPreview] {
        // /trending returns a bare JSON array.
        let response: [VideoPreview] = try await get("trending", query: ["region": region])
        return response
    }

    /// Returns the best (audio, video) stream URLs for a video, trying
    /// every known instance until one works.
    func streams(videoID: String) async throws -> (audio: String, video: String) {
        var lastError: Error = PipedError.noStreams
        for instance in Self.fallbackInstances {
            guard let url = URL(string: instance) else { continue }
            let client = PipedClient(baseURL: url)
            do {
                let response: PipedStreamsResponse = try await client.get("streams/\(videoID)")
                if let (audio, video) = Self.pickBestStreams(response) {
                    return (audio, video)
                }
                lastError = PipedError.noStreams
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    // MARK: - Helpers

    private func get<T: Decodable>(_ path: String, query: [String: String] = [:]) async throws -> T {
        var components = URLComponents(url: baseURL.appendingPathComponent(path),
                                        resolvingAgainstBaseURL: false)!
        components.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = components.url else { throw PipedError.badStatus(-1) }

        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse else { throw PipedError.badStatus(-1) }
        guard http.statusCode == 200 else { throw PipedError.badStatus(http.statusCode) }
        return try JSONDecoder().decode(T.self, from: data)
    }

    /// Picks highest-bitrate MP4 video + audio (AVPlayer prefers MP4/M4A
    /// over WebM, so we filter for mp4/m4a mime types when possible).
    static func pickBestStreams(_ response: PipedStreamsResponse) -> (String, String)? {
        let video = (response.videoStreams ?? [])
            .filter { $0.url != nil && ($0.mimeType?.contains("mp4") ?? false) }
            .max { ($0.bitrate ?? 0) < ($1.bitrate ?? 0) }
        let audio = (response.audioStreams ?? [])
            .filter { $0.url != nil }
            .max { ($0.bitrate ?? 0) < ($1.bitrate ?? 0) }
        guard let video, let audio, let vURL = video.url, let aURL = audio.url else {
            return nil
        }
        return (aURL, vURL)
    }
}