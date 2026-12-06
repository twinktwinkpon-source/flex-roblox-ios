import SwiftUI

@main
struct FlexRobloxApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
        }
    }
}

struct RootView: View {
    @State private var tab = 0
    let base = URL(string: ProcessInfo.processInfo.environment["FLEX_BASE"] ?? "http://94.156.114.31")!

    var body: some View {
        TabView(selection: $tab) {
            MirrorWebView(url: base.appendingPathComponent("charts"))
                .tabItem { Label("Home", systemImage: "house.fill") }
                .tag(0)

            MirrorWebView(url: base.appendingPathComponent("catalog"))
                .tabItem { Label("Marketplace", systemImage: "square.grid.2x2.fill") }
                .tag(1)

            MirrorWebView(url: base.appendingPathComponent("users/11934909547/profile"))
                .tabItem { Label("Avatar", systemImage: "person.crop.circle") }
                .tag(2)

            WardrobeView(base: base)
                .tabItem { Label("Гардероб", systemImage: "tshirt.fill") }
                .tag(3)

            WalletView(base: base)
                .tabItem { Label("Robux", systemImage: "dollarsign.circle.fill") }
                .tag(4)
        }
        .accentColor(Color(red: 0.0, green: 0.64, blue: 1.0))
    }
}
