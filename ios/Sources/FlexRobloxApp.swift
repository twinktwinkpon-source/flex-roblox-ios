import SwiftUI
import WebKit

@main
struct FlexRobloxApp: App {
    init() {
        // Opaque tab bar, no glass on iOS 26.
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = UIColor(white: 0.07, alpha: 1)
        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
    }

    var body: some Scene {
        WindowGroup {
            RootView().preferredColorScheme(.dark)
        }
    }
}

struct RootView: View {
    @State private var tab = 0
    let base = URL(string: "http://94.156.114.31")!

    var body: some View {
        TabView(selection: $tab) {
            RobloxWeb(path: "", tag: 0, label: "Home", icon: "house.fill")
            RobloxWeb(path: "/catalog", tag: 1, label: "Marketplace", icon: "square.grid.2x2.fill")
            RobloxWeb(path: "/my/avatar", tag: 2, label: "Avatar", icon: "person.crop.circle.fill")
            RobloxWeb(path: "/users/11934909547/profile", tag: 3, label: "Profile", icon: "person.text.rectangle")
        }
        .accentColor(Color(red: 0, green: 0.64, blue: 1))
    }

    private func RobloxWeb(path: String, tag: Int, label: String, icon: String) -> some View {
        RobloxWebView(url: URL(string: path, relativeTo: base)!)
            .tabItem { Label(label, systemImage: icon) }
            .tag(tag)
    }
}

/// The genuine roblox.com front end, served by our mirror, driven by the real session cookie.
struct RobloxWebView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.applicationNameForUserAgent = "Version/17.0 Mobile/15E148 Safari/604.1"
        config.userContentController.addUserScript(WKUserScript(source: Self.hideBanners, injectionTime: .atDocumentEnd, forMainFrameOnly: false))

        let web = WKWebView(frame: .zero, configuration: config)
        web.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.allowsBackForwardNavigationGestures = true
        web.isOpaque = false
        web.backgroundColor = .black
        web.load(URLRequest(url: url))

        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        if web.url == nil { web.load(URLRequest(url: url)) }
    }

    /// Hide the "open the app" nag, the cookie banner and the footer so the page reads as the app.
    private static let hideBanners = """
    (function () {
      var css = 'a[href*="app.roblox.com"], [class*="openInApp"], [class*="OpenInApp"], [class*="cookie"], [id*="cookie"], footer { display: none !important; }';
      var style = document.createElement('style'); style.textContent = css; document.head.appendChild(style);
      document.querySelectorAll('a,div,span').forEach(function (n) {
        if (/open roblox app|get the app/i.test(n.textContent || '') && (n.children.length < 3)) { n.style.display = 'none'; }
      });
    })();
    """
}

extension Notification.Name {
    static let flexOpenRobux = Notification.Name("flexOpenRobux")
    static let flexBalanceChanged = Notification.Name("flexBalanceChanged")
}
