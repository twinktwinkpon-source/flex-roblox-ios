import SwiftUI

// MARK: - Entry

struct WardrobeEntry: Identifiable, Hashable {
    let id: Int
    let name: String
    let price: Int?
    let limited: Bool
    let slot: String
    let imageURL: URL?
    let owned: Bool
    let worn: Bool
}

// MARK: - Store

@MainActor
final class WardrobeStore: ObservableObject {
    @Published var ownedItems: [WardrobeEntry] = []
    @Published var shopItems: [WardrobeEntry] = []
    @Published var loading = true
    @Published var busyID: Int?
    @Published var toast: String?
    @Published var errorText: String?

    private let client: RobloxClient
    private var toastTask: Task<Void, Never>?

    nonisolated init(base: URL) {
        client = RobloxClient(base: base)
    }

    func load() async {
        if ownedItems.isEmpty && shopItems.isEmpty { loading = true }
        errorText = nil
        do {
            async let catalogTask = client.catalog()
            async let inventoryTask = client.inventory()
            async let wornTask = client.worn()

            let catalog = try await catalogTask
            let inventory = try await inventoryTask
            let worn = try await wornTask

            let ownedIDs = Set(inventory.map { $0.assetId })
            var allIDs = Set(catalog.map { $0.id })
            allIDs.formUnion(ownedIDs)
            let thumbs = (try? await client.thumbs(for: Array(allIDs))) ?? [:]

            func image(for id: Int, catalogImage: String?) -> URL? {
                if let s = catalogImage, !s.isEmpty, let u = URL(string: s) { return u }
                return thumbs[id]
            }

            let byID = Dictionary(uniqueKeysWithValues: catalog.map { ($0.id, $0) })

            var owned: [WardrobeEntry] = []
            for item in inventory {
                let c = byID[item.assetId]
                owned.append(WardrobeEntry(
                    id: item.assetId,
                    name: c?.name ?? item.name,
                    price: c?.price ?? item.recentAveragePrice,
                    limited: c?.limited ?? false,
                    slot: c?.slot ?? "",
                    imageURL: image(for: item.assetId, catalogImage: c?.image),
                    owned: true,
                    worn: worn.contains(item.assetId)
                ))
            }
            owned.sort { a, b in
                if a.worn != b.worn { return a.worn }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }

            let shop = catalog
                .filter { !ownedIDs.contains($0.id) }
                .map { c in
                    WardrobeEntry(
                        id: c.id,
                        name: c.name,
                        price: c.price,
                        limited: c.limited,
                        slot: c.slot,
                        imageURL: image(for: c.id, catalogImage: c.image),
                        owned: false,
                        worn: false
                    )
                }

            ownedItems = owned
            shopItems = shop
        } catch {
            errorText = error.localizedDescription
        }
        loading = false
    }

    func toggle(_ entry: WardrobeEntry) async {
        guard busyID == nil else { return }
        busyID = entry.id
        defer { busyID = nil }
        do {
            if entry.worn {
                try await client.remove(entry.id)
                OutfitFeed.shared.bump()
                say("Снял \(entry.name)")
            } else if entry.owned {
                try await client.wear(entry.id)
                OutfitFeed.shared.bump()
                say("Надел \(entry.name)")
            } else {
                if let price = entry.price, price > 0 {
                    try await client.buy(entry.id, price: price)
                }
                try await client.wear(entry.id)
                OutfitFeed.shared.bump()
                say("Купил и надел \(entry.name)")
            }
            await load()
        } catch {
            if entry.owned || entry.worn {
                say("Не получилось: \(error.localizedDescription)")
            } else {
                say("Зеркало не выдало предмет — надень то, что уже в инвентаре")
            }
        }
    }

    private func say(_ text: String) {
        toastTask?.cancel()
        toast = text
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if !Task.isCancelled { self?.toast = nil }
        }
    }
}

// MARK: - View

struct WardrobeView: View {
    let base: URL
    @StateObject private var store: WardrobeStore
    @Binding var filter: String

    private let accent = Color(red: 0.0, green: 0.64, blue: 1.0)
    private let cardBG = Color(white: 0.12)
    private let screenBG = Color(white: 0.08)

    private struct Category: Identifiable {
        let id: String
        let title: String
        let slots: Set<String>
        init(_ title: String, _ slots: Set<String> = []) {
            self.title = title
            self.slots = slots
            self.id = title
        }
    }

    private let categories: [Category] = [
        Category("Все"),
        Category("Голова", ["hat"]),
        Category("Лицо", ["face"]),
        Category("Спина", ["back"]),
        Category("Gear", ["gear"])
    ]

    init(base: URL, filter: Binding<String> = .constant("Все")) {
        self.base = base
        _filter = filter
        _store = StateObject(wrappedValue: WardrobeStore(base: base))
    }

    var body: some View {
        NavigationView {
            ZStack {
                screenBG.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        header
                        avatarPreview
                        chips

                        if store.loading {
                            ProgressView().tint(.white).frame(maxWidth: .infinity).padding(.top, 60)
                        } else if let err = store.errorText {
                            VStack(spacing: 12) {
                                Image(systemName: "wifi.exclamationmark").font(.system(size: 34)).foregroundColor(.white.opacity(0.35))
                                Text(err).font(.footnote).foregroundColor(.secondary).multilineTextAlignment(.center)
                                Button("Повторить") { Task { await store.load() } }
                                    .font(.headline).foregroundColor(accent)
                            }
                            .frame(maxWidth: .infinity).padding(.top, 50)
                        } else {
                            if !filtered(store.ownedItems).isEmpty {
                                section("Инвентарь · надевается", items: filtered(store.ownedItems))
                            }
                            if !filtered(store.shopItems).isEmpty {
                                section("Магазин", items: filtered(store.shopItems))
                            }
                            if filtered(store.ownedItems).isEmpty && filtered(store.shopItems).isEmpty {
                                Text("В этой категории пусто").font(.footnote).foregroundColor(.secondary).padding(.top, 30)
                            }
                        }

                        Spacer(minLength: 30)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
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
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 16).padding(.vertical, 10)
                            .background(Color(white: 0.2))
                            .foregroundColor(.white)
                            .clipShape(Capsule())
                            .padding(.bottom, 12)
                    }
                    .transition(.opacity)
                }
            }
            .navigationBarHidden(true)
            .task { await store.load() }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Гардероб")
                .font(.system(size: 32, weight: .heavy, design: .rounded))
                .foregroundColor(.white)
            Text(wornSummary)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.secondary)
        }
        .padding(.top, 6)
    }

    private var avatarPreview: some View {
        ZStack(alignment: .bottomTrailing) {
            Avatar3DView(base: base)
                .frame(height: 300)
                .clipShape(RoundedRectangle(cornerRadius: 18))

            Text("Вращай пальцем")
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(Color.black.opacity(0.45))
                .foregroundColor(.white.opacity(0.8))
                .clipShape(Capsule())
                .padding(10)
        }
    }

    private var wornSummary: String {
        let worn = store.ownedItems.filter { $0.worn }
        if worn.isEmpty { return "Ничего не надето" }
        return "Надето: " + worn.map { $0.name }.joined(separator: ", ")
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(categories) { category in
                    Button {
                        filter = category.title
                    } label: {
                        Text(category.title)
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(filter == category.title ? accent : cardBG)
                            .foregroundColor(filter == category.title ? .white : .white.opacity(0.75))
                            .clipShape(Capsule())
                    }
                }
            }
        }
    }

    private func filtered(_ items: [WardrobeEntry]) -> [WardrobeEntry] {
        guard let match = categories.first(where: { $0.title == filter }), !match.slots.isEmpty else { return items }
        return items.filter { match.slots.contains($0.slot) }
    }

    private func section(_ title: String, items: [WardrobeEntry]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundColor(.white.opacity(0.9))

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10),
                                GridItem(.flexible(), spacing: 10),
                                GridItem(.flexible(), spacing: 10)], spacing: 14) {
                ForEach(items) { item in
                    Button {
                        Task { await store.toggle(item) }
                    } label: {
                        WardrobeCell(entry: item, busy: store.busyID == item.id, accent: accent, card: cardBG)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Cell

struct WardrobeCell: View {
    let entry: WardrobeEntry
    let busy: Bool
    let accent: Color
    let card: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(card)

                if let url = entry.imageURL {
                    AsyncImage(url: url) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFit().padding(8)
                        case .failure:
                            Image(systemName: "shippingbox")
                                .font(.system(size: 24))
                                .foregroundColor(.white.opacity(0.25))
                        default:
                            ProgressView().tint(.white.opacity(0.4))
                        }
                    }
                } else {
                    Image(systemName: "shippingbox").font(.system(size: 24)).foregroundColor(.white.opacity(0.25))
                }

                if busy {
                    RoundedRectangle(cornerRadius: 14).fill(Color.black.opacity(0.45))
                    ProgressView().tint(.white)
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(entry.worn ? accent : Color.white.opacity(0.06), lineWidth: entry.worn ? 2 : 1)
            )
            .overlay(alignment: .topTrailing) {
                if entry.worn {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 17))
                        .foregroundColor(accent)
                        .padding(6)
                }
            }
            .overlay(alignment: .topLeading) {
                if entry.limited {
                    Text("LIMITED")
                        .font(.system(size: 8, weight: .heavy))
                        .padding(.horizontal, 5).padding(.vertical, 3)
                        .background(Color(red: 0.98, green: 0.55, blue: 0.1))
                        .foregroundColor(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                        .padding(6)
                }
            }

            Text(entry.name)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(height: 28, alignment: .topLeading)

            if let price = entry.price, price > 0 {
                HStack(spacing: 3) {
                    Image(systemName: "dollarsign.circle.fill")
                        .font(.system(size: 10))
                        .foregroundColor(Color(red: 0.0, green: 0.78, blue: 0.42))
                    Text(WardrobeCell.priceText(price))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white.opacity(0.85))
                }
            } else {
                Text("В инвентаре")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white.opacity(0.5))
            }
        }
    }

    static func priceText(_ value: Int) -> String {
        if value >= 1_000_000 {
            let m = Double(value) / 1_000_000.0
            return String(format: m >= 10 ? "%.0fM" : "%.1fM", m)
        }
        if value >= 10_000 {
            return String(format: "%.0fK", Double(value) / 1000.0)
        }
        let f = NumberFormatter()
        f.numberStyle = .decimal
        return f.string(from: NSNumber(value: value)) ?? "\(value)"
    }
}
