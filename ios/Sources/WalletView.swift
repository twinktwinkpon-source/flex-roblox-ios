import SwiftUI

/// Native wallet + item shop. The catalogue and the balance both come from the mirror, so this tab
/// shows the same 99B+ number as the site header and a purchase here lands in the same ledger the
/// web pages read. The editable field stays, it just no longer survives a refresh.
struct WalletView: View {
    let base: URL
    @AppStorage("flex.robux") private var robux: Double = 0
    @AppStorage("flex.editing") private var editing: String = ""
    @State private var items: [Item] = []
    @State private var owned: [Int] = []

    private let userId = "11934909547"

    struct Item: Decodable, Identifiable {
        let id: Int
        let name: String
        let price: Int
        let image: String?
        let limited: Bool?
    }

    private let blue = Color(red: 0.0, green: 0.64, blue: 1.0)

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "cube.fill").foregroundColor(blue)
                    TextField("Robux", text: $editing)
                        .keyboardType(.numberPad)
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .onSubmit(apply)
                    Button("Set", action: apply).buttonStyle(.borderedProminent).tint(blue)
                }
                .padding()

                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        ForEach(items) { item in
                            VStack(spacing: 6) {
                                AsyncImage(url: item.image.flatMap(URL.init)) { img in
                                    img.resizable().scaledToFit()
                                } placeholder: {
                                    Color(white: 0.12)
                                }
                                .frame(height: 110)
                                .clipShape(RoundedRectangle(cornerRadius: 8))

                                Text(item.name).font(.caption).lineLimit(1)
                                Text("R$ \(item.price.formatted())")
                                    .font(.caption2).foregroundColor(.secondary)

                                Button(owned.contains(item.id) ? "Owned" : "Buy") {
                                    buy(item)
                                }
                                .font(.caption.bold())
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(owned.contains(item.id) ? Color(white: 0.22) : blue)
                                .foregroundColor(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .disabled(owned.contains(item.id))
                            }
                            .padding(8)
                            .background(Color(white: 0.11))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                    }
                    .padding(.horizontal)
                }
            }
            .navigationTitle("My Robux")
            .task { await load() }
        }
    }

    private func apply() {
        robux = Double(editing) ?? robux
    }

    private func load() async {
        owned = UserDefaults.standard.array(forKey: "flex.owned") as? [Int] ?? []
        await refreshBalance()
        guard let url = URL(string: "/larp-api/catalog", relativeTo: base) else { return }
        guard let (data, _) = try? await URLSession.shared.data(from: url) else { return }
        struct Payload: Decodable { let items: [Item] }
        if let payload = try? JSONDecoder().decode(Payload.self, from: data) {
            items = payload.items
        }
    }

    /// The mirror answers the currency call with the FLEX ledger balance (the same number the web
    /// header abbreviates to "99B+"), so the tab never disagrees with the site.
    private func refreshBalance() async {
        guard let url = URL(string: "/rbxeconomy/v1/users/\(userId)/currency", relativeTo: base) else { return }
        guard let (data, _) = try? await URLSession.shared.data(from: url) else { return }
        struct Payload: Decodable { let robux: Double }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: data) else { return }
        robux = payload.robux
        editing = String(Int(payload.robux))
    }

    private func buy(_ item: Item) {
        guard !owned.contains(item.id), robux >= Double(item.price),
              let url = URL(string: "/rbxapi/marketplace-sales/v1/item/\(item.id)/purchase-item", relativeTo: base)
        else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["assetId": item.id, "expectedPrice": item.price])
        URLSession.shared.dataTask(with: req) { _, resp, _ in
            guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return }
            DispatchQueue.main.async {
                if !owned.contains(item.id) { owned.append(item.id) }
                UserDefaults.standard.set(owned, forKey: "flex.owned")
                Task { await refreshBalance() }
            }
        }.resume()
    }
}
