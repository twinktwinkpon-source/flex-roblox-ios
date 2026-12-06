import SwiftUI
import UIKit

// MARK: - Model

struct ProfileBadge: Identifiable, Hashable {
    let id: Int
    let name: String
    let iconURL: URL?
    let awarded: Int?
}

// MARK: - Store

/// Everything the profile page prints, read straight off the mirror: the public account
/// record, the live balance, the owned collectibles, the worn set and the earned badges.
@MainActor
final class ProfileStore: ObservableObject {
    @Published private(set) var profile: UserProfile?
    @Published private(set) var robux: Int?
    @Published private(set) var wearing: [WornAsset] = []
    @Published private(set) var badges: [ProfileBadge] = []
    @Published private(set) var owned = 0
    @Published private(set) var ownedValue = 0
    @Published private(set) var friends = 0
    @Published private(set) var loading = true
    @Published private(set) var toast: String?

    private let base: URL
    private let client: RobloxClient
    private var loadedOnce = false
    private var toastTask: Task<Void, Never>?

    nonisolated init(base: URL) {
        self.base = base
        client = RobloxClient(base: base)
    }

    /// `/larp/avatar.png` is rendered per request (the mirror sends `cache-control: no-store`),
    /// so it always shows the outfit that is worn right now.
    var avatarURL: URL? { URL(string: "/larp/avatar.png", relativeTo: base) }
    var headshotURL: URL? { URL(string: "/larp/headshot.png", relativeTo: base) }

    /// "2026-11-03T12:26:49.15Z" → "3 ноября 2026".
    var joined: String? {
        guard let raw = profile?.created, raw.count >= 10 else { return nil }
        let input = DateFormatter()
        input.locale = Locale(identifier: "en_US_POSIX")
        input.dateFormat = "yyyy-MM-dd"
        guard let date = input.date(from: String(raw.prefix(10))) else { return nil }
        let out = DateFormatter()
        out.locale = Locale(identifier: "ru_RU")
        out.dateFormat = "d MMMM yyyy"
        return out.string(from: date)
    }

    func load() async {
        if !loadedOnce { loading = true }

        if let value = try? await client.profile() { profile = value }
        if let value = try? await client.balance() { robux = Int(value) }
        if let count = try? await client.friendsCount() { friends = count }

        var names: [Int: String] = [:]
        if let inventory = try? await client.inventory() {
            owned = inventory.count
            ownedValue = inventory.reduce(0) { $0 + ($1.recentAveragePrice ?? 0) }
            for entry in inventory { names[entry.assetId] = entry.name }
        }

        if let catalog = try? await client.catalog() {
            for item in catalog where names[item.id] == nil { names[item.id] = item.name }
        }

        let ids = (try? await client.worn()) ?? []
        var images: [Int: URL] = [:]
        if let thumbs = try? await client.thumbs(for: Array(ids)) { images = thumbs }
        wearing = ids.sorted().map {
            WornAsset(id: $0, name: names[$0] ?? "Asset \($0)", imageURL: images[$0])
        }

        if let list = try? await client.badges(limit: 12) {
            var icons: [Int: URL] = [:]
            let imageIDs = list.compactMap { $0.iconImageId }
            if let map = try? await client.thumbs(for: imageIDs) { icons = map }
            badges = list.map { entry in
                ProfileBadge(id: entry.id,
                             name: entry.name,
                             iconURL: entry.iconImageId.flatMap { icons[$0] },
                             awarded: entry.awardedCount)
            }
        }

        loading = false
        loadedOnce = true
    }

    func copyID() {
        guard let id = profile?.id else { return }
        UIPasteboard.general.string = String(id)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        say("ID скопирован")
    }

    private func say(_ text: String) {
        toastTask?.cancel()
        toast = text
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if !Task.isCancelled { self?.toast = nil }
        }
    }
}

// MARK: - Screen

/// The account page: banner with the live full-body render, stat row, currently worn grid,
/// badge strip and the shortcuts into the wardrobe / marketplace / Robux screens.
/// Everything is SwiftUI over the mirror — no web view anywhere.
struct ProfileView: View {
    let base: URL
    var openWardrobe: (String) -> Void = { _ in }
    var openMarket: () -> Void = {}
    var openRobux: () -> Void = {}
    var openAvatar: () -> Void = {}

    @StateObject private var store: ProfileStore
    @Environment(\.dismiss) private var dismiss

    private let bg = Color(red: 0.106, green: 0.114, blue: 0.125)
    private let card = Color(red: 0.141, green: 0.149, blue: 0.161)
    private let accent = Color(red: 0.0, green: 0.64, blue: 1.0)

    init(
        base: URL,
        openWardrobe: @escaping (String) -> Void = { _ in },
        openMarket: @escaping () -> Void = {},
        openRobux: @escaping () -> Void = {},
        openAvatar: @escaping () -> Void = {}
    ) {
        self.base = base
        self.openWardrobe = openWardrobe
        self.openMarket = openMarket
        self.openRobux = openRobux
        self.openAvatar = openAvatar
        _store = StateObject(wrappedValue: ProfileStore(base: base))
    }

    var body: some View {
        ZStack {
            bg.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    banner
                    statRow
                    actions
                    inventoryLine
                    wearingSection
                    badgesSection
                    aboutSection
                    footer
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 12)
            }
            .refreshable { await store.load() }

            if let toast = store.toast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color(white: 0.2))
                        .foregroundColor(.white)
                        .clipShape(Capsule())
                        .padding(.bottom, 18)
                }
                .transition(.opacity)
                .allowsHitTesting(false)
            }
        }
        .task { await store.load() }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 32, height: 32)
                    .background(Color.white.opacity(0.08))
                    .foregroundColor(.white.opacity(0.9))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)

            Text("Профиль")
                .font(.system(size: 22, weight: .heavy, design: .rounded))
                .foregroundColor(.white)

            Spacer()

            Menu {
                Button {
                    Task { await store.load() }
                } label: {
                    Label("Обновить", systemImage: "arrow.clockwise")
                }
                Button {
                    store.copyID()
                } label: {
                    Label("Скопировать ID", systemImage: "doc.on.doc")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 32, height: 32)
                    .background(Color.white.opacity(0.08))
                    .foregroundColor(.white.opacity(0.85))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 4)
    }

    // MARK: Banner

    private var banner: some View {
        ZStack(alignment: .bottomLeading) {
            Color.black

            RadialGradient(
                colors: [accent.opacity(0.30), Color.black],
                center: .init(x: 0.5, y: 0.42),
                startRadius: 8,
                endRadius: 210
            )

            if let url = store.avatarURL {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFit()
                    case .failure:
                        Image(systemName: "person.crop.rectangle")
                            .font(.system(size: 44))
                            .foregroundColor(.white.opacity(0.2))
                    default:
                        ProgressView().tint(.white.opacity(0.35))
                    }
                }
                .padding(.top, 6)
            }

            LinearGradient(
                colors: [Color.clear, Color.black.opacity(0.55), Color.black.opacity(0.92)],
                startPoint: .center,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(store.profile?.displayName ?? "Загрузка…")
                        .font(.system(size: 24, weight: .heavy, design: .rounded))
                        .foregroundColor(.white)
                        .lineLimit(1)

                    if store.profile?.verified == true {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 14))
                            .foregroundColor(accent)
                    }
                }

                HStack(spacing: 6) {
                    if let name = store.profile?.name, name != store.profile?.displayName {
                        Text("@\(name)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.white.opacity(0.68))
                        Text("·")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.3))
                    }
                    Text("ID \(String(store.profile?.id ?? 0))")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.55))
                        .monospacedDigit()
                }

                if let joined = store.joined {
                    Text("С нами с \(joined)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.white.opacity(0.45))
                }
            }
            .padding(16)
        }
        .frame(height: 372)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.white.opacity(0.07), lineWidth: 1)
        )
    }

    // MARK: Stats

    private var statRow: some View {
        HStack(spacing: 0) {
            Button(action: openRobux) {
                stat(store.robux.map { Fmt.compact($0) } ?? "—", "Robux")
            }
            .buttonStyle(.plain)

            divider
            stat("\(store.owned)", "Предметы")
            divider
            stat("\(store.wearing.count)", "Надето")
            divider
            stat("\(store.friends)", "Друзья")
        }
        .padding(.vertical, 12)
        .background(card)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var divider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.07))
            .frame(width: 1, height: 26)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 18, weight: .heavy, design: .rounded))
                .foregroundColor(.white)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.55)
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(.white.opacity(0.45))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Actions

    private var actions: some View {
        VStack(spacing: 10) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                openWardrobe("Все")
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "tshirt.fill")
                        .font(.system(size: 15, weight: .semibold))
                    Text("Сменить образ")
                        .font(.system(size: 15, weight: .bold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(accent)
                .foregroundColor(.white)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)

            HStack(spacing: 10) {
                secondary("3D-аватар", "cube.transparent") {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    openAvatar()
                }
                secondary("Каталог", "bag.fill") {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    openMarket()
                }
            }
        }
    }

    private func secondary(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(accent)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white.opacity(0.88))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 11)
            .background(card)
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: Inventory line

    private var inventoryLine: some View {
        HStack(spacing: 8) {
            Image(systemName: "shippingbox.fill")
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.4))
            Text("Коллекция: \(store.owned) \(store.owned == 1 ? "предмет" : "предмета") на ~\(Fmt.compact(store.ownedValue)) R$ по средней цене")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.white.opacity(0.5))
                .lineLimit(2)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(card.opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    // MARK: Wearing

    private var wearingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Сейчас надето")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundColor(.white.opacity(0.9))
                Text("\(store.wearing.count)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.4))
                Spacer()
                Button {
                    openWardrobe("Все")
                } label: {
                    Text("Изменить")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(accent)
                }
                .buttonStyle(.plain)
            }

            if store.loading && store.wearing.isEmpty {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(0..<3, id: \.self) { _ in ProfileSkeleton(card: card) }
                }
            } else if store.wearing.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tshirt")
                        .font(.system(size: 24))
                        .foregroundColor(.white.opacity(0.25))
                    Text("Аватар раздет")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white.opacity(0.5))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 22)
                .background(card.opacity(0.5))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(store.wearing) { asset in
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            openWardrobe("Все")
                        } label: {
                            ProfileItemCell(asset: asset, card: card)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var columns: [GridItem] {
        [GridItem(.flexible(), spacing: 10),
         GridItem(.flexible(), spacing: 10),
         GridItem(.flexible(), spacing: 10)]
    }

    // MARK: Badges

    @ViewBuilder
    private var badgesSection: some View {
        if !store.badges.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Достижения")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundColor(.white.opacity(0.9))
                    Text("\(store.badges.count)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white.opacity(0.4))
                    Spacer()
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(store.badges) { badge in
                            VStack(spacing: 6) {
                                ZStack {
                                    Circle().fill(Color.white.opacity(0.06))
                                    if let url = badge.iconURL {
                                        AsyncImage(url: url) { phase in
                                            switch phase {
                                            case .success(let image):
                                                image.resizable().scaledToFit().padding(5)
                                            default:
                                                Image(systemName: "rosette")
                                                    .font(.system(size: 16))
                                                    .foregroundColor(.white.opacity(0.3))
                                            }
                                        }
                                        .frame(width: 46, height: 46)
                                        .clipped()
                                    } else {
                                        Image(systemName: "rosette")
                                            .font(.system(size: 16))
                                            .foregroundColor(.white.opacity(0.3))
                                    }
                                }
                                .frame(width: 46, height: 46)

                                Text(badge.name)
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundColor(.white.opacity(0.7))
                                    .lineLimit(2)
                                    .multilineTextAlignment(.center)
                                    .frame(height: 24, alignment: .top)
                            }
                            .frame(width: 74)
                            .padding(.vertical, 10)
                            .background(card)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }
            }
        }
    }

    // MARK: About

    @ViewBuilder
    private var aboutSection: some View {
        if let about = store.profile?.about, !about.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                Text("О себе")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundColor(.white.opacity(0.9))
                Text(about)
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.62))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(card)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private var footer: some View {
        Text("Данные читаются с зеркала Roblox · профиль не редактируется")
            .font(.system(size: 10, weight: .medium))
            .foregroundColor(.white.opacity(0.28))
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, 2)
    }
}

// MARK: - Cells

private struct ProfileItemCell: View {
    let asset: WornAsset
    let card: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(card)

                if let url = asset.imageURL {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFit().padding(6)
                        case .failure:
                            Image(systemName: "shippingbox")
                                .font(.system(size: 20))
                                .foregroundColor(.white.opacity(0.25))
                        default:
                            ProgressView().tint(.white.opacity(0.4))
                        }
                    }
                } else {
                    Image(systemName: "shippingbox")
                        .font(.system(size: 20))
                        .foregroundColor(.white.opacity(0.25))
                }
            }
            .aspectRatio(1, contentMode: .fit)

            Text(asset.name)
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(.white.opacity(0.85))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(height: 24, alignment: .topLeading)
        }
    }
}

private struct ProfileSkeleton: View {
    let card: Color
    @State private var pulse = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(card)
                .aspectRatio(1, contentMode: .fit)
            RoundedRectangle(cornerRadius: 4).fill(card.opacity(0.7)).frame(height: 9)
        }
        .opacity(pulse ? 0.55 : 1.0)
        .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulse)
        .onAppear { pulse = true }
    }
}

// MARK: - Header avatar

/// The little account circle the Главная and Аватар headers put next to the balance capsule.
/// The mirror renders `/larp/headshot.png` per request, so it follows the worn outfit too.
struct ProfileAvatarButton: View {
    let base: URL
    var size: CGFloat = 32

    var body: some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.10))

            AsyncImage(url: URL(string: "/larp/headshot.png", relativeTo: base)) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                        .frame(width: size, height: size)
                        .clipped()
                default:
                    Image(systemName: "person.fill")
                        .font(.system(size: size * 0.42, weight: .semibold))
                        .foregroundColor(.white.opacity(0.55))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(Color.white.opacity(0.16), lineWidth: 1))
    }
}
