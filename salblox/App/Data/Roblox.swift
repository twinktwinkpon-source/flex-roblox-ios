import SwiftUI
import SalBloxKit
import CryptoKit

enum BloxError: LocalizedError {
    case offline, busy, noUser, noPicture
    case server(Int)
    case said(String)
    var errorDescription: String? {
        switch self {
        case .said(let words): words
        case .offline: "Couldn't reach Roblox. Check the internet and try again."
        case .busy: "Roblox is busy (too many requests). Try again in a minute."
        case .server(let code): "Roblox had a problem (error \(code)). Try again."
        case .noUser: "No Roblox user with that name."
        case .noPicture: "Roblox has no avatar picture for that user yet."
        }
    }
}

enum Roblox {
    static func fetch(_ url: URL, post: Data? = nil, timeout: TimeInterval = 20) async throws -> Data {
        var r = URLRequest(url: url, timeoutInterval: timeout)
        if let post {
            r.httpMethod = "POST"
            r.httpBody = post
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        guard let reply = try? await URLSession.shared.data(for: r) else { throw BloxError.offline }
        let code = (reply.1 as? HTTPURLResponse)?.statusCode ?? 0
        if code == 429 { throw BloxError.busy }
        guard code == 200 else { throw BloxError.server(code) }
        return reply.0
    }

    static func url(_ base: String, _ query: [String: String]) -> URL {
        var c = URLComponents(string: base)!
        c.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        return c.url!
    }

    private static func list(_ ids: [Int64]) -> String { ids.map { "\($0)" }.joined(separator: ",") }

    // MARK: The avatar service

    static let service: String = {
        // The build bakes the avatar service's address into Info.plist, and that is what the app
        // ships with. A UI test may point it elsewhere through `BLOX_API` in the launch environment:
        // the shots lane replays the service's own captured answers on 127.0.0.1, so a dead avatar
        // box costs the lane nothing (run 35 lost every frame to one).
        if let asked = ProcessInfo.processInfo.environment["BLOX_API"]?.trimmingCharacters(in: .whitespaces),
           !asked.isEmpty {
            return asked.hasSuffix("/") ? String(asked.dropLast()) : asked
        }
        return Bundle.main.object(forInfoDictionaryKey: "BloxAPI") as? String ?? ""
    }()

    static func budget() async -> (left: Int?, resetIn: Int)? {
        guard let url = URL(string: service + "/budget"), let (data, reply) = try? await URLSession.shared.data(from: url),
              (reply as? HTTPURLResponse)?.statusCode == 200,
              let d = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return (d["left"] as? Int, d["resetIn"] as? Int ?? 0)
    }

    /// The account the server's cookie belongs to, so a fresh install can show a real name and wardrobe.
    static func me() async -> (id: Int64, name: String, displayName: String)? {
        guard let url = URL(string: service + "/me"),
              let (data, reply) = try? await URLSession.shared.data(from: url),
              (reply as? HTTPURLResponse)?.statusCode == 200,
              let d = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let id = (d["id"] as? NSNumber)?.int64Value,
              let name = d["name"] as? String else { return nil }
        return (id, name, d["displayName"] as? String ?? name)
    }

    /// One trip: who the cookie belongs to, everything that account owns, and its look. Asking
    /// Roblox for each worn item separately used to lose the whole wardrobe to a single 429.
    struct Wardrobe {
        var name: String
        var displayName: String
        var items: [Item]
        var look: Look?
    }

    static func wardrobe() async -> Wardrobe? {
        guard let url = URL(string: service + "/me/wardrobe"),
              let (data, reply) = try? await URLSession.shared.data(from: url),
              (reply as? HTTPURLResponse)?.statusCode == 200,
              let d = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let name = d["name"] as? String, !name.isEmpty else { return nil }
        var items: [Item] = []
        for row in d["items"] as? [[String: Any]] ?? [] {
            guard let id = (row["id"] as? NSNumber)?.int64Value, id > 0 else { continue }
            items.append(Item(id: id,
                              bundle: row["bundle"] as? Bool ?? false,
                              name: row["name"] as? String ?? "",
                              creator: row["creator"] as? String ?? "Roblox",
                              price: (row["price"] as? NSNumber)?.intValue,
                              thumb: row["thumb"] as? String,
                              wearing: row["wearing"] as? Bool ?? false,
                              limited: row["limited"] as? Bool,
                              kind: (row["kind"] as? NSNumber)?.intValue))
        }
        return Wardrobe(name: name, displayName: d["displayName"] as? String ?? name, items: items, look: Parse.look(data))
    }

    /// A GET against the avatar service. It holds the account's cookie, so the app never has to talk to
    /// avatar.roblox.com on its own (that call is the one that hangs on a fresh install). nil = no answer.
    static func serviceGet(_ path: String, timeout: TimeInterval = 15) async -> Data? {
        guard !service.isEmpty, let url = URL(string: service + path) else { return nil }
        var r = URLRequest(url: url, timeoutInterval: timeout)
        r.httpMethod = "GET"
        guard let (data, reply) = try? await URLSession.shared.data(for: r),
              (reply as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty else { return nil }
        return data
    }

    /// A look the service already answered, kept on disk. The service renders a brand-new outfit in ~9 s,
    /// so the same avatar asked for twice must come back at once the second time instead of hanging.
    static let lookCache = Store.dir.appendingPathComponent("looks", isDirectory: true)

    /// Part of the cache key, and it has to be bumped when the service's answer to the SAME question
    /// changes shape. v2: a look now carries the skin's animations. The bodies an older build kept for
    /// a Ninja-wearing skin were saved without them, and replaying one left the figure standing still
    /// for the half hour the cache lives — the exact "вкопанный" the owner reported.
    static let lookCacheVersion = "v2|"

    private static func lookKey(_ body: Data) -> String {
        SHA256.hash(data: Data(lookCacheVersion.utf8) + body).map { String(format: "%02x", $0) }.joined()
    }

    static func forgetLook(_ body: Data) {
        try? FileManager.default.removeItem(at: lookCache.appendingPathComponent(lookKey(body) + ".json"))
    }

    private static func cachedLook(_ key: String, fresh: TimeInterval = 1800) -> Look? {
        let file = lookCache.appendingPathComponent(key + ".json")
        guard let when = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date,
              Date().timeIntervalSince(when) < fresh, let data = try? Data(contentsOf: file) else { return nil }
        return Parse.look(data)
    }

    static func look(_ body: Data) async throws -> Look {
        let started = Date()
        let key = lookKey(body)
        if let kept = cachedLook(key) {
            Probe.say("look: cache hit \(Probe.ms(started)) key=\(key.prefix(8))")
            return kept
        }
        Probe.say("look: cache miss key=\(key.prefix(8)) body=\(body.count) B")
        guard let url = URL(string: service + "/look") else { throw BloxError.said("The avatar service isn't set up in this build.") }
        // The service answers a warm avatar in ~1 s, so a request that has not come back in half a
        // minute is a dead connection, not a slow render: ask once more instead of spinning forever.
        var reply: (Data, URLResponse)?
        for attempt in 0..<2 {
            if attempt > 0 { try? await Task.sleep(for: .seconds(2)) }
            var r = URLRequest(url: url, timeoutInterval: 30)
            r.httpMethod = "POST"
            r.httpBody = body
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let got = try? await URLSession.shared.data(for: r) { reply = got; break }
        }
        guard let reply else { throw BloxError.offline }
        if let look = Parse.look(reply.0) {
            try? FileManager.default.createDirectory(at: lookCache, withIntermediateDirectories: true)
            try? reply.0.write(to: lookCache.appendingPathComponent(key + ".json"), options: .atomic)
            Probe.say("look: service rendered in \(Probe.ms(started)) key=\(key.prefix(8))")
            return look
        }
        if let words = Parse.lookError(reply.0) { throw BloxError.said(words) }
        throw BloxError.said("The avatar service on your server isn't answering. Try again in a minute.")
    }

    // MARK: Users

    static func user(_ name: String) async throws -> Parse.User {
        let asked = name.trimmingCharacters(in: .whitespaces)
        let escaped = asked.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? asked
        if let data = await serviceGet("/user?name=" + escaped, timeout: 12), let u = Parse.user(data) { return u }
        let body = try JSONSerialization.data(withJSONObject: ["usernames": [asked], "excludeBannedUsers": true])
        let data = try await fetch(URL(string: "https://users.roblox.com/v1/usernames/users")!, post: body, timeout: 10)
        guard let u = Parse.user(data) else { throw BloxError.noUser }
        return u
    }

    static func person(_ username: String) async throws -> Friend {
        let u = try await user(username)
        return Friend(id: u.id, name: u.name, displayName: u.displayName, headshot: await headshots([u.id])[u.id])
    }

    static func suggest(_ prefix: String) async -> [String] {
        guard let data = try? await fetch(url("https://apis.roblox.com/autocomplete-avatar/v2/suggest", ["prefix": prefix, "limit": "8", "lang": "en"])),
              let d = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let rows = d["Data"] as? [[String: Any]] else { return [] }
        return rows.compactMap { $0["Query"] as? String }
    }

    static func joinedYear(_ id: Int64) async -> String? {
        guard let data = try? await fetch(URL(string: "https://users.roblox.com/v1/users/\(id)")!),
              let d = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let created = d["created"] as? String else { return nil }
        return String(created.prefix(4))
    }

    static func people(_ keyword: String) async -> [Friend] {
        guard let data = try? await fetch(url("https://users.roblox.com/v1/users/search", ["keyword": keyword, "limit": "10"])) else { return [] }
        let users = Parse.users(data)
        let faces = await headshots(users.map(\.id))
        return users.map { Friend(id: $0.id, name: $0.name, displayName: $0.displayName, headshot: faces[$0.id]) }
    }

    static func headshots(_ ids: [Int64]) async -> [Int64: String] {
        guard !ids.isEmpty else { return [:] }
        return await pictures("https://thumbnails.roblox.com/v1/users/avatar-headshot", ["userIds": list(ids), "size": "150x150", "format": "Png"])
    }

    static func wearing(_ userId: Int64) async throws -> [Item] {
        // The service holds the cookie and already knows every asset's name and kind, so the whole
        // wardrobe arrives in one round trip. Asking Roblox from the phone is what used to hang here.
        if let data = await serviceGet("/wearing?userId=\(userId)", timeout: 20) {
            let worn = Parse.worn(data)
            if !worn.isEmpty { return await withThumbs(worn) }
        }
        let worn = Parse.worn(try await fetch(URL(string: "https://avatar.roblox.com/v2/avatar/users/\(userId)/avatar")!, timeout: 12))
        guard !worn.isEmpty else { return [] }
        // One bounded pass: whatever Roblox does not answer in time keeps the row the avatar gave us
        // instead of leaving the screen spinning forever.
        var settled: [Int64: Item] = [:]
        for chunk in stride(from: 0, to: worn.count, by: 4).map({ Array(worn[$0..<min($0 + 4, worn.count)]) }) {
            await withTaskGroup(of: (Int64, Item?).self) { group in
                for base in chunk {
                    group.addTask {
                        guard let data = try? await fetch(URL(string: "https://economy.roblox.com/v2/assets/\(base.id)/details")!, timeout: 8),
                              var item = Parse.asset(data) else { return (base.id, nil) }
                        item.wearing = true
                        return (base.id, item)
                    }
                }
                for await (id, item) in group { if let item { settled[id] = item } }
            }
        }
        return await withThumbs(worn.map { settled[$0.id] ?? $0 })
    }

    // MARK: Catalog

    static func search(_ keyword: String, category: String? = nil, cursor: String? = nil) async throws -> (items: [Item], next: String?) {
        var q = ["limit": "30"]
        if !keyword.isEmpty { q["keyword"] = keyword; q["sortType"] = "1" }
        if let category { q["taxonomy"] = category }
        if let cursor { q["cursor"] = cursor }
        // The service asks Roblox with the account's cookie and ships the art with each row.
        // Asking catalog.roblox.com from a phone is what left the shelf empty: it wants a login
        // and the phone reaches nothing on that host.
        let asked = service.isEmpty ? url("https://catalog.roblox.com/v2/search/items/details", q) : url(service + "/search", q)
        let data = try await fetch(asked)
        let items = Parse.catalog(data)
        if service.isEmpty { return (await withThumbs(items), Parse.catalogCursor(data)) }
        return (items, Parse.catalogCursor(data))
    }

    static func withThumbs(_ items: [Item]) async -> [Item] {
        async let assets = pictures("https://thumbnails.roblox.com/v1/assets",
                                    ["assetIds": list(items.filter { !$0.bundle }.map(\.id)), "size": "420x420", "format": "Png"])
        async let bundles = pictures("https://thumbnails.roblox.com/v1/bundles/thumbnails",
                                     ["bundleIds": list(items.filter(\.bundle).map(\.id)), "size": "420x420", "format": "Png"])
        let (a, b) = await (assets, bundles)
        return items.map { var i = $0; i.thumb = (i.bundle ? b : a)[i.id] ?? i.thumb; return i }
    }

    static func kind(of id: Int64) async -> Int? {
        guard let data = try? await fetch(URL(string: "https://economy.roblox.com/v2/assets/\(id)/details")!) else { return nil }
        return Parse.asset(data)?.kind
    }

    static func itemDetails(_ items: [Item]) async -> [ItemDetail] {
        guard !items.isEmpty, let body = try? JSONSerialization.data(withJSONObject:
            ["items": items.map { ["itemType": $0.bundle ? "Bundle" : "Asset", "id": $0.id] as [String: Any] }]) else { return [] }
        for _ in 0..<2 {
            var r = URLRequest(url: URL(string: "https://catalog.roblox.com/v1/catalog/items/details")!, timeoutInterval: 20)
            r.httpMethod = "POST"
            r.httpBody = body
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.setValue(await Token.shared.value, forHTTPHeaderField: "x-csrf-token")
            guard let (data, reply) = try? await URLSession.shared.data(for: r), let http = reply as? HTTPURLResponse else { return [] }
            if http.statusCode == 403, let t = http.value(forHTTPHeaderField: "x-csrf-token") {
                await Token.shared.set(t)
                continue
            }
            return http.statusCode == 200 ? Parse.itemDetails(data) : []
        }
        return []
    }

    // the words roblox offers under a search to narrow it; none for most short searches
    static func topics(_ query: String, among items: [Item]) async -> [String] {
        guard !items.isEmpty, let body = try? JSONSerialization.data(withJSONObject: [
            "items": items.prefix(30).map { ["targetId": $0.id, "itemType": $0.bundle ? "Bundle" : "Asset"] as [String: Any] },
            "selectTopics": [String](), "inputQuery": query, "maxResult": 20, "genderType": 0] as [String: Any]) else { return [] }
        for _ in 0..<2 {
            var r = URLRequest(url: URL(string: "https://catalog.roblox.com/v1/topic/get-topics")!, timeoutInterval: 15)
            r.httpMethod = "POST"
            r.httpBody = body
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.setValue(await Token.shared.value, forHTTPHeaderField: "x-csrf-token")
            guard let (data, reply) = try? await URLSession.shared.data(for: r), let http = reply as? HTTPURLResponse else { return [] }
            if http.statusCode == 403, let t = http.value(forHTTPHeaderField: "x-csrf-token") {
                await Token.shared.set(t)
                continue
            }
            guard http.statusCode == 200, let d = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let rows = d["topics"] as? [[String: Any]] else { return [] }
            return rows.compactMap { $0["displayName"] as? String }
        }
        return []
    }

    static func recommended(for item: Item, bundleType: Int?) async -> [Item] {
        let u = item.bundle
            ? url("https://catalog.roblox.com/v2/recommendations/bundles", ["bundleTypeId": "\(bundleType ?? 1)", "contextBundleId": "\(item.id)", "numItems": "12"])
            : url("https://catalog.roblox.com/v2/recommendations/assets", ["assetTypeId": "\(item.kind ?? 8)", "contextAssetId": "\(item.id)", "numItems": "12"])
        guard let data = try? await fetch(u) else { return [] }
        let ids = Parse.recommendations(data).filter { $0 != item.id }
        let found = await itemDetails(ids.map { Item(id: $0, bundle: item.bundle, name: "", price: nil) }).map(\.item)
        return await withThumbs(found)
    }

    static func bigThumb(_ item: Item) async -> String? {
        if item.bundle {        // bundles come at 420 at most
            return await pictures("https://thumbnails.roblox.com/v1/bundles/thumbnails", ["bundleIds": "\(item.id)", "size": "420x420", "format": "Png"])[item.id]
        }
        return await pictures("https://thumbnails.roblox.com/v1/assets", ["assetIds": "\(item.id)", "size": "700x700", "format": "Png"])[item.id]
    }

    private static func pictures(_ base: String, _ query: [String: String]) async -> [Int64: String] {
        guard query.values.allSatisfy({ !$0.isEmpty }) else { return [:] }
        var found: [Int64: String] = [:]
        for round in 0..<2 {
            guard let data = try? await fetch(url(base, query)) else { break }
            found.merge(Parse.images(data)) { $1 }
            guard Parse.pending(data), round == 0 else { break }
            try? await Task.sleep(for: .seconds(1.5))
        }
        return found
    }

    static func itemInfo(_ item: Item) async -> ItemInfo? {
        guard !item.bundle, let data = try? await fetch(URL(string: "https://economy.roblox.com/v2/assets/\(item.id)/details")!) else { return nil }
        return Parse.itemInfo(data)
    }

    // MARK: Games

    static func games(_ query: String) async throws -> [Game] {
        let data = try await fetch(url("https://apis.roblox.com/search-api/omni-search",
                                       ["searchQuery": query, "sessionId": UUID().uuidString, "pageType": "all"]))
        return await complete(Array(Parse.games(data).prefix(20)))
    }

    struct Someone {
        var person: Parse.Person?
        var friends: Int?, followers: Int?, following: Int?
        var picture: String?
        var wearing: [Item] = []
        var favorites: [Game] = []
    }

    static func someone(_ id: Int64) async -> Someone {
        @Sendable func count(_ kind: String) async -> Int? {
            for attempt in 0..<2 {
                if attempt > 0 { try? await Task.sleep(for: .seconds(1.5)) }
                if let d = try? await fetch(URL(string: "https://friends.roblox.com/v1/users/\(id)/\(kind)/count")!), let n = Parse.count(d) { return n }
            }
            return nil
        }
        async let person = (try? await fetch(URL(string: "https://users.roblox.com/v1/users/\(id)")!)).flatMap(Parse.person)
        async let friends = count("friends")
        async let followers = count("followers")
        async let following = count("followings")
        async let picture = pictures("https://thumbnails.roblox.com/v1/users/avatar", ["userIds": "\(id)", "size": "720x720", "format": "Png"])[id]
        async let worn = try? wearing(id)
        async let favs = (try? await fetch(url("https://games.roblox.com/v2/users/\(id)/favorite/games", ["limit": "10"]))).map(Parse.favorites) ?? []
        let favorites = await complete(await favs)
        return await Someone(person: person, friends: friends, followers: followers, following: following, picture: picture,
                             wearing: worn ?? [], favorites: favorites)
    }

    struct More {
        var friends: [(user: Parse.User, face: String?)] = []
        var communities: [Parse.Community] = []
        var groupIcons: [Int64: String] = [:]
        var badges: [Parse.Badge] = []
        var creations: [Game] = []
    }

    static func moreOf(_ id: Int64) async -> More {
        async let friendData = try? fetch(URL(string: "https://friends.roblox.com/v1/users/\(id)/friends")!)
        async let groupData = try? fetch(URL(string: "https://groups.roblox.com/v2/users/\(id)/groups/roles")!)
        async let badgeData = try? fetch(URL(string: service + "/badges/\(id)")!)
        async let gameData = try? fetch(url("https://games.roblox.com/v2/users/\(id)/games", ["limit": "10"]))
        var more = More()
        let ids = Array((await friendData).map(Parse.friendIds)?.prefix(10) ?? [])
        if !ids.isEmpty, let body = try? JSONSerialization.data(withJSONObject: ["userIds": ids, "excludeBannedUsers": true]),
           let named = try? await fetch(URL(string: "https://users.roblox.com/v1/users")!, post: body) {
            let users = Parse.users(named), faces = await headshots(users.map(\.id))
            more.friends = ids.compactMap { i in users.first { $0.id == i }.map { ($0, faces[$0.id]) } }
        }
        more.communities = Array((await groupData).map(Parse.communities)?.prefix(10) ?? [])
        if !more.communities.isEmpty {
            more.groupIcons = await pictures("https://thumbnails.roblox.com/v1/groups/icons",
                                             ["groupIds": list(more.communities.map(\.id)), "size": "150x150", "format": "Png"])
        }
        more.badges = (await badgeData).map(Parse.badges) ?? []
        more.creations = await complete((await gameData).map(Parse.favorites) ?? [])
        return more
    }

    static func complete(_ games: [Game]) async -> [Game] {
        guard !games.isEmpty else { return [] }
        let ids = games.map(\.id)
        async let shots = gamePictures(ids)
        async let voted = try? fetch(url("https://games.roblox.com/v1/games/votes", ["universeIds": list(ids)]))
        let (p, v) = await (shots, voted)
        let ratings = v.map(Parse.votes) ?? [:]
        return games.map { var g = $0; g.icon = p.icons[g.id] ?? g.icon; g.wide = p.wide[g.id] ?? g.wide; g.rating = ratings[g.id] ?? g.rating; return g }
    }

    static func gamePictures(_ ids: [Int64]) async -> (icons: [Int64: String], wide: [Int64: String]) {
        guard !ids.isEmpty else { return ([:], [:]) }
        async let icons = pictures("https://thumbnails.roblox.com/v1/games/icons", ["universeIds": list(ids), "size": "512x512", "format": "Png"])
        var wide: [Int64: String] = [:]
        for chunk in stride(from: 0, to: ids.count, by: 50).map({ Array(ids[$0..<min($0 + 50, ids.count)]) }) {
            let u = url("https://thumbnails.roblox.com/v1/games/multiget/thumbnails",
                        ["universeIds": list(chunk), "countPerUniverse": "1", "size": "768x432", "format": "Png"])
            if let data = try? await fetch(u) { wide.merge(Parse.wideThumbs(data)) { $1 } }
        }
        return (await icons, wide)
    }

    static func playing(_ ids: [Int64]) async -> [Int64: Int]? {
        guard let data = try? await fetch(url("https://games.roblox.com/v1/games", ["universeIds": list(ids)])) else { return nil }
        return Parse.playing(data)
    }

    static func gameInfo(_ universe: Int64) async -> GameInfo? {
        guard let data = try? await fetch(url("https://games.roblox.com/v1/games", ["universeIds": "\(universe)"])) else { return nil }
        return Parse.gameInfo(data)
    }

    static func maturity(_ universe: Int64) async -> String? {
        let body = Data(#"{"universeId":"\#(universe)"}"#.utf8)
        guard let data = try? await fetch(URL(string: "https://apis.roblox.com/experience-guidelines-api/experience-guidelines/get-age-recommendation")!,
                                          post: body) else { return nil }
        return Parse.maturity(data)
    }

    static func events(_ universe: Int64) async -> (events: [GameEvent], pictures: [Int64: String]) {
        guard let data = try? await fetch(url("https://apis.roblox.com/virtual-events/v1/universes/\(universe)/virtual-events", ["limit": "10"]))
        else { return ([], [:]) }
        let events = Parse.events(data)
        let ids = events.compactMap(\.media)
        guard !ids.isEmpty else { return (events, [:]) }
        return (events, await pictures("https://thumbnails.roblox.com/v1/assets", ["assetIds": list(ids), "size": "768x432", "format": "Png"]))
    }

    static func plusBackgrounds() async -> [Item] {
        let u = url("https://catalog.roblox.com/v2/search/items/details",
                    ["taxonomy": "ijFKKMZq6jV4gkJQC4v7L1", "creatorName": "Roblox", "includeNotForSale": "true", "limit": "120"])
        guard let data = try? await fetch(u) else { return [] }
        return await withThumbs(Parse.plusBackgrounds(data))
    }

    struct GameMore {
        var passes: [GamePass] = []
        var passIcons: [Int64: String] = [:]
        var also: [Game] = []
        var social: [SocialLink] = []
        var voice: Bool?
        var camera: Bool?
    }

    static func gameMore(_ universe: Int64) async -> GameMore {
        async let passData = try? fetch(url("https://apis.roblox.com/game-passes/v1/universes/\(universe)/game-passes", ["passView": "Full", "pageSize": "10"]))
        async let alsoData = try? fetch(url("https://games.roblox.com/v1/games/recommendations/game/\(universe)", ["maxRows": "10"]))
        async let extraData = try? fetch(URL(string: service + "/game/\(universe)")!)
        var more = GameMore()
        more.passes = (await passData).map(Parse.gamePasses) ?? []
        if !more.passes.isEmpty {
            more.passIcons = await pictures("https://thumbnails.roblox.com/v1/game-passes",
                                            ["gamePassIds": list(more.passes.map(\.id)), "size": "150x150", "format": "Png"])
        }
        more.also = await complete((await alsoData).map(Parse.alsoJoin) ?? [])
        if let x = (await extraData).flatMap(Parse.gameExtras) { (more.social, more.voice, more.camera) = (x.social, x.voice, x.camera) }
        return more
    }

    static func slides(_ universe: Int64) async -> [String] {
        let u = url("https://thumbnails.roblox.com/v1/games/multiget/thumbnails",
                    ["universeIds": "\(universe)", "countPerUniverse": "10", "size": "768x432", "format": "Png"])
        guard let data = try? await fetch(u) else { return [] }
        return Parse.slides(data)
    }

    static func home() async throws -> [(title: String, games: [Game])] {
        let sorts = Parse.sorts(try await fetch(url("https://apis.roblox.com/explore-api/v1/get-sorts", ["sessionId": UUID().uuidString])))
        let wide = await gamePictures(Array(Set(sorts.flatMap { $0.games.prefix(12).map(\.id) }))).wide
        return sorts.map { s in (s.title, s.games.prefix(12).map { var g = $0; g.wide = wide[g.id]; return g }) }
    }
}

actor Token {
    static let shared = Token()
    private(set) var value = ""
    func set(_ v: String) { value = v }
}
