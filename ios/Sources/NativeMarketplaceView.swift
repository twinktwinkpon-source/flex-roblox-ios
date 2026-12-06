import SwiftUI
import UIKit
import Foundation

// MARK: - Asset taxonomy

/// Roblox asset types (`assetType` in the catalog payload) folded into what the
/// storefront needs: a human label, a group for the tile tag, wearability.
enum AssetKind {
    static func label(_ type: Int) -> String {
        switch type {
        case 2, 64: return "Футболка"
        case 8: return "Шляпа"
        case 11, 65: return "Рубашка"
        case 12, 66: return "Штаны"
        case 17: return "Голова"
        case 18: return "Лицо"
        case 19: return "Gear"
        case 24, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 78: return "Анимация"
        case 41: return "Волосы"
        case 42: return "На лицо"
        case 43: return "На шею"
        case 44: return "На плечо"
        case 45: return "На грудь"
        case 46: return "На спину"
        case 47: return "На пояс"
        case 61: return "Эмоция"
        case 67: return "Куртка"
        case 68: return "Свитер"
        case 69: return "Шорты"
        case 70, 71: return "Обувь"
        case 72: return "Платье"
        case 76: return "Брови"
        case 77: return "Ресницы"
        default: return "Предмет"
        }
    }

    /// Short bucket name for the corner tag on a tile.
    static func group(_ type: Int) -> String {
        switch type {
        case 8, 41, 42, 43, 44, 45, 46, 47, 76, 77: return "АКСЕССУАР"
        case 2, 11, 12, 64, 65, 66, 67, 68, 69, 70, 71, 72: return "ОДЕЖДА"
        case 61, 78: return "ЭМОЦИЯ"
        case 24, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60: return "АНИМАЦИЯ"
        case 19: return "GEAR"
        default: return "ПРЕДМЕТ"
        }
    }

    /// Animations and body parts cannot be worn through `/rbxavatar/.../wear`.
    static func isWearable(_ type: Int) -> Bool {
        switch type {
        case 24, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 78, 17, 18: return false
        default: return true
        }
    }

    /// Catalog-slot name used by the wardrobe filter.
    static func slot(_ type: Int) -> String {
        switch type {
        case 8, 41: return "hat"
        case 42, 76, 77: return "face"
        case 43, 45: return "front"
        case 44: return "shoulder"
        case 46, 47: return "back"
        case 19: return "gear"
        default: return "body"
        }
    }
}

// MARK: - Model

/// A tile of the live marketplace. Everything here comes from
/// `/rbxcatalog/v1/search/items/details`; `imageURL` is filled a moment later by
/// `/rbxthumb/v1/assets` because the search payload carries no artwork.
struct StoreItem: Identifiable, Hashable {
    let id: Int
    let name: String
    let assetType: Int
    let price: Int
    let resale: Int
    let favorites: Int
    let creator: String
    let blurb: String
    let limited: Bool
    let quantity: Int
    var imageURL: URL?

    var kind: String { AssetKind.label(assetType) }
    var group: String { AssetKind.group(assetType) }
    var wearable: Bool { AssetKind.isWearable(assetType) }

    /// Collectibles often report `price: 0` and put the real number in the resale field.
    var buyPrice: Int { price > 0 ? price : resale }
    var isResaleOnly: Bool { price == 0 && resale > 0 }
    var priceLabel: String {
        if price > 0 { return Fmt.robux(price) }
        if resale > 0 { return Fmt.robux(resale) }
        return "Бесплатно"
    }

    init(_ s: SearchItem) {
        id = s.id
        name = s.name
        assetType = s.assetType ?? 8
        price = s.price
        resale = s.resale
        favorites = s.favorites
        creator = s.creator
        blurb = s.blurb
        limited = s.isLimited
        quantity = s.quantity
        imageURL = nil
    }

    /// The mirror's own 14-item list, used only when the live catalog refuses.
    init(_ c: CatalogItem) {
        id = c.id
        name = c.name
        assetType = StoreItem.type(fromTypeName: c.type.isEmpty ? c.slot : c.type)
        price = c.price
        resale = 0
        favorites = 0
        creator = c.creator
        blurb = c.details
        limited = c.limited
        quantity = 0
        imageURL = c.image.isEmpty ? nil : URL(string: c.image)
    }

    private static func type(fromTypeName name: String) -> Int {
        switch name.lowercased() {
        case "hat": return 8
        case "hair": return 41
        case "back": return 46
        case "shoulder": return 44
        case "faceaccessory", "face": return 42
        case "gear": return 19
        default: return 8
        }
    }
}

// MARK: - Facets / sorting

enum MarketFacet: String, CaseIterable, Identifiable {
    case featured, accessories, clothing, animations, gear

    var id: String { rawValue }

    var title: String {
        switch self {
        case .featured: return "Все"
        case .accessories: return "Аксессуары"
        case .clothing: return "Одежда"
        case .animations: return "Эмоции"
        case .gear: return "Gear"
        }
    }

    func apply(to query: inout CatalogQuery) {
        switch self {
        case .featured:
            query.category = nil
            query.subcategory = nil
        case .accessories:
            query.category = 11
            query.subcategory = nil
        case .clothing:
            query.category = 3
            query.subcategory = nil
        case .animations:
            query.category = 12
            query.subcategory = nil
        case .gear:
            query.category = 11
            query.subcategory = 5
        }
    }
}

enum MarketSort: String, CaseIterable, Identifiable {
    case popular, relevance, newest, cheap, expensive

    var id: String { rawValue }

    var title: String {
        switch self {
        case .popular: return "Популярные"
        case .relevance: return "По релевантности"
        case .newest: return "Новинки"
        case .cheap: return "Сначала дешёвые"
        case .expensive: return "Сначала дорогие"
        }
    }

    /// Roblox SortType: 0 relevance, 1 favourites, 2 sales, 3 updated, 4 price asc, 5 price desc.
    var sortType: Int {
        switch self {
        case .relevance: return 0
        case .popular: return 1
        case .newest: return 3
        case .cheap: return 4
        case .expensive: return 5
        }
    }
}

// MARK: - Store

@MainActor
final class MarketStore: ObservableObject {
    @Published private(set) var items: [StoreItem] = []
    @Published private(set) var owned: Set<Int> = []
    @Published private(set) var worn: Set<Int> = []
    /// Assets this session bought. The mirror answers `purchased:true` but never hands the
    /// asset to the inventory, so the UI has to remember the receipt itself.
    @Published private(set) var purchased: Set<Int> = []
    @Published private(set) var robux: Int?
    @Published private(set) var loading = true
    @Published private(set) var loadingMore = false
    @Published private(set) var hasMore = false
    @Published private(set) var errorText: String?
    @Published private(set) var usingFallback = false
    @Published private(set) var busyID: Int?
    @Published private(set) var toast: String?

    private let client: RobloxClient
    private var cursor: String?
    /// Monotonic token: a slower page that lands after a newer query is dropped.
    private var generation = 0
    private var query = CatalogQuery(category: 11, sortType: 1)
    private var bootstrapped = false
    private var toastTask: Task<Void, Never>?

    nonisolated init(base: URL) {
        client = RobloxClient(base: base)
    }

    // MARK: Lifecycle

    /// Inventory, worn set and balance — independent of whatever the grid is showing.
    func bootstrap() async {
        guard !bootstrapped else { return }
        bootstrapped = true

        if let inventory = try? await client.inventory() {
            owned = Set(inventory.map { $0.assetId })
        }
        if let ids = try? await client.worn() {
            worn = ids
        }
        if let value = try? await client.balance() {
            robux = Int(value)
        }
    }

    func reload(facet: MarketFacet, sort: MarketSort, limited: Bool, keyword: String) async {
        var q = CatalogQuery()
        facet.apply(to: &q)
        q.sortType = sort.sortType
        q.salesTypeFilter = limited ? 2 : nil
        q.keyword = keyword
        query = q

        generation &+= 1
        let mine = generation
        loading = true
        errorText = nil
        usingFallback = false
        cursor = nil
        hasMore = false

        do {
            let page = try await client.search(q)
            guard mine == generation else { return }
            let fresh = Self.clean(page.data)
            items = fresh
            cursor = page.nextPageCursor
            hasMore = page.nextPageCursor != nil
            loading = false
            await attachImages(fresh.map { $0.id }, generation: mine)
        } catch {
            guard mine == generation else { return }
            loading = false
            // A failed *search* has no sensible fallback; the featured grid does.
            if q.keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               q.category == nil, q.salesTypeFilter == nil,
               let legacy = try? await client.catalog(),
               !legacy.isEmpty,
               mine == generation {
                items = legacy.map { StoreItem($0) }
                usingFallback = true
                await attachImages(items.map { $0.id }, generation: mine)
            } else {
                errorText = error.localizedDescription
            }
        }
    }

    func loadMore() async {
        guard let cursor, hasMore, !loadingMore, !loading else { return }
        loadingMore = true
        let mine = generation
        var q = query
        q.cursor = cursor
        defer { loadingMore = false }

        do {
            let page = try await client.search(q)
            guard mine == generation else { return }
            self.cursor = page.nextPageCursor
            hasMore = page.nextPageCursor != nil
            let known = Set(items.map { $0.id })
            let fresh = Self.clean(page.data).filter { !known.contains($0.id) }
            guard !fresh.isEmpty else { return }
            items.append(contentsOf: fresh)
            await attachImages(fresh.map { $0.id }, generation: mine)
        } catch {
            guard mine == generation else { return }
            hasMore = false
        }
    }

    private static func clean(_ raw: [SearchItem]) -> [StoreItem] {
        var seen = Set<Int>()
        var out: [StoreItem] = []
        for item in raw where item.itemType == "Asset" && item.assetType != nil {
            let mapped = StoreItem(item)
            if seen.insert(mapped.id).inserted { out.append(mapped) }
        }
        return out
    }

    /// `/rbxthumb/v1/assets` is the only source of artwork; it takes up to 80 ids per call.
    private func attachImages(_ ids: [Int], generation mine: Int) async {
        guard !ids.isEmpty else { return }
        guard let map = try? await client.thumbs(for: ids), mine == generation else { return }
        guard !map.isEmpty else { return }
        items = items.map { item in
            guard item.imageURL == nil, let url = map[item.id] else { return item }
            var copy = item
            copy.imageURL = url
            return copy
        }
    }

    // MARK: Actions

    func buy(_ item: StoreItem) async -> Bool {
        guard busyID == nil else { return false }
        busyID = item.id
        defer { busyID = nil }
        do {
            try await client.buy(item.id, price: item.buyPrice)
            purchased.insert(item.id)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            say("Куплено · \(item.name)")
            return true
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            say("Не прошло: \(error.localizedDescription)")
            return false
        }
    }

    func wear(_ item: StoreItem) async {
        guard busyID == nil else { return }
        busyID = item.id
        defer { busyID = nil }
        do {
            try await client.wear(item.id)
            worn.insert(item.id)
            OutfitFeed.shared.bump()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            say("Надел \(item.name)")
            if let fresh = try? await client.worn() { worn = fresh }
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            say("Этот предмет нельзя надеть")
        }
    }

    func remove(_ item: StoreItem) async {
        guard busyID == nil else { return }
        busyID = item.id
        defer { busyID = nil }
        do {
            try await client.remove(item.id)
            worn.remove(item.id)
            OutfitFeed.shared.bump()
            say("Снял \(item.name)")
            if let fresh = try? await client.worn() { worn = fresh }
        } catch {
            say("Не получилось снять")
        }
    }

    func isOwned(_ item: StoreItem) -> Bool {
        owned.contains(item.id)
    }

    private func say(_ text: String) {
        toastTask?.cancel()
        toast = text
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if !Task.isCancelled { self?.toast = nil }
        }
    }
}

// MARK: - Screen

struct NativeMarketplaceView: View {
    let base: URL
    var openRobux: () -> Void = {}

    @StateObject private var store: MarketStore
    @State private var query = ""
    @State private var facet: MarketFacet = .accessories
    @State private var sort: MarketSort = .popular
    @State private var onlyLimited = false
    @State private var selected: StoreItem?

    private let bg = Color(red: 0.106, green: 0.114, blue: 0.125)
    private let card = Color(red: 0.141, green: 0.149, blue: 0.161)
    private let accent = Color(red: 0.0, green: 0.64, blue: 1.0)

    init(base: URL, openRobux: @escaping () -> Void = {}) {
        self.base = base
        self.openRobux = openRobux
        _store = StateObject(wrappedValue: MarketStore(base: base))
    }

    /// Changing any of these re-runs the fetch task below; SwiftUI cancels the
    /// previous run, which is exactly the debounce typed search needs.
    private var queryKey: String {
        "\(facet.rawValue)|\(sort.rawValue)|\(onlyLimited)|\(query)"
    }

    var body: some View {
        ZStack {
            bg.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    searchField
                    categoryChips
                    toolbarRow
                    fallbackBanner
                    content
                    Color.clear.frame(height: 8)
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
            }
            .refreshable {
                await store.reload(facet: facet, sort: sort, limited: onlyLimited, keyword: query)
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
        .task { await store.bootstrap() }
        .task(id: queryKey) {
            if !query.isEmpty {
                try? await Task.sleep(nanoseconds: 320_000_000)
            }
            if Task.isCancelled { return }
            await store.reload(facet: facet, sort: sort, limited: onlyLimited, keyword: query)
        }
        .sheet(item: $selected) { item in
            MarketDetailSheet(item: item, store: store)
                .preferredColorScheme(.dark)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Каталог")
                    .font(.system(size: 28, weight: .heavy, design: .rounded))
                    .foregroundColor(.white)
                Text("Каталог Roblox · живые цены")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.45))
            }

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

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.white.opacity(0.4))

            TextField("Поиск по каталогу Roblox", text: $query)
                .font(.system(size: 15))
                .foregroundColor(.white)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .submitLabel(.search)

            if !query.isEmpty {
                Button { query = "" } label: {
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

    private var categoryChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(MarketFacet.allCases) { option in
                    Button {
                        tap()
                        facet = option
                    } label: {
                        Text(option.title)
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 7)
                            .background(facet == option ? Color.white.opacity(0.92) : card)
                            .foregroundColor(facet == option ? Color(white: 0.09) : Color.white.opacity(0.78))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 1)
        }
    }

    private var toolbarRow: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(MarketSort.allCases) { mode in
                    Button {
                        sort = mode
                    } label: {
                        if mode == sort {
                            Label(mode.title, systemImage: "checkmark")
                        } else {
                            Text(mode.title)
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 10, weight: .bold))
                    Text(sort.title)
                        .font(.system(size: 12, weight: .semibold))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .opacity(0.6)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(card)
                .foregroundColor(.white.opacity(0.85))
                .clipShape(Capsule())
            }

            Button {
                tap()
                onlyLimited.toggle()
            } label: {
                Text("LIMITED")
                    .font(.system(size: 10, weight: .heavy))
                    .kerning(0.5)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(onlyLimited ? Color(red: 0.98, green: 0.55, blue: 0.1) : card)
                    .foregroundColor(onlyLimited ? .white : Color.white.opacity(0.65))
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)

            Spacer()

            Text(store.items.isEmpty ? "" : "\(store.items.count)\(store.hasMore ? "+" : "")")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white.opacity(0.4))
                .monospacedDigit()
        }
    }

    @ViewBuilder
    private var fallbackBanner: some View {
        if store.usingFallback {
            Text("Каталог недоступен — показываю резервный список зеркала (14 предметов)")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(Color(red: 1.0, green: 0.78, blue: 0.35))
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(red: 0.22, green: 0.18, blue: 0.10))
                .clipShape(RoundedRectangle(cornerRadius: 9))
        }
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if store.loading && store.items.isEmpty {
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(0..<6, id: \.self) { _ in MarketSkeleton(card: card) }
            }
        } else if let error = store.errorText, store.items.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 32))
                    .foregroundColor(.white.opacity(0.3))
                Text(error)
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.55))
                    .multilineTextAlignment(.center)
                Button("Повторить") {
                    Task {
                        await store.reload(facet: facet, sort: sort, limited: onlyLimited, keyword: query)
                    }
                }
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(accent)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 50)
        } else if store.items.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 30))
                    .foregroundColor(.white.opacity(0.25))
                Text("Ничего не нашлось")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white.opacity(0.55))
                Text("Попробуй другой запрос или категорию")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.35))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 44)
        } else {
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(store.items) { item in
                    Button {
                        tap()
                        selected = item
                    } label: {
                        MarketTile(
                            item: item,
                            owned: store.isOwned(item),
                            worn: store.worn.contains(item.id),
                            bought: store.purchased.contains(item.id),
                            card: card
                        )
                    }
                    .buttonStyle(.plain)
                    .onAppear {
                        guard item.id == store.items.last?.id else { return }
                        Task { await store.loadMore() }
                    }
                }
            }

            footer
        }
    }

    @ViewBuilder
    private var footer: some View {
        if store.loadingMore {
            HStack {
                Spacer()
                ProgressView().tint(.white.opacity(0.4))
                Spacer()
            }
            .padding(.vertical, 14)
        } else if !store.hasMore {
            Text("Конец выдачи")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.white.opacity(0.3))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
        }
    }

    private var columns: [GridItem] {
        [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
    }

    private func tap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}

// MARK: - Tile

private struct MarketTile: View {
    let item: StoreItem
    let owned: Bool
    let worn: Bool
    let bought: Bool
    let card: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ItemImage(url: item.imageURL, name: item.name, radius: 12)
                .aspectRatio(1, contentMode: .fit)
                .overlay(alignment: .topLeading) {
                    if item.limited {
                        TagPill(text: "LIMITED", color: Color(red: 0.98, green: 0.55, blue: 0.1))
                            .padding(7)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if worn {
                        TagPill(text: "НАДЕТО", color: Color(red: 0.0, green: 0.55, blue: 0.95))
                            .padding(7)
                    } else if owned {
                        TagPill(text: "В ИНВЕНТАРЕ", color: Color(white: 0.28))
                            .padding(7)
                    } else if bought {
                        TagPill(text: "КУПЛЕНО", color: Color(red: 0.02, green: 0.55, blue: 0.30))
                            .padding(7)
                    }
                }

            Text(item.name)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(height: 32, alignment: .topLeading)

            HStack(spacing: 3) {
                Image(systemName: "dollarsign.circle.fill")
                    .font(.system(size: 10))
                    .foregroundColor(Color(red: 0.0, green: 0.76, blue: 0.46))
                Text(item.priceLabel)
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundColor(.white.opacity(0.88))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)

                if item.isResaleOnly {
                    Text("перепродажа")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundColor(.white.opacity(0.35))
                }
                Spacer(minLength: 0)
            }
        }
    }
}

private struct TagPill: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 8, weight: .heavy))
            .kerning(0.3)
            .padding(.horizontal, 5)
            .padding(.vertical, 3)
            .background(color)
            .foregroundColor(.white)
            .clipShape(RoundedRectangle(cornerRadius: 5))
    }
}

// MARK: - Image

private struct ItemImage: View {
    let url: URL?
    let name: String
    let radius: CGFloat

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: radius)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.18, green: 0.20, blue: 0.23),
                                 Color(red: 0.11, green: 0.12, blue: 0.14)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            Text(initials)
                .font(.system(size: 24, weight: .heavy, design: .rounded))
                .foregroundColor(.white.opacity(0.16))

            if let url = url {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable()
                            .scaledToFit()
                            .padding(6)
                    case .failure:
                        EmptyView()
                    default:
                        ProgressView().tint(.white.opacity(0.35))
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: radius))
        .overlay(
            RoundedRectangle(cornerRadius: radius)
                .stroke(Color.white.opacity(0.06), lineWidth: 1)
        )
    }

    private var initials: String {
        let letters = name.split(separator: " ").prefix(2).compactMap { $0.first }
        return String(letters).uppercased()
    }
}

private struct MarketSkeleton: View {
    let card: Color
    @State private var pulse = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RoundedRectangle(cornerRadius: 12)
                .fill(card)
                .aspectRatio(1, contentMode: .fit)
            RoundedRectangle(cornerRadius: 4).fill(card).frame(height: 12)
            RoundedRectangle(cornerRadius: 4).fill(card.opacity(0.7)).frame(width: 64, height: 9)
        }
        .opacity(pulse ? 0.55 : 1.0)
        .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: pulse)
        .onAppear { pulse = true }
    }
}

// MARK: - Detail

private struct MarketDetailSheet: View {
    let item: StoreItem
    @ObservedObject var store: MarketStore

    @Environment(\.dismiss) private var dismiss
    @State private var confirmBuy = false
    @State private var receipt = false

    private let bg = Color(red: 0.106, green: 0.114, blue: 0.125)
    private let card = Color(red: 0.151, green: 0.160, blue: 0.172)
    private let accent = Color(red: 0.0, green: 0.64, blue: 1.0)
    private let buyGreen = Color(red: 0.02, green: 0.68, blue: 0.33)

    private var owned: Bool { store.isOwned(item) }
    private var worn: Bool { store.worn.contains(item.id) }
    private var bought: Bool { store.purchased.contains(item.id) }
    private var busy: Bool { store.busyID == item.id }

    var body: some View {
        ZStack {
            bg.ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    hero
                    VStack(alignment: .leading, spacing: 16) {
                        titleBlock
                        if !item.blurb.isEmpty { descriptionBlock }
                        facts
                        buyRow
                        Color.clear.frame(height: 18)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 16)
                }
            }

            if receipt {
                receiptOverlay
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .padding(9)
                    .background(Color.black.opacity(0.5))
                    .foregroundColor(.white)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(14)
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .confirmationDialog(
            "Купить «\(item.name)» за \(item.priceLabel) R$?",
            isPresented: $confirmBuy,
            titleVisibility: .visible
        ) {
            Button("Купить") {
                Task {
                    if await store.buy(item) { receipt = true }
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Зеркало подтвердит транзакцию, но предмет не появится в инвентаре Roblox.")
        }
    }

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            ItemImage(url: item.imageURL, name: item.name, radius: 0)
                .aspectRatio(1, contentMode: .fit)

            LinearGradient(
                colors: [.clear, bg],
                startPoint: .center,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            HStack(spacing: 6) {
                if item.limited {
                    TagPill(text: "LIMITED", color: Color(red: 0.98, green: 0.55, blue: 0.1))
                }
                TagPill(text: item.group, color: Color(white: 0.24))
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(item.name)
                .font(.system(size: 22, weight: .heavy, design: .rounded))
                .foregroundColor(.white)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                Text("от \(item.creator)")
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.6))
                Text("·")
                    .foregroundColor(.white.opacity(0.3))
                Text(item.kind)
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.6))
            }
        }
    }

    private var descriptionBlock: some View {
        Text(item.blurb)
            .font(.system(size: 13))
            .foregroundColor(.white.opacity(0.72))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var facts: some View {
        HStack(spacing: 10) {
            fact("Цена", "\(item.priceLabel) R$")
            fact("В избранном", Fmt.compact(item.favorites))
            if item.quantity > 0 {
                fact("Тираж", Fmt.compact(item.quantity))
                fact("Статус", owned ? (worn ? "Надето" : "В инвентаре") : "Продаётся")
            } else {
                fact("Тип", item.kind)
                fact("Статус", owned ? (worn ? "Надето" : "В инвентаре") : "Продаётся")
            }
        }
    }

    private func fact(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundColor(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            Text(title)
                .font(.system(size: 10))
                .foregroundColor(.white.opacity(0.45))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 9)
        .padding(.horizontal, 10)
        .background(card)
        .clipShape(RoundedRectangle(cornerRadius: 9))
    }

    @ViewBuilder
    private var buyRow: some View {
        if worn {
            actionButton(
                title: "Снять",
                background: Color.white.opacity(0.12),
                fg: .white
            ) {
                Task { await store.remove(item) }
            }
        } else if owned {
            if item.wearable {
                actionButton(title: "Надеть", background: accent, fg: .white) {
                    Task { await store.wear(item) }
                }
            } else {
                actionButton(title: "В инвентаре", background: card, fg: Color.white.opacity(0.55), enabled: false) {}
            }
        } else if bought {
            VStack(spacing: 6) {
                actionButton(title: "Куплено", background: card, fg: Color.white.opacity(0.55), enabled: false) {}
                Text("Зеркало не перекладывает предмет в инвентарь автоматически")
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.35))
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        } else if item.buyPrice <= 0 {
            actionButton(title: "Не продаётся", background: card, fg: Color.white.opacity(0.45), enabled: false) {}
        } else {
            actionButton(title: "Купить · \(Fmt.robux(item.buyPrice)) R$", background: buyGreen, fg: .white) {
                confirmBuy = true
            }
        }
    }

    private func actionButton(
        title: String,
        background: Color,
        fg: Color,
        enabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if busy && enabled {
                    ProgressView().tint(fg).scaleEffect(0.8)
                }
                Text(title)
                    .font(.system(size: 16, weight: .bold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(background)
            .foregroundColor(fg)
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .disabled(!enabled || busy)
    }

    private var receiptOverlay: some View {
        ZStack {
            Color.black.opacity(0.65).ignoresSafeArea()

            VStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(buyGreen)
                        .frame(width: 54, height: 54)
                    Image(systemName: "checkmark")
                        .font(.system(size: 24, weight: .heavy))
                        .foregroundColor(.white)
                }

                Text("Покупка совершена")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundColor(.white)

                VStack(spacing: 3) {
                    Text(item.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white.opacity(0.85))
                        .multilineTextAlignment(.center)
                    Text("\(Fmt.robux(item.buyPrice)) R$")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundColor(Color(red: 0.0, green: 0.76, blue: 0.46))
                        .monospacedDigit()
                    Text("Предмет не появится в инвентаре Roblox")
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(0.4))
                        .padding(.top, 2)
                }

                Button {
                    receipt = false
                    dismiss()
                } label: {
                    Text("Готово")
                        .font(.system(size: 15, weight: .bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.white.opacity(0.12))
                        .foregroundColor(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
            .padding(22)
            .frame(maxWidth: 280)
            .background(Color(red: 0.14, green: 0.15, blue: 0.16))
            .clipShape(RoundedRectangle(cornerRadius: 18))
        }
        .transition(.opacity)
    }
}
