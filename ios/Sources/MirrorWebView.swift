import SwiftUI
import UIKit
import WebKit

/// The genuine mobile roblox.com UI, served by the mirror, with every browser affordance
/// removed: no address bar (a WKWebView never had one), no text selection, no long-press
/// callout, no link preview, no rubber-band overscroll, no visible scrollbar. Swipe from
/// either edge still goes back and forward through history, the way the app's own
/// navigation feels.
///
/// The shell presents the site the way a phone sees it — iPhone Safari UA — because that is
/// the mobile interface the app is supposed to look like. The only things removed from that
/// document are the pieces a browser adds on top of the product: the "Open Roblox app"
/// upsell, the cookie consent overlay and the site footer.
struct MirrorWebView: UIViewRepresentable {
    let url: URL

    /// iPhone Safari. roblox.com answers this with its mobile layout — the same one the phone
    /// browser gets — instead of the desktop build, which reads as a website in a frame.
    static let mobileUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) "
        + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    /// Runs in every frame at document end, and again whenever the Next.js router paints new
    /// nodes: the cookie banner, the footer and the app upsell are hidden, the page is made
    /// non-selectable and the outer margins are dropped so the document owns the screen.
    /// Nothing else is touched — the page is still Roblox's own DOM and CSS.
    static let appShellScript = """
    (function () {
      if (window.__flexAppShell) { return; }
      window.__flexAppShell = true;

      var style = document.createElement('style');
      style.setAttribute('data-flex-app-shell', '1');
      style.textContent = [
        '*{-webkit-user-select:none!important;-webkit-touch-callout:none!important}',
        'input,textarea,select,[contenteditable="true"]{-webkit-user-select:text!important;',
        '-webkit-touch-callout:default!important}',
        '::-webkit-scrollbar{width:0!important;height:0!important}',
        'html,body{margin:0!important;padding:0!important;overflow-x:hidden!important;',
        '-webkit-text-size-adjust:100%!important}',
        '#cookie-banner-wrapper,.cookie-banner-wrapper,.cookie-banner,.cookie-banner-bg,',
        '.alert-cookie-notice,.cookie-btn-float,[class*="cookie-banner"]{display:none!important}',
        'footer#footer-container,footer.container-footer,footer{display:none!important}',
        'a[href^="roblox://"],a[href*="itunes.apple.com"],a[href*="play.google.com"],',
        'a[href*="roblox.com/mobile"]{display:none!important}'
      ].join('');
      (document.head || document.documentElement).appendChild(style);

      // "Open Roblox app" / "Get the app" are plain links inside a promo section; CSS cannot
      // match on text, so hide the link and the small promo block around it.
      function hideUpsell() {
        var nodes = document.querySelectorAll('a,button');
        for (var i = 0; i < nodes.length; i++) {
          var text = (nodes[i].innerText || '').trim().toLowerCase();
          if (text !== 'open roblox app' && text !== 'get the app' && text !== 'get roblox'
              && text !== 'open in app' && text !== 'download the app') { continue; }
          var block = nodes[i].closest('section');
          if (!block || (block.innerText || '').length > 400) { block = nodes[i]; }
          block.style.setProperty('display', 'none', 'important');
        }
        var promos = document.querySelectorAll('[class*="upsell"],[class*="Upsell"],' +
          '[data-testid*="upsell"],[data-testid*="Upsell"]');
        for (var j = 0; j < promos.length; j++) {
          if ((promos[j].innerText || '').toLowerCase().indexOf('roblox app') >= 0) {
            promos[j].style.setProperty('display', 'none', 'important');
          }
        }
      }

      // The consent sheet is a Tailwind-built sticky panel whose class list carries no "cookie"
      // token at all (it is `sticky bottom-[0] bg-surface-100`), so a class selector misses it.
      // Find it by its own sentence and hide the sticky/fixed box that owns it.
      function hideCookieBanner() {
        var nodes = document.querySelectorAll('div,section,aside');
        for (var i = 0; i < nodes.length; i++) {
          var text = (nodes[i].innerText || '').trim().toLowerCase();
          if (text.indexOf('we use cookies to personalize') < 0) { continue; }
          var box = null;
          var p = nodes[i];
          for (var k = 0; k < 10 && p; k++) {
            var cs = window.getComputedStyle(p);
            if ((cs.position === 'sticky' || cs.position === 'fixed') && p.parentElement) {
              box = p;
              break;
            }
            p = p.parentElement;
          }
          (box || nodes[i]).style.setProperty('display', 'none', 'important');
        }
      }

      hideUpsell();
      hideCookieBanner();

      document.addEventListener('contextmenu', function (e) { e.preventDefault(); }, true);
      document.addEventListener('dragstart', function (e) { e.preventDefault(); }, true);
      document.addEventListener('selectstart', function (e) {
        var t = e.target;
        var tag = t && t.tagName ? t.tagName : '';
        if (tag !== 'INPUT' && tag !== 'TEXTAREA') { e.preventDefault(); }
      }, true);

      // The site is a client-rendered app: banners appear after hydration and route changes.
      var pending = false;
      var observer = new MutationObserver(function () {
        if (pending) { return; }
        pending = true;
        setTimeout(function () { pending = false; hideUpsell(); hideCookieBanner(); }, 250);
      });
      observer.observe(document.documentElement, { childList: true, subtree: true });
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
        web.customUserAgent = MirrorWebView.mobileUserAgent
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

        /// The mobile site links out to the native app with roblox:// deep links on Play. The
        /// shell has no app to hand them to, so the tap is simply not a navigation.
        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let scheme = navigationAction.request.url?.scheme?.lowercased(),
               scheme != "http", scheme != "https", scheme != "about" {
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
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
