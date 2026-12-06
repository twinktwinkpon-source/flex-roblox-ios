import SwiftUI
import UIKit

// MARK: - Model

/// One asset the avatar currently wears. The mirror reports ids only, so the name and the
/// thumbnail are resolved from the catalog / inventory / thumbnail endpoints.
struct WornAsset: Identifiable, Hashable {
    let id: Int
    let name: String
    let imageURL: URL?
}

// MARK: - Store

@MainActor
final class AvatarStore: ObservableObject {
    @Published private(set) var profile: UserProfile?
    @Published private(set) var worn: [WornAsset] = []
    @Published private(set) var robux: Int?
    @Published private(set) var loading = true
    @Published private(set) var errorText: String?
    @Published private(set) var busyID: Int?
    @Published private(set) var toast: String?

    private let client: RobloxClient
    private var toastTask: Task<Void, Never>?
    private var loadedOnce = false

    nonisolated init(base: URL) {
        client = RobloxClient(base: base)
    }

    func load() async {
        if !loadedOnce { loading = true }
        errorText = nil

        var names: [Int: String] = [:]
        var images: [Int: URL] = [:]

        if let inventory = try? await client.inventory() {
            for entry in inventory { names[entry.assetId] = entry.name }
        }

        if let catalog = try? await client.catalog() {
            for item in catalog {
                if names[item.id] == nil { names[item.id] = item.name }
                if let url = URL(string: item.image) { images[item.id] = url }
            }
        }

        let ids = (try? await client.worn()) ?? []
        if let thumbs = try? await client.thumbs(for: Array(ids)) {
            for (id, url) in thumbs { images[id] = url }
        }

        worn = ids
            .sorted { (names[$0] ?? "") < (names[$1] ?? "") }
            .map { WornAsset(id: $0, name: names[$0] ?? "Asset \($0)", imageURL: images[$0]) }

        do {
            profile = try await client.profile()
        } catch {
            if profile == nil { errorText = error.localizedDescription }
        }

        if let value = try? await client.balance() { robux = Int(value) }

        loading = false
        loadedOnce = true
    }

    func remove(_ asset: WornAsset) async {
        guard busyID == nil else { return }
        busyID = asset.id
        defer { busyID = nil }
        do {
            try await client.remove(asset.id)
            worn.removeAll { $0.id == asset.id }
            OutfitFeed.shared.bump()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            say("Снял \(asset.name)")
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            say("Не получилось снять")
        }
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

struct NativeAvatarView: View {
    let base: URL
    var openWardrobe: (String) -> Void = { _ in }
    var openMarket: () -> Void = {}
    var openRobux: () -> Void = {}
    var openProfile: () -> Void = {}

    @StateObject private var store: AvatarStore
    @State private var selected: WornAsset?
    @State private var fullscreen = false

    private let bg = Color(red: 0.106, green: 0.114, blue: 0.125)
    private let card = Color(red: 0.141, green: 0.149, blue: 0.161)
    private let accent = Color(red: 0.0, green: 0.64, blue: 1.0)

    private let categoryTitles = ["Голова", "Лицо", "Спина", "Gear"]

    init(
        base: URL,
        openWardrobe: @escaping (String) -> Void = { _ in },
        openMarket: @escaping () -> Void = {},
        openRobux: @escaping () -> Void = {},
        openProfile: @escaping () -> Void = {}
    ) {
        self.base = base
        self.openWardrobe = openWardrobe
        self.openMarket = openMarket
        self.openRobux = openRobux
        self.openProfile = openProfile
        _store = StateObject(wrappedValue: AvatarStore(base: base))
    }

    var body: some View {
        ZStack {
            bg.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    hero
                    quickActions
                    categoryChips
                    wearingSection
                    Color.clear.frame(height: 8)
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
            }
            .refreshable {
                await store.load()
                OutfitFeed.shared.bump()
                await Avatar3DStore.shared.syncIfNeeded()
            }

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
                        .padding(.bottom, 14)
                }
                .transition(.opacity)
                .allowsHitTesting(false)
            }
        }
        .task { await store.load() }
        .sheet(item: $selected) { asset in
            WornDetailSheet(asset: asset, store: store)
                .preferredColorScheme(.dark)
        }
        .fullScreenCover(isPresented: $fullscreen) {
            AvatarFullscreenView(base: base, name: store.profile?.displayName ?? "Avatar")
                .preferredColorScheme(.dark)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                openProfile()
            } label: {
                ProfileAvatarButton(base: base, size: 32)
            }
            .buttonStyle(.plain)

            Text("Аватар")
                .font(.system(size: 28, weight: .heavy, design: .rounded))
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
        }
        .padding(.top, 4)
    }

    // MARK: Hero

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            Avatar3DView(base: base)
                .frame(height: 380)
                .clipped()

            LinearGradient(
                colors: [.clear, Color.black.opacity(0.78)],
                startPoint: .center,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 3) {
                Text(store.profile?.displayName ?? "…")
                    .font(.system(size: 22, weight: .heavy, design: .rounded))
                    .foregroundColor(.white)
                    .lineLimit(1)

                if let profile = store.profile {
                    HStack(spacing: 6) {
                        if profile.displayName != profile.name {
                            Text("@\(profile.name)")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.white.opacity(0.7))
                            Text("·")
                                .foregroundColor(.white.opacity(0.35))
                        }
                        Text("ID \(String(profile.id))")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.55))
                            .monospacedDigit()
                    }
                }
            }
            .padding(16)

            HStack {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    fullscreen = true
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 11, weight: .bold))
                        .padding(8)
                        .background(Color.black.opacity(0.45))
                        .foregroundColor(.white.opacity(0.9))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)

                Spacer()
                Text("Вращай пальцем")
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.black.opacity(0.45))
                    .foregroundColor(.white.opacity(0.8))
                    .clipShape(Capsule())
                    .padding(14)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(Color.white.opacity(0.06), lineWidth: 1)
        )
    }

    // MARK: Quick actions

    private var quickActions: some View {
        HStack(spacing: 8) {
            quickAction("Профиль", "person.text.rectangle.fill") { openProfile() }
            quickAction("Гардероб", "tshirt.fill") { openWardrobe("Все") }
            quickAction("Каталог", "bag.fill") { openMarket() }
            quickAction("Мой ID", "doc.on.doc.fill") { store.copyID() }
        }
    }

    private func quickAction(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(accent)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(card)
            .clipShape(RoundedRectangle(cornerRadius: 11))
        }
        .buttonStyle(.plain)
    }

    // MARK: Categories

    private var categoryChips: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Категории")
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundColor(.white.opacity(0.9))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(categoryTitles, id: \.self) { title in
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            openWardrobe(title)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: icon(for: title))
                                    .font(.system(size: 11, weight: .semibold))
                                Text(title)
                                    .font(.system(size: 13, weight: .semibold))
                            }
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .background(card)
                            .foregroundColor(.white.opacity(0.78))
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 1)
            }
        }
    }

    private func icon(for category: String) -> String {
        switch category {
        case "Голова": return "crown.fill"
        case "Лицо": return "face.smiling"
        case "Спина": return "figure.walk"
        case "Gear": return "wrench.and.screwdriver.fill"
        default: return "square.grid.2x2"
        }
    }

    // MARK: Wearing

    private var wearingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Сейчас надето")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundColor(.white.opacity(0.9))
                Text("\(store.worn.count)")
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

            if store.loading {
                LazyVGrid(columns: wearingColumns, spacing: 14) {
                    ForEach(0..<3, id: \.self) { _ in WornSkeleton(card: card) }
                }
            } else if store.worn.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "tshirt")
                        .font(.system(size: 26))
                        .foregroundColor(.white.opacity(0.25))
                    Text("Ничего не надето")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white.opacity(0.55))
                    Button {
                        openWardrobe("Все")
                    } label: {
                        Text("Открыть гардероб")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(accent)
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
                .background(card.opacity(0.5))
                .clipShape(RoundedRectangle(cornerRadius: 12))
            } else {
                LazyVGrid(columns: wearingColumns, spacing: 14) {
                    ForEach(store.worn) { asset in
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            selected = asset
                        } label: {
                            WornCell(asset: asset, busy: store.busyID == asset.id, card: card)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var wearingColumns: [GridItem] {
        [GridItem(.flexible(), spacing: 10),
         GridItem(.flexible(), spacing: 10),
         GridItem(.flexible(), spacing: 10)]
    }
}

// MARK: - Cells

private struct WornCell: View {
    let asset: WornAsset
    let busy: Bool
    let card: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(card)

                if let url = asset.imageURL {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFit().padding(6)
                        case .failure:
                            Image(systemName: "shippingbox")
                                .font(.system(size: 22))
                                .foregroundColor(.white.opacity(0.25))
                        default:
                            ProgressView().tint(.white.opacity(0.4))
                        }
                    }
                } else {
                    Image(systemName: "shippingbox")
                        .font(.system(size: 22))
                        .foregroundColor(.white.opacity(0.25))
                }

                if busy {
                    RoundedRectangle(cornerRadius: 12).fill(Color.black.opacity(0.45))
                    ProgressView().tint(.white)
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

private struct WornSkeleton: View {
    let card: Color
    @State private var pulse = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            RoundedRectangle(cornerRadius: 12)
                .fill(card)
                .aspectRatio(1, contentMode: .fit)
            RoundedRectangle(cornerRadius: 4).fill(card.opacity(0.7)).frame(height: 9)
        }
        .opacity(pulse ? 0.55 : 1.0)
        .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulse)
        .onAppear { pulse = true }
    }
}

// MARK: - Worn detail

private struct WornDetailSheet: View {
    let asset: WornAsset
    @ObservedObject var store: AvatarStore

    @Environment(\.dismiss) private var dismiss

    private let bg = Color(red: 0.106, green: 0.114, blue: 0.125)
    private let card = Color(red: 0.151, green: 0.160, blue: 0.172)

    var body: some View {
        ZStack {
            bg.ignoresSafeArea()

            VStack(spacing: 16) {
                Spacer(minLength: 30)

                ZStack {
                    RoundedRectangle(cornerRadius: 20).fill(card)
                    if let url = asset.imageURL {
                        AsyncImage(url: url) { phase in
                            switch phase {
                            case .success(let image):
                                image.resizable().scaledToFit().padding(20)
                            default:
                                ProgressView().tint(.white.opacity(0.4))
                            }
                        }
                    }
                }
                .frame(height: 280)
                .padding(.horizontal, 22)

                VStack(spacing: 5) {
                    Text(asset.name)
                        .font(.system(size: 20, weight: .heavy, design: .rounded))
                        .foregroundColor(.white)
                        .multilineTextAlignment(.center)
                    Text("Asset \(String(asset.id))")
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.45))
                        .monospacedDigit()
                }
                .padding(.horizontal, 22)

                Button {
                    Task {
                        await store.remove(asset)
                        if !store.worn.contains(where: { $0.id == asset.id }) { dismiss() }
                    }
                } label: {
                    HStack(spacing: 8) {
                        if store.busyID == asset.id {
                            ProgressView().tint(.white).scaleEffect(0.8)
                        }
                        Text("Снять")
                            .font(.system(size: 16, weight: .bold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color.white.opacity(0.12))
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .disabled(store.busyID == asset.id)
                .padding(.horizontal, 22)
                .padding(.top, 4)

                Spacer()
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .padding(9)
                    .background(Color.white.opacity(0.1))
                    .foregroundColor(.white)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(14)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - Full-screen 3D

/// The hero board is 380 pt tall; this hands the rig the whole screen so it can be
/// inspected up close (SCNView's own camera control: drag to orbit, pinch to zoom).
private struct AvatarFullscreenView: View {
    let base: URL
    let name: String

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color(red: 0.071, green: 0.078, blue: 0.086).ignoresSafeArea()

            Avatar3DView(base: base)
                .ignoresSafeArea(edges: .bottom)

            VStack {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name)
                            .font(.system(size: 20, weight: .heavy, design: .rounded))
                            .foregroundColor(.white)
                        Text("Крути и приближай пальцами")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.white.opacity(0.45))
                    }

                    Spacer()

                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .padding(10)
                            .background(Color.white.opacity(0.1))
                            .foregroundColor(.white)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 18)
                .padding(.top, 10)

                Spacer()
            }
        }
    }
}
