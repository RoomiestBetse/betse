import Foundation

/// Second backend layer: Invidious instances.
/// Invidious exposes /api/v1/videos/{id} with adaptiveFormats containing
/// direct stream URLs (audio + video entries mixed; we filter by mimeType).
struct InvidiousFormat: Codable {
    let url: String?
    let bitrate: Int?
    let quality: String?
    let mimeType: String?
}

struct InvidiousVideo: Codable {
    let adaptiveFormats: [InvidiousFormat]?
}

enum InvidiousClient {
    /// Live-ish instance list; update via the remote instances repo later.
    static let instances = [
        "https://inv.tux.pizza",
        "https://invidious.nerdvpn.de",
        "https://invidious.privacyredirect.com",
        "https://iv.ggtyler.dev",
        "https://invidious.f5.si",
        "https://inv.nadeko.net",
    ]

    static func streams(videoID: String) async throws -> (audio: String, video: String) {
        for instance in instances {
            guard let url = URL(string: "\(instance)/api/v1/videos/\(videoID)") else { continue }
            do {
                let (data, response) = try await URLSession.shared.data(from: url)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { continue }
                let video = try JSONDecoder().decode(InvidiousVideo.self, from: data)
                let formats = video.adaptiveFormats ?? []

                let audio = formats
                    .filter { ($0.mimeType?.hasPrefix("audio") ?? false) && $0.url != nil }
                    .max { ($0.bitrate ?? 0) < ($1.bitrate ?? 0) }
                let v = formats
                    .filter { !($0.mimeType?.hasPrefix("audio") ?? false) && $0.url != nil }
                    .max { ($0.bitrate ?? 0) < ($1.bitrate ?? 0) }

                if let audio, let v, let a = audio.url, let vv = v.url {
                    return (a, vv)
                }
            } catch { continue }
        }
        throw PipedError.noStreams
    }
}