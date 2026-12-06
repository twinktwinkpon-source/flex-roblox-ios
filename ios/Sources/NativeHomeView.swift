import SwiftUI
import UIKit
import Foundation

// MARK: - Formatting

enum Fmt {
    /// 1_234_567 -> "1.2M", 612_345 -> "612K" — the compact form Roblox prints under a tile.
    static func compact(_ value: Int) -> String {
        let v = Double(value)
        if v >= 1_000_000 {
            return String(format: v >= 10_000_000 ? "%.0fM" : "%.1fM", v / 1_000_000)
        }
        if v >= 1_000 {
            return String(format: v >= 10_000 ? "%.0fK" : "%.1fK", v / 1_000)
        }
        return "\(value)"
    }

    static func robux(_ value: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.groupingSeparator = ","
        f.groupingSize = 3
        f.usesGroupingSeparator = true
        f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}

// MARK: - Feed

/// One tile of the discover feed. `id` is the Roblox *universe* id: that is what the
/// thumbnail API keys on, and what the cover request below is built from.
struct GameInfo: Identifiable, Hashable {
    let id: Int
    let placeID: Int
    let name: String
    let creator: String
    let genre: String
    let playing: Int
    let blurb: String
}

/// The feed itself. Universe ids were resolved from the place ids through the mirror
/// (`/rbxapi/universes/v1/places/<place>/universe`) and every name was read back from the
/// proxied game page, so a tile never shows the wrong art. Player counts are the snapshot
/// baked into the build — the mirror has no live presence endpoint.
enum HomeFeed {
    static let continueIDs: [Int] = [383310974, 994732206, 2440500124]

    static let games: [GameInfo] = [
        GameInfo(id: 383310974, placeID: 920587237, name: "Adopt Me!",
                 creator: "Uplift Games", genre: "Симулятор", playing: 284_311,
                 blurb: "Заводи питомцев, строй дом и обменивайся с другими игроками в самом большом городе Adopt Me."),
        GameInfo(id: 1686885941, placeID: 4924922222, name: "Brookhaven RP",
                 creator: "Wolfpaq", genre: "Ролевые", playing: 612_874,
                 blurb: "Город без правил: работа, дом, машины и соседи. Ролевая песочница, в которой живёт полмиллиона человек одновременно."),
        GameInfo(id: 994732206, placeID: 2753915549, name: "Blox Fruits",
                 creator: "Gamer Robot", genre: "Экшен", playing: 218_502,
                 blurb: "Найди фрукт, прокачай стиль боя и выйди в море. Три моря, рейды и боссы на каждом острове."),
        GameInfo(id: 66654135, placeID: 142823291, name: "Murder Mystery 2",
                 creator: "Nikilis", genre: "Экшен", playing: 96_204,
                 blurb: "Один шериф, один убийца, десять невинных. Собирай ножи и пистолеты, открывай кейсы и раскрывай убийство."),
        GameInfo(id: 1516533665, placeID: 4623386862, name: "Piggy",
                 creator: "MiniToon", genre: "Хоррор", playing: 18_640,
                 blurb: "Выберись из карты, пока Piggy не нашла тебя. Пазлы, ключи и двери — и один шанс на побег."),
        GameInfo(id: 703124385, placeID: 1962086868, name: "Tower of Hell",
                 creator: "YXCeptional Studios", genre: "Обби", playing: 52_118,
                 blurb: "Башня, которая перестраивается каждые десять минут. Дойди до верха, пока платформы не исчезли."),
        GameInfo(id: 140239261, placeID: 370731277, name: "MeepCity",
                 creator: "Alexnewtron", genre: "Ролевые", playing: 21_733,
                 blurb: "Город мипов: вечеринки, дома, мебель и рыбалка. Классика ролевых песочниц Roblox."),
        GameInfo(id: 245662005, placeID: 606849621, name: "Jailbreak",
                 creator: "Badimo", genre: "Экшен", playing: 34_902,
                 blurb: "Побег из тюрьмы или погоня за беглецами — выбирай сторону. Полиция, вертолёты и банковские ограбления."),
        GameInfo(id: 65241, placeID: 189707, name: "Natural Disaster Survival",
                 creator: "Stickmasterluke", genre: "Выживание", playing: 24_517,
                 blurb: "Остров, землетрясения и метеориты. Успей добежать до укрытия и остаться последним выжившим."),
        GameInfo(id: 47545, placeID: 192800, name: "Work at a Pizza Place",
                 creator: "Dued1", genre: "Симулятор", playing: 26_380,
                 blurb: "Пеки пиццу, развози заказы и покупай мебель в свою квартиру. Работа, которая не надоедает."),
        GameInfo(id: 2440500124, placeID: 6516141723, name: "DOORS",
                 creator: "LSPLASH", genre: "Хоррор", playing: 61_905,
                 blurb: "Сто дверей, темнота и то, что живёт за ними. Ищи ключи, прячься в шкафах и не оглядывайся."),
        GameInfo(id: 3317771874, placeID: 8737899170, name: "Pet Simulator 99!",
                 creator: "BIG Games", genre: "Симулятор", playing: 44_271,
                 blurb: "Ломай сундуки, собирай питомцев и фарми монеты. Золотые, радужные и огромные — коллекция без конца."),
        GameInfo(id: 111958650, placeID: 286090429, name: "Arsenal",
                 creator: "ROLVE", genre: "Шутер", playing: 47_806,
                 blurb: "Быстрые перестрелки с ротацией оружия. Убей — получи пушку посложнее."),
        GameInfo(id: 113491250, placeID: 292439477, name: "Phantom Forces",
                 creator: "StyLis Studios", genre: "Шутер", playing: 18_259,
                 blurb: "Тактический шутер с реалистичной отдачей и десятками стволов. Побеждает не скорость, а позиция."),
        GameInfo(id: 73885730, placeID: 155615604, name: "Prison Life",
                 creator: "Aesthetical", genre: "Экшен", playing: 15_144,
                 blurb: "Тюрьма, охрана и побег. Найди инструменты, открой ворота и не попадись надзирателю.")
    ]

    static func game(id: Int) -> GameInfo? { games.first { $0.id == id } }
}

// MARK: - Store

@MainActor
final class HomeStore: ObservableObject {
    @Published private(set) var covers: [Int: URL] = [:]
    @Published private(set) var gallery: [Int: [URL]] = [:]
    @Published private(set) var robux: Int?
    @Published private(set) var loading = true
    @Published private(set) var failedCovers = false

    private let client: RobloxClient
    private var loadedOnce = false

    nonisolated init(base: URL) {
        client = RobloxClient(base: base)
    }

    func load() async {
        if !loadedOnce { loading = true }
        failedCovers = false

        let ids = HomeFeed.games.map { $0.id }
        do {
            let map = try await client.gameCovers(ids, count: 3)
            for (universe, urls) in map {
                covers[universe] = urls.first
                gallery[universe] = urls
            }
            if map.isEmpty { failedCovers = true }
        } catch {
            failedCovers = true
        }

        if let value = try? await client.balance() {
            robux = Int(value)
        }

        loading = false
        loadedOnce = true
    }
}

// MARK: - Screen

struct NativeHomeView: View {
    let base: URL
    var openRobux: () -> Void = {}
    var openProfile: () -> Void = {}

    @StateObject private var store: HomeStore
    @State private var query = ""
    @State private var genre = "Все"
    @State private var selected: GameInfo?
    @State private var connecting: GameInfo?
    @State private var serversBusy = false

    private let bg = Color(red: 0.106, green: 0.114, blue: 0.125)
    private let card = Color(red: 0.141, green: 0.149, blue: 0.161)
    private let accent = Color(red: 0.0, green: 0.64, blue: 1.0)

    init(base: URL, openRobux: @escaping () -> Void = {}, openProfile: @escaping () -> Void = {}) {
        self.base = base
        self.openRobux = openRobux
        self.openProfile = openProfile
        _store = StateObject(wrappedValue: HomeStore(base: base))
    }

    var body: some View {
        ZStack {
            bg.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    searchField
                    genreChips

                    if showingContinue {
                        continueSection
                    }

                    gridSection

                    Color.clear.frame(height: 8)
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
            }
            .refreshable { await store.load() }

            if let game = connecting {
                connectingOverlay(game)
            }
        }
        .task { await store.load() }
        .sheet(item: $selected) { game in
            GameDetailSheet(
                game: game,
                cover: store.covers[game.id],
                gallery: store.gallery[game.id] ?? [],
                card: card,
                accent: accent
            ) { joined in
                join(joined)
            }
            .preferredColorScheme(.dark)
        }
        .alert("Все серверы заняты", isPresented: $serversBusy) {
            Button("Понятно", role: .cancel) {}
        } message: {
            Text("Игра не смогла выдать слот. Попробуй ещё раз через минуту.")
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Text("Главная")
                .font(.system(size: 30, weight: .heavy, design: .rounded))
                .foregroundColor(.white)

            Spacer()

            Button(action: openRobux) {
                HStack(spacing: 6) {
                    Image(systemName: "dollarsign.circle.fill")
                        .font(.system(size: 15))
                        .foregroundColor(Color(red: 0.0, green: 0.69, blue: 0.44))
                    Text(store.robux.map { $0 >= 1_000_000 ? Fmt.compact($0) : Fmt.robux($0) } ?? "—")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .monospacedDigit()
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(Color.white.opacity(0.08))
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                openProfile()
            } label: {
                ProfileAvatarButton(base: base, size: 32)
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 4)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.white.opacity(0.4))

            TextField("Поиск игр", text: $query)
                .font(.system(size: 15))
                .foregroundColor(.white)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .submitLabel(.search)

            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundColor(.white.opacity(0.35))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background(card)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var genres: [String] {
        var seen: [String] = ["Все"]
        for game in HomeFeed.games where !seen.contains(game.genre) {
            seen.append(game.genre)
        }
        return seen
    }

    private var genreChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(genres, id: \.self) { name in
                    Button {
                        tap()
                        genre = name
                    } label: {
                        Text(name)
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 7)
                            .background(genre == name ? Color.white.opacity(0.92) : card)
                            .foregroundColor(genre == name ? Color(white: 0.09) : Color.white.opacity(0.78))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 1)
        }
    }

    // MARK: Continue

    private var showingContinue: Bool {
        query.isEmpty && genre == "Все" && !HomeFeed.continueIDs.isEmpty
    }

    private var continueSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Продолжить")
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundColor(.white)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(HomeFeed.continueIDs.compactMap { HomeFeed.game(id: $0) }) { game in
                        Button { open(game) } label: {
                            ContinueCard(game: game, cover: store.covers[game.id])
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 1)
            }
        }
    }

    // MARK: Grid

    private var visibleGames: [GameInfo] {
        var list = HomeFeed.games
        if genre != "Все" { list = list.filter { $0.genre == genre } }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !needle.isEmpty {
            list = list.filter {
                $0.name.lowercased().contains(needle) || $0.creator.lowercased().contains(needle)
            }
        }
        return list
    }

    private var gridSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(query.isEmpty && genre == "Все" ? "Популярное сейчас" : "Результаты")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                Spacer()
                Text("\(visibleGames.count)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.4))
            }

            if store.loading {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 16) {
                    ForEach(0..<6, id: \.self) { _ in SkeletonTile(card: card) }
                }
            } else if visibleGames.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 30))
                        .foregroundColor(.white.opacity(0.25))
                    Text("Ничего не нашлось")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white.opacity(0.55))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 16) {
                    ForEach(visibleGames) { game in
                        Button { open(game) } label: {
                            GameTile(game: game, cover: store.covers[game.id])
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if store.failedCovers {
                Text("Обложки не загрузились — потяни вниз, чтобы повторить")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.4))
            }
        }
    }

    // MARK: Actions

    private func tap() {
        let gen = UIImpactFeedbackGenerator(style: .light)
        gen.impactOccurred()
    }

    private func open(_ game: GameInfo) {
        tap()
        selected = game
    }

    private func join(_ game: GameInfo) {
        selected = nil
        tap()
        connecting = game

        Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            connecting = nil
            serversBusy = true
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
    }

    private func connectingOverlay(_ game: GameInfo) -> some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea()

            VStack(spacing: 14) {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: .white))
                    .scaleEffect(1.3)

                Text("Подключаемся")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundColor(.white)

                Text(game.name)
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.7))

                Text("Ищем свободный сервер…")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.45))
                    .padding(.top, 2)
            }
            .padding(.horizontal, 30)
            .padding(.vertical, 26)
            .background(Color(red: 0.13, green: 0.14, blue: 0.15))
            .clipShape(RoundedRectangle(cornerRadius: 18))
        }
        .transition(.opacity)
    }
}

// MARK: - Tiles

private struct ContinueCard: View {
    let game: GameInfo
    let cover: URL?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            CoverImage(url: cover, fallback: game.name, radius: 10)
                .frame(width: 258, height: 145)

            LinearGradient(
                colors: [.clear, .black.opacity(0.72)],
                startPoint: .center,
                endPoint: .bottom
            )
            .frame(width: 258, height: 145)
            .clipShape(RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 2) {
                Text(game.name)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text("\(Fmt.compact(game.playing)) играют")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.75))
            }
            .padding(10)

            VStack {
                HStack {
                    Text("ПРОДОЛЖИТЬ")
                        .font(.system(size: 8, weight: .heavy))
                        .kerning(0.6)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.55))
                        .foregroundColor(.white.opacity(0.9))
                        .clipShape(Capsule())
                    Spacer()
                }
                Spacer()
            }
            .padding(9)
        }
        .frame(width: 258, height: 145)
    }
}

private struct GameTile: View {
    let game: GameInfo
    let cover: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverImage(url: cover, fallback: game.name, radius: 10)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)

            Text(game.name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(height: 34, alignment: .topLeading)

            HStack(spacing: 4) {
                Circle()
                    .fill(Color(red: 0.0, green: 0.76, blue: 0.48))
                    .frame(width: 5, height: 5)
                Text(Fmt.compact(game.playing))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.55))
                Spacer(minLength: 0)
            }
        }
    }
}

/// 16:9 art with the gradient that stands in while the CDN answer is on its way.
private struct CoverImage: View {
    let url: URL?
    let fallback: String
    let radius: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: radius)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.16, green: 0.19, blue: 0.22),
                                 Color(red: 0.10, green: 0.11, blue: 0.13)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            Text(initials)
                .font(.system(size: 26, weight: .heavy, design: .rounded))
                .foregroundColor(.white.opacity(0.18))

            if let url = url {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        GeometryReader { geo in
                            image.resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: geo.size.width, height: geo.size.height)
                                .clipped()
                        }
                    case .failure:
                        EmptyView()
                    default:
                        EmptyView()
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: radius))
        .overlay(
            RoundedRectangle(cornerRadius: radius)
                .stroke(Color.white.opacity(0.05), lineWidth: 1)
        )
    }

    private var initials: String {
        let letters = fallback.split(separator: " ").prefix(2).compactMap { $0.first }
        return String(letters).uppercased()
    }
}

private struct SkeletonTile: View {
    let card: Color
    @State private var pulse = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RoundedRectangle(cornerRadius: 10)
                .fill(card)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
            RoundedRectangle(cornerRadius: 4).fill(card).frame(height: 12)
            RoundedRectangle(cornerRadius: 4).fill(card.opacity(0.7)).frame(width: 70, height: 9)
        }
        .opacity(pulse ? 0.55 : 1.0)
        .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulse)
        .onAppear { pulse = true }
    }
}

// MARK: - Detail

private struct GameDetailSheet: View {
    let game: GameInfo
    let cover: URL?
    let gallery: [URL]
    let card: Color
    let accent: Color
    var onJoin: (GameInfo) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color(red: 0.106, green: 0.114, blue: 0.125).ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ZStack(alignment: .bottomLeading) {
                        CoverImage(url: cover, fallback: game.name, radius: 0)
                            .aspectRatio(16.0 / 9.0, contentMode: .fit)

                        LinearGradient(
                            colors: [.clear, Color(red: 0.106, green: 0.114, blue: 0.125)],
                            startPoint: .center,
                            endPoint: .bottom
                        )
                        .allowsHitTesting(false)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(game.name)
                                .font(.system(size: 24, weight: .heavy, design: .rounded))
                                .foregroundColor(.white)
                                .lineLimit(2)
                            Text("от \(game.creator)")
                                .font(.system(size: 12))
                                .foregroundColor(.white.opacity(0.65))
                        }
                        .padding(16)
                    }
                    .frame(maxWidth: .infinity)

                    HStack(spacing: 12) {
                        stat("Онлайн", Fmt.compact(game.playing))
                        stat("Жанр", game.genre)
                        stat("Доступ", "Бесплатно")
                    }
                    .padding(.horizontal, 16)

                    Text(game.blurb)
                        .font(.system(size: 14))
                        .foregroundColor(.white.opacity(0.78))
                        .padding(.horizontal, 16)

                    if !gallery.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Кадры из игры")
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                                .foregroundColor(.white)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(0..<min(gallery.count, 4), id: \.self) { index in
                                        CoverImage(url: gallery[index], fallback: game.name, radius: 8)
                                            .frame(width: 176, height: 99)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                    }

                    Button {
                        onJoin(game)
                    } label: {
                        Text("Играть")
                            .font(.system(size: 16, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(accent)
                            .foregroundColor(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)

                    Color.clear.frame(height: 12)
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .padding(9)
                    .background(Color.black.opacity(0.45))
                    .foregroundColor(.white)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(14)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundColor(.white)
            Text(title)
                .font(.system(size: 10))
                .foregroundColor(.white.opacity(0.45))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 9)
        .padding(.horizontal, 10)
        .background(card)
        .clipShape(RoundedRectangle(cornerRadius: 9))
    }
}
