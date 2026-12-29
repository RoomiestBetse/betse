import SwiftUI

enum Route: Hashable {
    case watch(Video), channel(String, String), topic(String), list(String), youtubeList(String, String), saved(String), comments(Video)
}
enum Section: String, CaseIterable {
    case search, home, shorts, subs, library, history, settings, account
    var name: String { ["search": "Search", "home": "Home", "shorts": "Shorts", "subs": "Subscriptions", "library": "Library", "history": "History", "settings": "Settings", "account": "Sign in"][rawValue]! }
    var icon: String { ["search": "magnifyingglass", "home": "house.fill", "shorts": "play.rectangle.on.rectangle.fill", "subs": "play.square.stack.fill", "library": "list.bullet", "history": "clock.fill", "settings": "gearshape.fill", "account": "person.crop.circle.fill"][rawValue]! }
}

@MainActor
final class Nav: ObservableObject {
    @Published var path: [Route] = []
    @Published var section = Section(rawValue: UserDefaults.standard.string(forKey: "screen") ?? "") ?? .home
}

@main
struct BetseApp: App {
    @StateObject private var store: Store
    @StateObject private var account: Account
    @StateObject private var nav = Nav()

    init() {
        let s = Store()
        _store = StateObject(wrappedValue: s)
        _account = StateObject(wrappedValue: Account(store: s))
    }
    var body: some Scene {
        WindowGroup {
            Root().environmentObject(store).environmentObject(account).environmentObject(nav).preferredColorScheme(.dark)
        }
    }
}

struct Root: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Nav

    var body: some View {
        NavigationStack(path: $nav.path) {
            ZStack(alignment: .leading) {
                Backdrop()
                Group {
                    switch nav.section {
                    case .search: SearchPage()
                    case .home: HomePage()
                    case .shorts: ShortsPage()
                    case .subs: SubsPage()
                    case .library: LibraryPage()
                    case .history: SavedPage(kind: "history")
                    case .settings: SettingsPage()
                    case .account: AccountPage()
                    }
                }
                .padding(.leading, 110)
                .focusSection()
                SideMenu()
            }
            .ignoresSafeArea()
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Route.self) { r in
                ZStack {
                    Backdrop()
                    switch r {
                    case .watch(let v): WatchPage(video: v).id(v.id)
                    case .channel(let id, let name): ChannelPage(id: id, name: name)
                    case .topic(let t): Page(title: t) { Fetched { store.fresh(try await API.search(topics.first { $0.0 == t }?.1 ?? t)) } }
                    case .list(let id): ListPage(id: id)
                    case .youtubeList(let id, let name): YouTubeListPage(id: id, name: name)
                    case .saved(let k): SavedPage(kind: k)
                    case .comments(let v): Page(title: "Comments") { CommentsList(video: v) }
                    }
                }
                .ignoresSafeArea()
                .toolbar(.hidden, for: .navigationBar)
            }
        }
        .overlay(alignment: .top) {
            if !store.toast.isEmpty {
                Text(store.toast).font(.system(size: 26, weight: .semibold)).foregroundStyle(Color.panel)
                    .padding(.horizontal, 36).padding(.vertical, 18).background(.white.opacity(0.95), in: Capsule()).padding(.top, 50).transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: store.toast)
        .task { if let id = UserDefaults.standard.string(forKey: "watch"), nav.path.isEmpty { nav.path = [.watch(Video(id: id, title: ""))] } }
    }
}

struct Backdrop: View {
    var body: some View {
        ZStack {
            Color.page
            RadialGradient(colors: [Color(red: 0.36, green: 0.1, blue: 0.42).opacity(0.55), .clear], center: .topTrailing, startRadius: 0, endRadius: 1300)
            RadialGradient(colors: [Color(red: 0.05, green: 0.16, blue: 0.4).opacity(0.5), .clear], center: .bottomLeading, startRadius: 0, endRadius: 1100)
        }
        .ignoresSafeArea()
    }
}

/// Your icon when it has been added to the finished app, or a plain "b" otherwise.
struct Logo: View {
    var size: CGFloat = 66
    private static let own = Bundle.main.url(forResource: "logo", withExtension: "png").flatMap { UIImage(contentsOfFile: $0.path) }
    var body: some View {
        Group {
            if let i = Self.own { Image(uiImage: i).resizable().aspectRatio(contentMode: .fill) } else {
                ZStack { LinearGradient(colors: [.hot, Color(red: 0.5, green: 0.1, blue: 0.6)], startPoint: .topLeading, endPoint: .bottomTrailing); Text("b").font(.system(size: size * 0.66, weight: .heavy, design: .rounded)) }
            }
        }
        .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: size * 0.24))
    }
}

struct SideMenu: View {
    @EnvironmentObject var nav: Nav
    @EnvironmentObject var account: Account
    @FocusState private var focus: Section?

    var body: some View {
        let open = focus != nil
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 18) { Logo(); if open { (Text("bet") + Text("se").foregroundColor(.hot)).font(.system(size: 42, weight: .bold)) } }.padding(.leading, 6).padding(.bottom, 26)
            ForEach(Section.allCases, id: \.self) { s in
                Button { nav.section = s } label: {
                    HStack(spacing: 22) {
                        if s == .account, account.signedIn, !account.avatar.isEmpty { Pic(account.avatar).frame(width: 38, height: 38).clipShape(Circle()) } else { Image(systemName: s.icon).font(.system(size: 28)).frame(width: 38) }
                        if open { Text(s == .account && account.signedIn ? account.name : s.name).lineLimit(1); Spacer(minLength: 0) }
                    }
                }
                .buttonStyle(MenuStyle(on: nav.section == s))
                .focused($focus, equals: s)
                .accessibilityLabel(s.name)
            }
            Spacer()
        }
        .padding(.top, 50).padding(.horizontal, 16)
        .frame(width: open ? 370 : 110, alignment: .leading)
        .frame(maxHeight: .infinity)
        .background(open ? Color.page : Color.page.opacity(0.8))
        .shadow(color: .black.opacity(open ? 0.7 : 0), radius: 60)
        .focusSection()
        .defaultFocus($focus, nav.section)
        .animation(.easeOut(duration: 0.2), value: open)
    }
}

struct MenuStyle: ButtonStyle {
    let on: Bool
    func makeBody(configuration: Configuration) -> some View { Look(on: on, label: configuration.label) }
    struct Look<L: View>: View {
        let on: Bool
        let label: L
        @Environment(\.isFocused) private var focused
        var body: some View {
            label.font(.system(size: 27, weight: .medium)).padding(.horizontal, 20).padding(.vertical, 18)
                .foregroundStyle(focused ? Color.panel : on ? .white : .grey)
                .background(focused ? Color.white : on ? .white.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 24))
        }
    }
}
