import Foundation
import SalBloxKit

/// The account the larp actually lives on.
///
/// The FLEX mirror on the VPS is that account: it owns the Robux wallet (`balance.json`), the
/// purchase ledger (`purchases.json`) and the worn set (`worn.json`). Until now this app kept all
/// three to itself — a buy here moved a number in `profile.json` and the mirror's own pages, its
/// currency endpoint and its Avatar Editor never heard about it. These calls are the whole bridge,
/// and they are the mirror's own routes, not invented ones:
///
/// * `GET  /larp/balance`                                   → `{"robux": N}` (what the pages show)
/// * `POST /rbxapi/marketplace-sales/v1/item/<id>/purchase-item`   (a normal asset)
/// * `POST /rbxapi/marketplace-sales/v1/item/<id>/purchase-resale` (a limited, from a reseller)
/// * `POST /larp/wear` `{"id": <asset>}`                     → puts it in the worn set
///
/// Both purchase routes answer locally (the cookie on the mirror owns no Robux, so the real ones
/// answer "InsufficientBalance"): the mirror records the ledger row, takes the price off the wallet
/// and hands the asset back to the Avatar Editor through `avatar-inventory` and `is-owned`.
enum Mirror {
    static let base = Bundle.main.object(forInfoDictionaryKey: "MirrorAPI") as? String
        ?? "http://94.156.114.31:8091"

    private static func send(_ path: String, method: String = "GET", body: [String: Any]? = nil,
                             timeout: TimeInterval = 8) async -> (Int, Data)? {
        guard let url = URL(string: base + path) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = timeout
        req.cachePolicy = .reloadIgnoringLocalCacheData
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "content-type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              let http = response as? HTTPURLResponse else { return nil }
        return (http.statusCode, data)
    }

    /// The balance the mirror reports. nil = the mirror is not reachable, and the local wallet
    /// keeps standing on its own (the larp has to survive its own VPS being down).
    static func balance() async -> Int? {
        guard let (code, data) = await send("/larp/balance"), code == 200,
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let robux = json["robux"] as? NSNumber else { return nil }
        return robux.intValue
    }

    /// Buy the item on the account. Returns the balance the mirror reports *after* the purchase —
    /// the deducted one — or nil when the purchase was not acknowledged.
    static func purchase(_ item: Item, wear: Bool) async -> Int? {
        let price = max(item.price ?? 0, 0)
        let resale = item.limited == true
        let path = "/rbxapi/marketplace-sales/v1/item/\(item.id)/" + (resale ? "purchase-resale" : "purchase-item")
        var body: [String: Any] = [
            "expectedPrice": price,
            "expectedCurrency": 1,
            "expectedSellerId": 1,
            // The mirror reads the asset out of the body when the referer has no /catalog/<id>/<name>,
            // which is exactly the case for a native client: without this the ledger row would carry
            // `assetId: null` and the wardrobe would never see the item.
            "assetId": item.id,
        ]
        if resale { body["collectibleItemId"] = String(item.id) }
        guard let (code, _) = await send(path, method: "POST", body: body), code == 200 else { return nil }
        if wear { _ = await send("/larp/wear", method: "POST", body: ["id": item.id]) }
        return await balance()
    }
}
