import SwiftUI
import UIKit
import WebKit

/// The genuine roblox.com UI, served by the mirror, with every browser affordance removed:
/// no address bar (a WKWebView never had one), no text selection, no long-press callout, no
/// link preview, no rubber-band overscroll, no visible scrollbar. Swipe from either edge still
/// goes back and forward through history, the way the app's own navigation feels.
struct MirrorWebView: UIViewRepresentable {
    let url: URL

    /// Desktop Chrome UA. roblox.com answers a phone UA with "Open the Roblox app" and a stripped
    /// page; the desktop build keeps the real site — and the mirror's shim keeps its API calls
    /// pointed at the mirror.
    /// This exact string is the one that already served the mirror without the banner.
    static let desktopUserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
        + "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36"

    /// Runs in every frame: block selection/callout natively, but leave form fields usable.
    static let appShellScript = """
    (function () {
      if (window.__flexAppShell) { return; }
      window.__flexAppShell = true;

      var style = document.createElement('style');
      style.setAttribute('data-flex-app-shell', '1');
      style.textContent = ''
        + '*{-webkit-user-select:none!important;-webkit-touch-callout:none!important;}'
        + 'input,textarea,select,[contenteditable="true"]{-webkit-user-select:text!important;'
        + '-webkit-touch-callout:default!important;}'
        + '::-webkit-scrollbar{width:0!important;height:0!important;}';
      (document.head || document.documentElement).appendChild(style);

      document.addEventListener('contextmenu', function (e) { e.preventDefault(); }, true);
      document.addEventListener('dragstart', function (e) { e.preventDefault(); }, true);
      document.addEventListener('selectstart', function (e) {
        var t = e.target;
        var tag = t && t.tagName ? t.tagName : '';
        if (tag !== 'INPUT' && tag !== 'TEXTAREA') { e.preventDefault(); }
      }, true);
    })();
    """

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .default()

        let prefs = WKWebpagePreferences()
        prefs.allowsContentJavaScript = true
        config.defaultWebpagePreferences = prefs

        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: MirrorWebView.appShellScript,
                                              injectionTime: .atDocumentEnd,
                                              forMainFrameOnly: false))
        config.userContentController = controller

        let web = WKWebView(frame: .zero, configuration: config)
        web.customUserAgent = MirrorWebView.desktopUserAgent
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator

        // Navigation gestures + no browser chrome.
        web.allowsBackForwardNavigationGestures = true
        web.allowsLinkPreview = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.showsVerticalScrollIndicator = false
        web.scrollView.showsHorizontalScrollIndicator = false
        web.scrollView.minimumZoomScale = 0.5
        web.scrollView.maximumZoomScale = 2.0
        web.scrollView.keyboardDismissMode = .onDrag

        // Pull to refresh keeps the page current without a reload button in the chrome.
        let refresh = UIRefreshControl()
        refresh.tintColor = UIColor(white: 1.0, alpha: 0.55)
        refresh.addTarget(context.coordinator,
                          action: #selector(Coordinator.pullToRefresh(_:)),
                          for: .valueChanged)
        web.scrollView.refreshControl = refresh

        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.backgroundColor = .black
        web.load(URLRequest(url: url))
        context.coordinator.web = web

        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        // Only the very first appearance needs a load; after that the page owns its own history
        // and a tab switch must not throw the user back to the top.
        if web.url == nil, !web.isLoading {
            web.load(URLRequest(url: url))
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        weak var web: WKWebView?

        /// Roblox opens most tiles with target="_blank"; without this the tap would silently do
        /// nothing inside a WKWebView. Keep the navigation in the same page instead.
        func webView(_ webView: WKWebView,
                     createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction,
                     windowFeatures: WKWindowFeatures) -> WKWebView? {
            if navigationAction.targetFrame == nil {
                webView.load(navigationAction.request)
            }
            return nil
        }

        func webView(_ webView: WKWebView,
                     contextMenuConfigurationForElement elementInfo: WKContextMenuElementInfo,
                     completionHandler: @escaping (UIContextMenuConfiguration?) -> Void) {
            completionHandler(nil)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            webView.scrollView.refreshControl?.endRefreshing()
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            webView.scrollView.refreshControl?.endRefreshing()
        }

        func webView(_ webView: WKWebView,
                     didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: Error) {
            webView.scrollView.refreshControl?.endRefreshing()
        }

        @objc func pullToRefresh(_ sender: UIRefreshControl) {
            web?.reload()
        }
    }
}

/// Robux coin for the tab bar: a hexagon with the mark inside, drawn at runtime so the bar needs
/// no image assets and the glyph tints with the bar like a system symbol.
enum TabIcon {
    static func robux(size: CGFloat = 27) -> UIImage {
        let bounds = CGSize(width: size, height: size)
        let image = UIGraphicsImageRenderer(size: bounds).image { _ in
            let rect = CGRect(x: 1.6, y: 1.6, width: size - 3.2, height: size - 3.2)
            let center = CGPoint(x: rect.midX, y: rect.midY)
            let radius = rect.width / 2

            let hex = UIBezierPath()
            for i in 0..<6 {
                let angle = CGFloat(i) * CGFloat.pi / 3 - CGFloat.pi / 2
                let point = CGPoint(x: center.x + radius * cos(angle),
                                    y: center.y + radius * sin(angle))
                if i == 0 { hex.move(to: point) } else { hex.addLine(to: point) }
            }
            hex.close()
            hex.lineWidth = size * 0.085
            hex.lineJoinStyle = .round
            UIColor.black.setStroke()
            hex.stroke()

            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: size * 0.5, weight: .heavy),
                .foregroundColor: UIColor.black
            ]
            let mark = "R" as NSString
            let markSize = mark.size(withAttributes: attrs)
            mark.draw(at: CGPoint(x: center.x - markSize.width / 2,
                                  y: center.y - markSize.height / 2),
                      withAttributes: attrs)
        }
        return image.withRenderingMode(.alwaysTemplate)
    }
}
