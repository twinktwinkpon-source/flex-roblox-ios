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
