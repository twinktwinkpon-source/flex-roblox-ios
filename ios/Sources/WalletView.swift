import SwiftUI

/// Native Robux control: writes the balance the mirror hands to the Roblox UI.
struct WalletView: View {
    let base: URL
    @State private var text = ""
    @State private var status = ""
    @State private var current: Double = 0

    private let blue = Color(red: 0.0, green: 0.64, blue: 1.0)

    var body: some View {
        NavigationView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Robux")
                    .font(.system(size: 34, weight: .heavy, design: .rounded))

                Text(NumberFormatter.localizedString(from: NSNumber(value: current), number: .decimal))
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .foregroundColor(blue)

                TextField("Например 500000000", text: $text)
                    .keyboardType(.numberPad)
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .padding(14)
                    .background(Color(white: 0.11))
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                Button(action: apply) {
                    Text("Применить")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(blue)
                        .foregroundColor(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                Text(status).font(.footnote).foregroundColor(.secondary)
                Spacer()
            }
            .padding(22)
            .navigationBarHidden(true)
            .task { await load() }
        }
    }

    private func load() async {
        guard let url = URL(string: "/larp/balance", relativeTo: base) else { return }
        guard let (data, _) = try? await URLSession.shared.data(from: url) else { return }
        struct Payload: Decodable { let robux: Double }
        if let p = try? JSONDecoder().decode(Payload.self, from: data) {
            current = p.robux
            status = "Сейчас в приложении: \(Int(p.robux).formatted())"
        }
    }

    private func apply() {
        guard let value = Double(text), value >= 0 else { status = "Введите число"; return }
        guard let url = URL(string: "/larp/balance", relativeTo: base) else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["robux": value])
        URLSession.shared.dataTask(with: req) { data, _, _ in
            DispatchQueue.main.async {
                struct Payload: Decodable { let robux: Double?; let ok: Bool? }
                if let d = data, let p = try? JSONDecoder().decode(Payload.self, from: d), p.ok == true {
                    current = p.robux ?? value
                    status = "Готово — обнови гардероб в приложении"
                } else {
                    status = "Не получилось, попробуй ещё"
                }
            }
        }.resume()
    }
}
