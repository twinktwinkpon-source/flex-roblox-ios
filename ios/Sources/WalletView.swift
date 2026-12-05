import SwiftUI

/// Native wallet + item shop. Reads the same catalogue the mirror serves and keeps the balance
/// on-device, so the client can set any number and buy any limited.
struct WalletView: View {
    let base: URL
    @AppStorage("flex.robux") private var robux: Double = 250_000
    @AppStorage("flex.editing") private var editing: String = "250000"
    @State private var items: [Item] = []
    @State private var owned: [Int] = []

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
                                    guard !owned.contains(item.id), robux >= Double(item.price) else { return }
                                    robux -= Double(item.price)
                                    owned.append(item.id)
                                    UserDefaults.standard.set(owned, forKey: "flex.owned")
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
        guard let url = URL(string: "/larp-api/catalog", relativeTo: base) else { return }
        guard let (data, _) = try? await URLSession.shared.data(from: url) else { return }
        struct Payload: Decodable { let items: [Item] }
        if let payload = try? JSONDecoder().decode(Payload.self, from: data) {
            items = payload.items
        }
    }
}
