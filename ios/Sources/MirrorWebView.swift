import SwiftUI
import WebKit

/// Full-bleed WKWebView pointed at the mirrored Roblox site. The site itself is the genuine
/// roblox.com app; the mirror only feeds it our data.
struct MirrorWebView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []

        let prefs = WKWebpagePreferences()
        prefs.allowsContentJavaScript = true
        config.defaultWebpagePreferences = prefs

        let web = WKWebView(frame: .zero, configuration: config)
        // Roblox serves a stripped mobile page ("Open Roblox app") to phone browsers; ask for the
        // desktop build instead so the real editor renders inside the app.
        web.customUserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36"
        web.configuration.applicationNameForUserAgent = "Chrome/122.0.0.0"
        web.scrollView.minimumZoomScale = 0.45
        web.scrollView.maximumZoomScale = 2.0
        web.allowsBackForwardNavigationGestures = true
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.isOpaque = false
        web.backgroundColor = .black
        web.load(URLRequest(url: url))
        context.coordinator.web = web

        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        if web.url?.absoluteString != url.absoluteString, web.url == nil {
            web.load(URLRequest(url: url))
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        weak var web: WKWebView?
    }
}
