import Foundation

// MARK: - Models

struct CatalogItem: Decodable, Identifiable, Hashable {
    let id: Int
    let name: String
    let type: String
    let slot: String
    let price: Int
    /// Original price the mirror reports next to the current one; 0 when there is no sale.
    let listPrice: Int
    let limited: Bool
    let image: String
    let creator: String
    let details: String

    enum CodingKeys: String, CodingKey { case id, name, type, slot, price, listPrice, limited, image, creator, description }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = (try? c.decode(String.self, forKey: .name)) ?? "Asset \(id)"
        type = (try? c.decode(String.self, forKey: .type)) ?? ""
        slot = (try? c.decode(String.self, forKey: .slot)) ?? ""
        price = (try? c.decode(Int.self, forKey: .price)) ?? 0
        listPrice = (try? c.decode(Int.self, forKey: .listPrice)) ?? 0
        limited = (try? c.decode(Bool.self, forKey: .limited)) ?? false
        image = (try? c.decode(String.self, forKey: .image)) ?? ""
        creator = (try? c.decode(String.self, forKey: .creator)) ?? "Roblox"
        // The mirror names the field "description"; keep a neutral property name.
        details = (try? c.decode(String.self, forKey: .description)) ?? ""
    }
}

struct CatalogResponse: Decodable {
    let items: [CatalogItem]
}

struct WornResponse: Decodable {
    let ids: [Int]

    enum CodingKeys: String, CodingKey { case ids }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ids = (try? c.decode([Int].self, forKey: .ids)) ?? []
    }
}

struct InventoryEntry: Decodable, Identifiable, Hashable {
    let assetId: Int
    let name: String
    let recentAveragePrice: Int?

    var id: Int { assetId }

    enum CodingKeys: String, CodingKey { case assetId, name, recentAveragePrice }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        assetId = try c.decode(Int.self, forKey: .assetId)
        name = (try? c.decode(String.self, forKey: .name)) ?? "Asset \(assetId)"
        recentAveragePrice = try? c.decode(Int.self, forKey: .recentAveragePrice)
    }
}

struct InventoryResponse: Decodable {
    let data: [InventoryEntry]
}

struct ThumbEntry: Decodable {
    let targetId: Int
    let imageUrl: String
}

/// One row of `/rbxthumb/v1/games/multiget/thumbnails`: the game's universe id plus the
/// screenshots it has (the same shape Roblox's discover feed uses for 16:9 covers).
struct GameThumbEntry: Decodable {
    let universeId: Int
    let thumbnails: [GameThumb]?
}

struct GameThumb: Decodable {
    let imageUrl: String?
}

struct GameThumbResponse: Decodable {
    let data: [GameThumbEntry]
}

struct ThumbResponse: Decodable {
    let data: [ThumbEntry]
}

struct PurchaseResult: Decodable {
    let purchased: Bool?
    let purchaseResult: String?
}

// MARK: - Live catalog

/// One row of `/rbxcatalog/v1/search/items/details`. The mirror passes Roblox's own
/// catalog search through, so these are real marketplace items with real prices,
/// creators and favourites — not the 14 baked into `/larp-api/catalog`.
struct SearchItem: Decodable, Hashable {
    let id: Int
    let name: String
    let assetType: Int?
    let itemType: String
    let price: Int
    let resale: Int
    let favorites: Int
    let creator: String
    let blurb: String
    let quantity: Int
    let restrictions: [String]

    enum CodingKeys: String, CodingKey {
        case id, name, assetType, itemType, price, lowestResalePrice
        case description, favoriteCount, creatorName, totalQuantity, itemRestrictions
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = (try? c.decode(String.self, forKey: .name)) ?? "Asset \(id)"
        assetType = try? c.decode(Int.self, forKey: .assetType)
        itemType = (try? c.decode(String.self, forKey: .itemType)) ?? "Asset"
        price = (try? c.decode(Int.self, forKey: .price)) ?? 0
        resale = (try? c.decode(Int.self, forKey: .lowestResalePrice)) ?? 0
        favorites = (try? c.decode(Int.self, forKey: .favoriteCount)) ?? 0
        creator = (try? c.decode(String.self, forKey: .creatorName)) ?? "Roblox"
        blurb = (try? c.decode(String.self, forKey: .description)) ?? ""
        quantity = (try? c.decode(Int.self, forKey: .totalQuantity)) ?? 0
        restrictions = (try? c.decode([String].self, forKey: .itemRestrictions)) ?? []
    }

    /// Collectibles report a stock quantity; the restriction list covers the rest.
    var isLimited: Bool {
        if quantity > 0 { return true }
        return restrictions.contains { r in
            let low = r.lowercased()
            return low.contains("collectible") || low.contains("limited")
        }
    }
}

struct CatalogPage: Decodable {
    let data: [SearchItem]
    let nextPageCursor: String?

    enum CodingKeys: String, CodingKey { case data, nextPageCursor }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        data = (try? c.decode([SearchItem].self, forKey: .data)) ?? []
        nextPageCursor = try? c.decode(String.self, forKey: .nextPageCursor)
    }
}

/// The knobs `/rbxcatalog/v1/search/items/details` accepts through the mirror.
/// `limit` must be 10, 28 or 30 — anything else is a 400.
struct CatalogQuery: Equatable {
    var category: Int?
    var subcategory: Int?
    var keyword: String = ""
    var sortType: Int = 0
    /// 1 = everything, 2 = collectibles only. Nil leaves the filter off.
    var salesTypeFilter: Int?
    var minPrice: Int?
    var maxPrice: Int?
    var cursor: String?
    var limit: Int = 30

    var path: String {
        var parts = ["Limit=\(limit)"]
        if let category { parts.append("Category=\(category)") }
        if let subcategory { parts.append("Subcategory=\(subcategory)") }
        if let salesTypeFilter { parts.append("salesTypeFilter=\(salesTypeFilter)") }
        if sortType != 0 { parts.append("SortType=\(sortType)") }
        if let minPrice { parts.append("MinPrice=\(minPrice)") }
        if let maxPrice { parts.append("MaxPrice=\(maxPrice)") }

        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if !kw.isEmpty {
            // `.urlQueryAllowed` keeps `&` and `+`, which would split the query — strip them.
            let banned = CharacterSet(charactersIn: "&+=?#%")
            let enc = kw.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(banned)) ?? kw
            parts.append("Keyword=\(enc)")
        }

        if let cursor, !cursor.isEmpty {
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-."))
            let enc = cursor.addingPercentEncoding(withAllowedCharacters: allowed) ?? cursor
            parts.append("Cursor=\(enc)")
        }

        return "/rbxcatalog/v1/search/items/details?" + parts.joined(separator: "&")
    }
}

/// `/rbxusers/v1/users/<id>` as the mirror proxies it.
struct UserProfile: Decodable {
    let id: Int
    let name: String
    let displayName: String
    let created: String?
    let about: String?
    let verified: Bool

    enum CodingKeys: String, CodingKey {
        case id, name, displayName, created, description, hasVerifiedBadge
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(Int.self, forKey: .id)) ?? 0
        name = (try? c.decode(String.self, forKey: .name)) ?? "Roblox"
        displayName = (try? c.decode(String.self, forKey: .displayName)) ?? name
        created = try? c.decode(String.self, forKey: .created)
        about = try? c.decode(String.self, forKey: .description)
        verified = (try? c.decode(Bool.self, forKey: .hasVerifiedBadge)) ?? false
    }
}

/// One row of `/rbxbadges/v1/users/<id>/badges`. The icon is a *image asset* id, so it
/// resolves through the same `/rbxthumb/v1/assets` call as the wardrobe art.
struct BadgeEntry: Decodable, Identifiable {
    let id: Int
    let name: String
    let iconImageId: Int?
    let awardedCount: Int?

    enum CodingKeys: String, CodingKey {
        case id, name, displayName, iconImageId, statistics
    }

    enum StatKeys: String, CodingKey { case awardedCount }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(Int.self, forKey: .id)) ?? 0
        let display = try? c.decode(String.self, forKey: .displayName)
        let plain = try? c.decode(String.self, forKey: .name)
        name = display ?? plain ?? "Badge \(id)"
        iconImageId = try? c.decode(Int.self, forKey: .iconImageId)
        if let stats = try? c.nestedContainer(keyedBy: StatKeys.self, forKey: .statistics) {
            awardedCount = try? stats.decode(Int.self, forKey: .awardedCount)
        } else {
            awardedCount = nil
        }
    }
}

struct BadgePage: Decodable {
    let data: [BadgeEntry]
}

struct FriendsCount: Decodable {
    let count: Int
}

// MARK: - Client

enum RobloxError: LocalizedError {
    case badURL
    case status(Int)
    case notWearable

    var errorDescription: String? {
        switch self {
        case .badURL: return "Кривой адрес зеркала"
        case .status(let code): return "Зеркало ответило \(code)"
        case .notWearable: return "Этот предмет зеркало не даёт надеть"
        }
    }
}

/// Thin client over the mirrored roblox.com API. Reads go to the mirror's own
/// convenience endpoints, writes go through the legacy avatar API that the
/// mirror already implements (it is what rewrites worn.json).
final class RobloxClient: @unchecked Sendable {
    let base: URL
    let userID: Int

    init(base: URL, userID: Int = 11_934_909_547) {
        self.base = base
        self.userID = userID
    }

    private func url(_ path: String) -> URL? {
        URL(string: path, relativeTo: base)
    }

    private func request(_ path: String, method: String, json: [String: Any]? = nil) throws -> URLRequest {
        guard let u = url(path) else { throw RobloxError.badURL }
        var req = URLRequest(url: u)
        req.httpMethod = method
        req.timeoutInterval = 25
        req.setValue("flex-ios/1.0", forHTTPHeaderField: "user-agent")
        req.setValue("application/json", forHTTPHeaderField: "accept")
        if let json = json {
            req.setValue("application/json", forHTTPHeaderField: "content-type")
            req.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        return req
    }

    private func send(_ req: URLRequest) async throws -> Data {
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw RobloxError.status(code) }
        return data
    }

    func catalog() async throws -> [CatalogItem] {
        let data = try await send(try request("/larp-api/catalog", method: "GET"))
        return try JSONDecoder().decode(CatalogResponse.self, from: data).items
    }

    func worn() async throws -> Set<Int> {
        let data = try await send(try request("/larp/worn.json", method: "GET"))
        return Set(try JSONDecoder().decode(WornResponse.self, from: data).ids)
    }

    func inventory() async throws -> [InventoryEntry] {
        let path = "/rbxinventory/v1/users/\(userID)/assets/collectibles?limit=100&sortOrder=Asc"
        let data = try await send(try request(path, method: "GET"))
        return try JSONDecoder().decode(InventoryResponse.self, from: data).data
    }

    func thumbs(for ids: [Int]) async throws -> [Int: URL] {
        guard !ids.isEmpty else { return [:] }
        let list = ids.prefix(80).map(String.init).joined(separator: ",")
        let path = "/rbxthumb/v1/assets?assetIds=\(list)&size=420x420&format=Png"
        let data = try await send(try request(path, method: "GET"))
        let page = try JSONDecoder().decode(ThumbResponse.self, from: data)
        var map: [Int: URL] = [:]
        for entry in page.data {
            if let u = URL(string: entry.imageUrl) { map[entry.targetId] = u }
        }
        return map
    }

    func wear(_ assetID: Int) async throws {
        _ = try await send(try request("/rbxavatar/v1/avatar/assets/\(assetID)/wear", method: "POST", json: [:]))
    }

    func remove(_ assetID: Int) async throws {
        _ = try await send(try request("/rbxavatar/v1/avatar/assets/\(assetID)/remove", method: "POST", json: [:]))
    }

    /// Live catalog search — Roblox's own endpoint, passed through the mirror.
    func search(_ query: CatalogQuery) async throws -> CatalogPage {
        let data = try await send(try request(query.path, method: "GET"))
        return try JSONDecoder().decode(CatalogPage.self, from: data)
    }

    func buy(_ assetID: Int, price: Int) async throws {
        let body: [String: Any] = [
            "expectedCurrency": 1,
            "expectedPrice": price,
            "expectedSellerId": 1
        ]
        let data = try await send(try request("/rbxeconomy/v1/purchases/products/\(assetID)", method: "POST", json: body))
        if let result = try? JSONDecoder().decode(PurchaseResult.self, from: data) {
            if result.purchased == false { throw RobloxError.notWearable }
        }
    }

    // MARK: - Discover feed

    /// 16:9 covers for the given universes. Roblox's own discover feed asks the same
    /// endpoint; the mirror passes it through, so the art is the real one.
    func gameCovers(_ universeIDs: [Int], count: Int = 1) async throws -> [Int: [URL]] {
        guard !universeIDs.isEmpty else { return [:] }
        let list = universeIDs.prefix(30).map(String.init).joined(separator: ",")
        let path = "/rbxthumb/v1/games/multiget/thumbnails?universeIds=\(list)&size=768x432&format=Png&countPerUniverse=\(count)"
        let data = try await send(try request(path, method: "GET"))
        let page = try JSONDecoder().decode(GameThumbResponse.self, from: data)
        var map: [Int: [URL]] = [:]
        for entry in page.data {
            let urls = (entry.thumbnails ?? []).compactMap { $0.imageUrl }.compactMap { URL(string: $0) }
            if !urls.isEmpty { map[entry.universeId] = urls }
        }
        return map
    }

    func balance() async throws -> Double {
        struct Payload: Decodable { let robux: Double }
        let data = try await send(try request("/larp/balance", method: "GET"))
        return try JSONDecoder().decode(Payload.self, from: data).robux
    }

    /// Writes the balance the Roblox UI reads. The mirror answers `{ok:true, robux:n}`.
    @discardableResult
    func setBalance(_ value: Int) async throws -> Double {
        struct Payload: Decodable { let robux: Double?; let ok: Bool? }
        let data = try await send(try request("/larp/balance", method: "POST", json: ["robux": value]))
        let page = try JSONDecoder().decode(Payload.self, from: data)
        if page.ok == false { throw RobloxError.status(400) }
        return page.robux ?? Double(value)
    }

    /// The account behind the mirror. Used by the avatar tab header.
    func profile() async throws -> UserProfile {
        let data = try await send(try request("/rbxusers/v1/users/\(userID)", method: "GET"))
        return try JSONDecoder().decode(UserProfile.self, from: data)
    }

    /// Friends total for the profile stat row (the mirror proxies Roblox's own counter).
    func friendsCount() async throws -> Int {
        let data = try await send(try request("/rbxfriends/v1/users/\(userID)/friends/count", method: "GET"))
        return try JSONDecoder().decode(FriendsCount.self, from: data).count
    }

    /// Earned badges, newest first — the profile's achievement strip.
    func badges(limit: Int = 12) async throws -> [BadgeEntry] {
        let data = try await send(try request("/rbxbadges/v1/users/\(userID)/badges?limit=\(limit)", method: "GET"))
        return try JSONDecoder().decode(BadgePage.self, from: data).data
    }
}