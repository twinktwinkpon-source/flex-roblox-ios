import SwiftUI
import UIKit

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

    /// The sheet reads the freshest copy of an item: `toggle` reloads the wardrobe, so the
    /// entry captured when the sheet opened would keep showing the old worn state.
    func entry(id: Int) -> WardrobeEntry? {
        ownedItems.first { $0.id == id } ?? shopItems.first { $0.id == id }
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
    @State private var selected: WardrobeEntry?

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
            .sheet(item: $selected) { entry in
                WardrobeItemSheet(
                    store: store,
                    id: entry.id,
                    fallback: entry,
                    base: base,
                    accent: accent,
                    card: cardBG
                )
                .preferredColorScheme(.dark)
            }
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
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        selected = item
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

// MARK: - Item screen

/// One item, opened from a wardrobe tile — the native equivalent of Roblox's asset page:
/// big render, slot, price, and one primary action. A grid tap used to equip (or buy) straight
/// away; Roblox itself never spends Robux on a single tap, so the tile now opens this page.
struct WardrobeItemSheet: View {
    @ObservedObject var store: WardrobeStore
    let id: Int
    let fallback: WardrobeEntry
    let base: URL
    let accent: Color
    let card: Color

    @Environment(\.dismiss) private var dismiss
    @State private var confirmBuy = false

    private let screenBG = Color(red: 0.106, green: 0.114, blue: 0.125)
    private let buyGreen = Color(red: 0.0, green: 0.69, blue: 0.44)

    private var item: WardrobeEntry { store.entry(id: id) ?? fallback }
    private var busy: Bool { store.busyID == id }

    var body: some View {
        ZStack(alignment: .top) {
            screenBG.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    hero
                    titleBlock
                    priceRow
                    detailRow
                    footnoteIfNeeded
                    Color.clear.frame(height: 96)
                }
                .padding(.horizontal, 16)
                .padding(.top, 44)
            }

            closeButton
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { actionBar }
        .alert("Купить «\(item.name)»?", isPresented: $confirmBuy) {
            Button("Отмена", role: .cancel) {}
            Button("Купить") {
                let snapshot = item
                Task { await store.toggle(snapshot) }
            }
        } message: {
            Text("Спишется \(Fmt.robux(item.price ?? 0)) R$. Покупка идёт через зеркало: Robux уменьшатся, но предмет может не появиться в инвентаре.")
        }
    }

    // MARK: Hero

    private var hero: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22).fill(card.opacity(0.6))

            RadialGradient(colors: [accent.opacity(0.20), .clear],
                           center: .center, startRadius: 10, endRadius: 210)

            if let url = item.imageURL {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFit().padding(26)
                    case .failure:
                        artPlaceholder
                    default:
                        ProgressView().tint(.white.opacity(0.4))
                    }
                }
            } else {
                artPlaceholder
            }
        }
        .frame(height: 300)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .overlay(
            RoundedRectangle(cornerRadius: 22)
                .stroke(Color.white.opacity(0.06), lineWidth: 1)
        )
        .overlay(alignment: .topLeading) {
            if item.limited {
                Text("LIMITED")
                    .font(.system(size: 9, weight: .heavy))
                    .kerning(0.4)
                    .padding(.horizontal, 7).padding(.vertical, 4)
                    .background(Color(red: 0.98, green: 0.55, blue: 0.1))
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .padding(12)
            }
        }
    }

    private var artPlaceholder: some View {
        Image(systemName: "shippingbox")
            .font(.system(size: 44))
            .foregroundColor(.white.opacity(0.22))
    }

    // MARK: Text

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.name)
                .font(.system(size: 24, weight: .heavy, design: .rounded))
                .foregroundColor(.white)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                pill(slotTitle, fg: .white.opacity(0.75))

                if item.worn {
                    pill("Надето", fg: accent, bg: accent.opacity(0.20))
                } else if item.owned {
                    pill("В инвентаре", fg: .white.opacity(0.75))
                } else {
                    pill("Не куплено", fg: .white.opacity(0.6))
                }
            }
        }
    }

    private var priceRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "dollarsign.circle.fill")
                .font(.system(size: 16))
                .foregroundColor(buyGreen)

            if let price = item.price, price > 0 {
                Text(Fmt.robux(price))
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .monospacedDigit()
                Text("R$")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white.opacity(0.45))
            } else {
                Text(item.owned ? "Получено бесплатно" : "Цена не указана")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white.opacity(0.55))
            }

            Spacer()
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(card)
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var detailRow: some View {
        HStack(spacing: 10) {
            smallStat("Слот", slotTitle)
            smallStat("Тип", item.owned ? "Инвентарь" : "Каталог")
            smallStat("3D", item.id == 21070012 ? "Есть" : "Нет")
        }
    }

    @ViewBuilder
    private var footnoteIfNeeded: some View {
        if !item.owned && !item.worn {
            Text("Покупка идёт через зеркало: Robux списываются, а предмет держится надетым только в этой сессии — зеркало не отдаёт ассеты в инвентарь.")
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.38))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Chrome

    private var closeButton: some View {
        HStack {
            Spacer()
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .frame(width: 30, height: 30)
                    .background(Color.white.opacity(0.10))
                    .foregroundColor(.white)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
    }

    private var actionBar: some View {
        VStack(spacing: 8) {
            Button {
                primary()
            } label: {
                ZStack {
                    Text(primaryTitle)
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .opacity(busy ? 0 : 1)

                    if busy {
                        ProgressView().tint(.white)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(primaryBG)
                .foregroundColor(primaryFG)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .disabled(busy)

            Text(item.worn ? "Надето через зеркало — снимается той же кнопкой."
                           : "Один тап — только выбор действия, Robux не списываются автоматически.")
                .font(.system(size: 10))
                .foregroundColor(.white.opacity(0.35))
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(screenBG.ignoresSafeArea(edges: .bottom))
    }

    private var primaryTitle: String {
        if item.worn { return "Снять" }
        if item.owned { return "Надеть" }
        if let price = item.price, price > 0 { return "Купить · \(Fmt.robux(price)) R$" }
        return "Купить"
    }

    private var primaryBG: Color {
        if item.worn { return Color.white.opacity(0.92) }
        if item.owned { return accent }
        return buyGreen
    }

    private var primaryFG: Color {
        item.worn ? Color(white: 0.10) : .white
    }

    private var slotTitle: String {
        switch item.slot {
        case "hat": return "Голова"
        case "face": return "Лицо"
        case "back": return "Спина"
        case "gear": return "Gear"
        case "shirt", "jacket", "sweater": return "Торс"
        case "pants", "shorts": return "Ноги"
        case "shoes": return "Обувь"
        case "hair": return "Волосы"
        case "": return item.owned ? "Инвентарь" : "Каталог"
        default: return item.slot.capitalized
        }
    }

    // MARK: Actions

    private func primary() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if !item.owned && !item.worn {
            confirmBuy = true
            return
        }
        let snapshot = item
        Task { await store.toggle(snapshot) }
    }

    private func pill(_ text: String, fg: Color, bg: Color = Color.white.opacity(0.10)) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(bg)
            .foregroundColor(fg)
            .clipShape(Capsule())
    }

    private func smallStat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundColor(.white)
                .lineLimit(1)
            Text(title)
                .font(.system(size: 10))
                .foregroundColor(.white.opacity(0.4))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, 9)
        .background(card)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
