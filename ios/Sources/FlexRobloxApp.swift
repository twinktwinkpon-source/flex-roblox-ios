import SwiftUI
import UIKit

@main
struct FlexRobloxApp: App {
    init() {
        // iOS 26 paints the tab bar with Liquid Glass and ignores a plain background colour
        // until the appearance proxy is set. Opaque bar, dark, always — the way the Roblox
        // app's own tab bar looks.
        FlexRobloxApp.applyTabBarAppearance()

        // Catalog pages pull 30 covers at a time; AsyncImage goes through URLSession.shared,
        // which uses URLCache.shared. Without this every screen re-downloads the same art.
        URLCache.shared = URLCache(memoryCapacity: 64 * 1024 * 1024,
                                   diskCapacity: 512 * 1024 * 1024,
                                   diskPath: "flex-image-cache")
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
        }
    }

    static func applyTabBarAppearance() {
        let bar = UIColor(red: 0.094, green: 0.102, blue: 0.110, alpha: 1.0)
        let accent = UIColor(red: 0.0, green: 0.64, blue: 1.0, alpha: 1.0)
        let idle = UIColor(white: 1.0, alpha: 0.45)

        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = bar
        appearance.shadowColor = UIColor(white: 1.0, alpha: 0.10)
        appearance.backgroundEffect = nil

        for item in [appearance.stackedLayoutAppearance,
                     appearance.inlineLayoutAppearance,
                     appearance.compactInlineLayoutAppearance] {
            item.normal.iconColor = idle
            item.normal.titleTextAttributes = [.foregroundColor: idle]
            item.selected.iconColor = accent
            item.selected.titleTextAttributes = [.foregroundColor: accent]
            item.normal.badgeBackgroundColor = accent
        }

        let tabBar = UITabBar.appearance()
        tabBar.isTranslucent = false
        tabBar.isOpaque = true
        tabBar.barTintColor = bar
        tabBar.tintColor = accent
        tabBar.unselectedItemTintColor = idle
        tabBar.standardAppearance = appearance
        tabBar.scrollEdgeAppearance = appearance
    }
}

struct RootView: View {
    @State private var tab = 0
    @State private var wardrobeFilter = "Все"
    @State private var splashDone = false
    @State private var showProfile = false
    let base = URL(string: ProcessInfo.processInfo.environment["FLEX_BASE"] ?? "http://94.156.114.31")!

    var body: some View {
        ZStack {
            tabs
            if !splashDone {
                SplashOverlay { splashDone = true }
                    .zIndex(10)
            }
        }
        .fullScreenCover(isPresented: $showProfile) {
            ProfileView(
                base: base,
                openWardrobe: { category in
                    wardrobeFilter = category
                    tab = 3
                    showProfile = false
                },
                openMarket: {
                    tab = 1
                    showProfile = false
                },
                openRobux: {
                    tab = 4
                    showProfile = false
                },
                openAvatar: {
                    tab = 2
                    showProfile = false
                }
            )
            .preferredColorScheme(.dark)
        }
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            NativeHomeView(base: base, openRobux: { tab = 4 }, openProfile: { showProfile = true })
                .tabItem { Label("Главная", systemImage: "house.fill") }
                .tag(0)

            NativeMarketplaceView(base: base) { tab = 4 }
                .tabItem { Label("Каталог", systemImage: "square.grid.2x2.fill") }
                .tag(1)

            NativeAvatarView(
                base: base,
                openWardrobe: { category in
                    wardrobeFilter = category
                    tab = 3
                },
                openMarket: { tab = 1 },
                openRobux: { tab = 4 },
                openProfile: { showProfile = true }
            )
            .tabItem { Label("Аватар", systemImage: "person.crop.circle") }
            .tag(2)

            WardrobeView(base: base, filter: $wardrobeFilter)
                .tabItem { Label("Гардероб", systemImage: "tshirt.fill") }
                .tag(3)

            WalletView(base: base)
                .tabItem { Label("Robux", systemImage: "dollarsign.circle.fill") }
                .tag(4)
        }
        .accentColor(Color(red: 0.0, green: 0.64, blue: 1.0))
    }
}
