import SwiftUI
import UIKit
import Foundation

// MARK: - Model

/// One row of `/larp-api/catalog`, flattened into what a storefront needs.
struct MarketItem: Identifiable, Hashable {
    let id: Int
    let name: String
    let type: String
    let slot: String
    let price: Int
    let listPrice: Int
    let limited: Bool
    let creator: String
    let blurb: String
    let imageURL: URL?

    init(_ c: CatalogItem) {
        id = c.id
        name = c.name
        type = c.type.isEmpty ? c.slot.capitalized : c.type
        slot = c.slot
        price = c.price
        listPrice = c.listPrice
        limited = c.limited
        creator = c.creator
        blurb = c.details
        imageURL = c.image.isEmpty ? nil : URL(string: c.image)
    }

    var categoryID: String {
        switch type {
        case "Hat": return "hat"
        case "Hair": return "hair"
        case "Back", "Shoulder": return "back"
        case "FaceAccessory": return "face"
        case "Gear": return "gear"
        default: return slot
        }
    }

    var categoryTitle: String {
        switch categoryID {
        case "hat": return "Шляпа"
        case "hair": return "Волосы"
        case "back": return "Спина"
        case "face": return "Лицо"
        case "gear": return "Gear"
        default: return type
        }
    }

    /// Price with the original one struck through when the mirror reports a sale.
    var hasDiscount: Bool { listPrice > price && price > 0 }
}

// MARK: - Store

@MainActor
final class MarketStore: ObservableObject {
    @Published private(set) var items: [MarketItem] = []
    @Published private(set) var owned: Set<Int> = []
    @Published private(set) var worn: Set<Int> = []
    /// Assets this session bought. The mirror answers `purchased:true` but does not hand the
    /// asset to the inventory, so the UI has to remember the receipt itself.
    @Published private(set) var purchased: Set<Int> = []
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
        do {
            async let catalogTask = client.catalog()
            async let inventoryTask = client.inventory()
            async let wornTask = client.worn()

            let catalog = try await catalogTask
            let inventory = try await inventoryTask
            let wornIDs = try await wornTask

            items = catalog.map(MarketItem.init)
            owned = Set(inventory.map { $0.assetId })
            worn = wornIDs
        } catch {
            if items.isEmpty { errorText = error.localizedDescription }
        }

        if let value = try? await client.balance() {
            robux = Int(value)
        }

        loading = false
        loadedOnce = true
    }

    func buy(_ item: MarketItem) async -> Bool {
        guard busyID == nil else { return false }
        busyID = item.id
        defer { busyID = nil }
        do {
            try await client.buy(item.id, price: item.price)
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

    func wear(_ item: MarketItem) async {
        guard busyID == nil else { return }
        busyID = item.id
        defer { busyID = nil }
        do {
            try await client.wear(item.id)
            worn.insert(item.id)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            say("Надел \(item.name)")
            if let fresh = try? await client.worn() { worn = fresh }
            if let fresh = try? await client.inventory() { owned = Set(fresh.map { $0.assetId }) }
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            say("Этот предмет нельзя надеть")
        }
    }

    func remove(_ item: MarketItem) async {
        guard busyID == nil else { return }
        busyID = item.id
        defer { busyID = nil }
        do {
            try await client.remove(item.id)
            worn.remove(item.id)
            say("Снял \(item.name)")
            if let fresh = try? await client.worn() { worn = fresh }
        } catch {
            say("Не получилось снять")
        }
    }

    func isOwned(_ item: MarketItem) -> Bool {
        owned.contains(item.id) || purchased.contains(item.id)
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

// MARK: - Sorting / filtering

private enum MarketSort: String, CaseIterable, Identifiable {
    case relevance, cheap, expensive

    var id: String { rawValue }

    var title: String {
        switch self {
        case .relevance: return "По порядку"
        case .cheap: return "Сначала дешёвые"
        case .expensive: return "Сначала дорогие"
        }
    }
}

private struct MarketCategory: Identifiable {
    let id: String
    let title: String
    let matches: (MarketItem) -> Bool

    init(id: String, title: String, matches: @escaping (MarketItem) -> Bool) {
        self.id = id
        self.title = title
        self.matches = matches
    }

    static let all: [MarketCategory] = [
        MarketCategory(id: "all", title: "Все", matches: { _ in true }),
        MarketCategory(id: "hat", title: "Шляпы", matches: { $0.categoryID == "hat" }),
        MarketCategory(id: "hair", title: "Волосы", matches: { $0.categoryID == "hair" }),
        MarketCategory(id: "back", title: "Спина", matches: { $0.categoryID == "back" }),
        MarketCategory(id: "face", title: "Лицо", matches: { $0.categoryID == "face" }),
        MarketCategory(id: "gear", title: "Gear", matches: { $0.categoryID == "gear" })
    ]
}

// MARK: - Screen

struct NativeMarketplaceView: View {
    let base: URL
    var openRobux: () -> Void = {}

    @StateObject private var store: MarketStore
    @State private var query = ""
    @State private var categoryID = "all"
    @State private var sort: MarketSort = .relevance
    @State private var onlyLimited = false
    @State private var selected: MarketItem?

    private let bg = Color(red: 0.106, green: 0.114, blue: 0.125)
    private let card = Color(red: 0.141, green: 0.149, blue: 0.161)
    private let accent = Color(red: 0.0, green: 0.64, blue: 1.0)

    init(base: URL, openRobux: @escaping () -> Void = {}) {
        self.base = base
        self.openRobux = openRobux
        _store = StateObject(wrappedValue: MarketStore(base: base))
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

                    content

                    Color.clear.frame(height: 8)
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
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
                        .padding(.bottom, 14)
                }
                .transition(.opacity)
                .allowsHitTesting(false)
            }
        }
        .task { await store.load() }
        .sheet(item: $selected) { item in
            MarketDetailSheet(item: item, store: store)
                .preferredColorScheme(.dark)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Marketplace")
                    .font(.system(size: 28, weight: .heavy, design: .rounded))
                    .foregroundColor(.white)
                Text("Аватары и аксессуары")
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

            TextField("Поиск предметов", text: $query)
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
                ForEach(MarketCategory.all) { category in
                    Button {
                        tap()
                        categoryID = category.id
                    } label: {
                        Text(category.title)
                            .font(.system(size: 13, weight: .semibold))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 7)
                            .background(categoryID == category.id ? Color.white.opacity(0.92) : card)
                            .foregroundColor(categoryID == category.id ? Color(white: 0.09) : Color.white.opacity(0.78))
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

            Text("\(visibleItems.count)")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white.opacity(0.4))
        }
    }

    // MARK: Content

    private var visibleItems: [MarketItem] {
        let category = MarketCategory.all.first { $0.id == categoryID } ?? MarketCategory.all[0]
        var list = store.items.filter(category.matches)

        if onlyLimited {
            list = list.filter { $0.limited }
        }

        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !needle.isEmpty {
            list = list.filter {
                $0.name.lowercased().contains(needle) || $0.creator.lowercased().contains(needle)
            }
        }

        switch sort {
        case .relevance: break
        case .cheap: list.sort { $0.price < $1.price }
        case .expensive: list.sort { $0.price > $1.price }
        }
        return list
    }

    @ViewBuilder
    private var content: some View {
        if store.loading {
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(0..<6, id: \.self) { _ in MarketSkeleton(card: card) }
            }
        } else if let error = store.errorText {
            VStack(spacing: 12) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 32))
                    .foregroundColor(.white.opacity(0.3))
                Text(error)
                    .font(.system(size: 13))
                    .foregroundColor(.white.opacity(0.55))
                    .multilineTextAlignment(.center)
                Button("Повторить") { Task { await store.load() } }
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(accent)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 50)
        } else if visibleItems.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 30))
                    .foregroundColor(.white.opacity(0.25))
                Text("Ничего не нашлось")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white.opacity(0.55))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 44)
        } else {
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(visibleItems) { item in
                    Button {
                        tap()
                        selected = item
                    } label: {
                        MarketTile(
                            item: item,
                            owned: store.isOwned(item),
                            worn: store.worn.contains(item.id),
                            card: card
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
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
    let item: MarketItem
    let owned: Bool
    let worn: Bool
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
                Text(item.price > 0 ? Fmt.robux(item.price) : "Бесплатно")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundColor(.white.opacity(0.88))
                    .monospacedDigit()

                if item.hasDiscount {
                    Text(Fmt.robux(item.listPrice))
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(0.35))
                        .strikethrough()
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
    let item: MarketItem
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
            "Купить \(item.name) за \(Fmt.robux(item.price)) R$?",
            isPresented: $confirmBuy,
            titleVisibility: .visible
        ) {
            Button("Купить") {
                Task {
                    if await store.buy(item) { receipt = true }
                }
            }
            Button("Отмена", role: .cancel) {}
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

            if item.limited {
                TagPill(text: "LIMITED", color: Color(red: 0.98, green: 0.55, blue: 0.1))
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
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
                Text(item.categoryTitle)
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
            fact("Цена", item.price > 0 ? "\(Fmt.robux(item.price)) R$" : "Бесплатно")
            fact("Тип", item.categoryTitle)
            fact("Статус", owned ? (worn ? "Надето" : "В инвентаре") : "Продаётся")
        }
    }

    private func fact(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundColor(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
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
            actionButton(title: "Надеть", background: accent, fg: .white) {
                Task { await store.wear(item) }
            }
        } else if store.purchased.contains(item.id) {
            VStack(spacing: 6) {
                actionButton(title: "Куплено", background: card, fg: Color.white.opacity(0.55), enabled: false) {}
                Text("Зеркало не перекладывает предмет в инвентарь автоматически")
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.35))
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        } else {
            actionButton(title: "Купить · \(Fmt.robux(item.price)) R$", background: buyGreen, fg: .white) {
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
                    Text("\(Fmt.robux(item.price)) R$")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundColor(Color(red: 0.0, green: 0.76, blue: 0.46))
                        .monospacedDigit()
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
