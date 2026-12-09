import Combine
import SwiftUI
import UIKit

extension Notification.Name {
    /// A tap on one of the web page's Robux entry points ("Buy Robux"). The shell cannot finish
    /// a browser purchase, so RootView answers this by selecting the native Robux tab, and the
    /// wallet reloads the balance the mirror holds.
    static let flexOpenRobux = Notification.Name("flexOpenRobux")

    /// The native Robux screen wrote a new balance to the mirror. The web pages print that balance
    /// in the site header, so every loader has to be told that its copy is stale.
    static let flexBalanceChanged = Notification.Name("flexBalanceChanged")
}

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
            // The colour scheme is per-tab inside RootView: the web tabs are light pages with a
            // dark status bar, the Robux tab is dark. A scheme pinned here would flatten that.
            RootView()
        }
    }

    static func applyTabBarAppearance() {
        // The bar follows the tab, the way the app's own bar follows the theme: the three web
        // tabs are light pages (`preferredColorScheme(.light)`), so a permanently dark bar read
        // as a black strip bolted under a website; the Robux screen is dark and keeps it dark.
        // A dynamic colour resolves against the view's trait collection, which inherits the
        // window's override — one appearance object, two correct looks.
        let bar = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.094, green: 0.102, blue: 0.110, alpha: 1.0)
                : UIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
        }
        let accent = UIColor(red: 0.0, green: 0.64, blue: 1.0, alpha: 1.0)
        let idle = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(white: 1.0, alpha: 0.45)
                : UIColor(white: 0.38, alpha: 1.0)
        }
        let hairline = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(white: 1.0, alpha: 0.10)
                : UIColor(white: 0.0, alpha: 0.12)
        }

        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = bar
        appearance.shadowColor = hairline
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

/// The app is a shell around Roblox's own web app. Home, Marketplace, Avatar and Profile are the
/// real roblox.com surfaces served by the mirror — repainting them natively was rejected: the point
/// is the genuine interface, not an imitation. Only Robux stays native, because no mirror route
/// serves it (`POST /larp/balance` is the only way to change the number).
struct RootView: View {
    @State private var tab = 0
    @State private var splashDone = false
    /// Bumped after the native Robux screen changes the mirror's balance, so the web pages that
    /// print it in their header reload instead of showing the old number.
    @State private var webEpoch = 0
    /// When the app last went to the background (see the scenePhase handler in `body`).
    @State private var leftAt: Date?
    /// The app is a shell around Roblox's own web app: returning to it has to re-read the mirror.
    @Environment(\.scenePhase) private var scenePhase

    let base = URL(string: ProcessInfo.processInfo.environment["FLEX_BASE"] ?? "http://94.156.114.31")!

    /// The site's own header, sampled from the live page (`rgb(247,247,248)`). The web view is
    /// laid out inside the safe area, so this is what shows behind the clock: painting the strip
    /// the header's own colour makes the page read as if it starts at the very top of the screen,
    /// with dark status-bar text on it — not a black band above a white page.
    private static let headerTint = Color(red: 247.0 / 255.0, green: 247.0 / 255.0, blue: 248.0 / 255.0)

    /// Light pages want dark status-bar glyphs; the Robux screen and the splash are dark.
    private var usesLightChrome: Bool { splashDone && tab != 3 }

    var body: some View {
        ZStack {
            tabs
            if !splashDone {
                SplashOverlay { splashDone = true }
                    .zIndex(10)
            }
        }
        .background(usesLightChrome ? RootView.headerTint : Color.black)
        .preferredColorScheme(usesLightChrome ? .light : .dark)
        // "Buy Robux" anywhere in the web tabs lands on the native Robux screen.
        .onReceive(NotificationCenter.default.publisher(for: .flexOpenRobux)) { _ in
            tab = 3
        }
        .onReceive(NotificationCenter.default.publisher(for: .flexBalanceChanged)) { _ in
            webEpoch &+= 1
        }
        // A WebView tab keeps the document it was loaded with — an old larp-nav.js, an old
        // "Currently Wearing" payload, an old avatar render — for as long as the app lives, so a
        // fix that is live on the mirror still reads as "не сработало на живом клиенте" until the
        // app is force-quit. Coming back to a shell that spent more than 20 s in the background
        // reloads the web tabs, which is when a deploy actually lands on the phone.
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                if let left = leftAt, Date().timeIntervalSince(left) > 20 { webEpoch &+= 1 }
                leftAt = nil
            } else if phase == .background {
                leftAt = Date()
            }
        }
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            page("home")
                .tabItem { Label("Home", systemImage: "house.fill") }
                .tag(0)

            // A shopping bag, not a grid: the grid glyph read as "apps" in the bar, and the
            // Roblox app's Marketplace tab is a store.
            //
            // `Category=1` is the store's own default shelf. Bare /catalog opens on the search
            // field with an empty query, and the page then sits on its skeleton grid forever —
            // measured on the mobile page: 7567 px of grey placeholder cards, zero item names
            // (the text was one ARIA status line). The real app's Marketplace opens on items, so
            // the tab asks for the featured shelf: 8268 px, real tiles with names and prices.
            page("catalog?Category=1")
                .tabItem { Label("Marketplace", systemImage: "bag.fill") }
                .tag(1)

            // The account's own avatar page (3D render, Currently Wearing, badges) is the only
            // mobile avatar surface, so the Аватар tab is that page — the avatar the app is
            // showing, not a repainted imitation. It used to ask for the desktop profile because
            // the mobile template mounts from /js/utilities/bundleVerifier.js and the mirror
            // answered 403 for it; that file answers 200 now and the phone layout fills in —
            // measured on /users/profile at 390x844 with the mobile UA: 1073 px, "Currently
            // Wearing", six worn items and the badge strip, so the tab is a phone screen again
            // instead of a desktop column shrunk into the width.
            page("users/profile")
                .tabItem { Label("Avatar", systemImage: "person.fill") }
                .tag(2)

            WalletView(base: base)
                .tabItem {
                    Label {
                        Text("Robux")
                    } icon: {
                        Image(uiImage: TabIcon.robux()).renderingMode(.template)
                    }
                }
                .tag(3)
        }
        .accentColor(Color(red: 0.0, green: 0.64, blue: 1.0))
    }

    /// Full bleed inside the app chrome: the page owns every pixel between the status bar and the
    /// opaque tab bar, so nothing of it is hidden behind either. The bed is the header tint, not
    /// black: a black bed flashes between the tab bar and a white page while the document loads.
    private func page(_ route: String, ua: String = MirrorWebView.mobileUserAgent) -> some View {
        MirrorWebView(url: RootView.url(route, base: base), epoch: webEpoch, userAgent: ua)
            .background(RootView.headerTint)
    }

    /// `appendingPathComponent` percent-escapes the question mark, so a route that carries a
    /// query (`catalog?Category=1`) has to be resolved against the origin instead — otherwise the
    /// request goes out as `/catalog%3FCategory=1` and the store answers its not-found page.
    static func url(_ route: String, base: URL) -> URL {
        guard route.contains("?") else { return base.appendingPathComponent(route) }
        let origin = base.absoluteString.hasSuffix("/")
            ? String(base.absoluteString.dropLast())
            : base.absoluteString
        return URL(string: origin + "/" + route) ?? base.appendingPathComponent(route)
    }
}
