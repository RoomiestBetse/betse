import SwiftUI

/// Home screen: search bar + trending row. Navigation via tvOS focus engine.
struct HomeView: View {
    @State private var query = ""
    @State private var results: [VideoPreview] = []
    @State private var isSearching = false
    @FocusState private var searchFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                searchBar
                content
            }
            .padding()
            .task { await loadTrending() }
        }
    }

    private var searchBar: some View {
        HStack {
            TextField("Search YouTube", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($searchFocused)
                .onSubmit { Task { await runSearch() } }
            Button("Search") { Task { await runSearch() } }
        }
    }

    @ViewBuilder
    private var content: some View {
        if isSearching {
            ProgressView("Searching…")
        } else if results.isEmpty {
            Text("Loading trending…")
                .foregroundStyle(.secondary)
        } else {
            VideoGrid(videos: results)
        }
    }

    private func runSearch() async {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        isSearching = true
        defer { isSearching = false }
        // Try instances in order until one succeeds.
        for instance in PipedClient.fallbackInstances {
            guard let url = URL(string: instance) else { continue }
            do {
                results = try await PipedClient(baseURL: url).search(query)
                return
            } catch { continue }
        }
    }

    private func loadTrending() async {
        for instance in PipedClient.fallbackInstances {
            guard let url = URL(string: instance) else { continue }
            do {
                results = try await PipedClient(baseURL: url).trending()
                return
            } catch { continue }
        }
    }
}

/// Grid of video cards. Each card is focusable for the Siri Remote.
struct VideoGrid: View {
    let videos: [VideoPreview]

    private let columns = [GridItem(.adaptive(minimum: 260), spacing: 20)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 20) {
                ForEach(videos) { video in
                    NavigationLink(value: video) {
                        VideoCard(video: video)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 8)
        }
        .navigationDestination(for: VideoPreview.self) { video in
            if let id = video.videoID {
                PlayerView(videoID: id, title: video.title ?? "")
            }
        }
    }
}

struct VideoCard: View {
    let video: VideoPreview
    @State private var isFocused = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            thumbnail
            Text(video.title ?? "Untitled")
                .font(.headline)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let channel = video.uploaderName {
                Text(channel)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .background(isFocused ? Color.white.opacity(0.15) : .clear)
        .cornerRadius(12)
        .focusEffectDisabled()
        .onFocusChanged { isFocused = $0.isFocused }
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let urlString = video.thumbnail, let url = URL(string: urlString) {
            AsyncImage(url: url) { image in
                image.resizable().aspectRatio(16/9, contentMode: .fill)
            } placeholder: {
                Rectangle().fill(.gray.opacity(0.3))
            }
            .frame(height: 150)
            .clipped()
            .cornerRadius(8)
        } else {
            Rectangle()
                .fill(.gray.opacity(0.3))
                .frame(height: 150)
                .cornerRadius(8)
        }
    }
}