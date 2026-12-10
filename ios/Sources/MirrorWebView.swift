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

    /// Bumped when the mirror's balance changes on the native Robux screen. The site's own header
    /// prints the balance, so a page that was already loaded would keep showing the old number
    /// until the user pulled to refresh; a new epoch reloads the page with the current one.
    var epoch: Int = 0

    /// Which build of the site this tab asks for. Default is the phone one — that is the product
    /// UI on Home and Marketplace. The profile tab is the exception: roblox.com's **mobile**
    /// profile is a lite template that never mounts the avatar, the display name, the bio or
    /// "Currently Wearing" (measured with the app script injected: bodyHeight 1069, page text
    /// reduced to `3D / 0 Friends / 0 Followers / 0 Following`, the rest of the screen white),
    /// while the same route asked for as a desktop browser mounts all of it in one column at
    /// 390 px (scrollWidth 390, «Currently Wearing» carousel, 3D render painted). A blank tab
    /// reads as a broken app, so that one tab asks for the desktop build instead of repainting
    /// the page natively.
    var userAgent: String = MirrorWebView.mobileUserAgent

    /// iPhone Safari. roblox.com answers this with its mobile layout — the same one the phone
    /// browser gets — instead of the desktop build, which reads as a website in a frame.
    static let mobileUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) "
        + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    /// Desktop Safari, for the one route whose mobile template is an empty shell (see `userAgent`).
    /// Safari rather than Chrome because the view is WebKit.
    static let desktopUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
        + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    /// Site templates are chosen in JavaScript from `navigator.userAgent`, not only from the
    /// request header: the same URL returns one HTML shell either way (no profile markup in the
    /// response at all — it is mounted client-side), and the phone build then renders the empty
    /// lite page. `customUserAgent` does change `navigator.userAgent` for the document, but the
    /// value is redefined here as well, before any page script runs, so the desktop template is
    /// picked on the very first bundle rather than after a mismatch.
    static let desktopUAOverrideScript = """
    (function () {
      try {
        var ua = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 '
               + '(KHTML, like Gecko) Version/17.0 Safari/605.1.15';
        Object.defineProperty(navigator, 'userAgent', { get: function () { return ua; } });
        Object.defineProperty(navigator, 'platform', { get: function () { return 'MacIntel'; } });
      } catch (e) {}
    })();
    """

    /// Runs in every frame at document end, and again whenever the Next.js router paints new
    /// nodes: the cookie banner, the footer and the app upsell are hidden, the page is made
    /// non-selectable and the outer margins are dropped so the document owns the screen.
    /// Nothing else is touched — the page is still Roblox's own DOM and CSS.
    static let appShellScript = """
    (function () {
      if (window.__flexAppShell) { return; }

      // Everything this shell does to the page's look — the 48 px bar, no footer, no site nav
      // row, the catalog's full-width search — is one <style> node. The site is a client-rendered
      // app that rebuilds <head> on route changes, and Next.js hydration drops nodes it did not
      // render itself: the node disappears while `window.__flexAppShell` is still set, the guard
      // above turns every later injection into a no-op, and the tab silently reverts to a
      // website — 74 px header, the "Charts / Marketplace / Create" row, a footer. Measured in
      // that state: flag true, style node absent, header back at 74 px. So the sheet is
      // re-asserted by a sweep instead of being appended once and trusted.
      function ensureStyle() {
        if (document.querySelector('style[data-flex-app-shell]')) { return true; }
        var host = document.head || document.documentElement;
        if (!host) { return false; }
        var style = document.createElement('style');
        style.setAttribute('data-flex-app-shell', '1');
        style.textContent = [
        '*{-webkit-user-select:none!important;-webkit-touch-callout:none!important}',
        'input,textarea,select,[contenteditable="true"]{-webkit-user-select:text!important;',
        '-webkit-touch-callout:default!important}',
        '::-webkit-scrollbar{width:0!important;height:0!important}',
        'html,body{margin:0!important;padding:0!important;overflow-x:hidden!important;',
        '-webkit-text-size-adjust:100%!important}',
        'body{-webkit-tap-highlight-color:transparent!important}',
        // The site repeats the app's own navigation as a text row (Charts / Marketplace /
        // Create / Robux) right under the logo bar. Inside the app that row reads as a
        // website menu sitting on top of the tab bar, so it goes; its links are the tabs.
        'ul.nav.rbx-navbar{display:none!important}',
        '[data-testid="navigation-container"] ul.nav{display:none!important}',
        // The hamburger opens the site's own drawer (Charts / Marketplace / Create / Robux /
        // settings) — a browser menu stacked on top of a tab bar that already has those places.
        // The native app has no drawer, so the button reads as "this is a website"; the logo,
        // the account avatar, search, Robux and settings stay.
        'button.menu-button,.btn-navigation-nav-menu-md{display:none!important}',
        // The marketing logo is a website's front door: roblox.com's header puts it top-left, and
        // it is the one element of the bar the native app never draws — the app's home header
        // starts with the user's own avatar. So the mark goes and the avatar takes the left slot.
        // The bar is `#header > .container-fluid` laid out flex/space-between: the left block is
        // `.rbx-navbar-header` (0 once the mark is gone) and the right group `.navbar-right` is a
        // DIV floating a UL of LIs. Do NOT widen that DIV — `width:100%` there pulls the UL to
        // x=0 and the three buttons land on top of the avatar (measured: 0 / 40 / 80). Leave the
        // group where space-between puts it (x=230) and lift only the avatar LI out of the flow,
        // naming the UL because the LIs carry a Tailwind `[&>li]:relative`. Measured on /home at
        // 390x844 with the iPhone UA: avatar LI 230 → 8, buttons unchanged at 270 / 310 / 350.
        '#header a.navbar-brand{display:none!important}',
        '#header .rbx-navbar-header{flex:0 0 0!important;width:0!important;min-width:0!important}',
        '#header .navbar-right>ul>li:first-child{position:absolute!important;left:8px!important;',
        'top:0!important;margin:0!important;padding:0!important}',
        // The catalog's filter panel writes its state into a fixed alert pinned 40 px above the
        // viewport. It is never on screen, but it is in the accessibility tree, so VoiceOver
        // reads "Errors exist in Filter tab" the moment the Marketplace tab opens — a web
        // artifact with no native counterpart.
        '.alert.alert-warning{display:none!important}',
        // With that row gone the fixed header would keep its 74 px and leave a blank band, so
        // the bar shrinks to the height of the icon row and the page moves up with it.
        '.navbar-fixed-top.rbx-header{height:48px!important}',
        '.navbar-fixed-top.rbx-header>.container-fluid{height:48px!important}',
        '#container-main.container-main{margin-top:48px!important}',
        // The home feed is a web page and says so: a 44 px "Home" title in a 53 px block above
        // the first row of tiles. The app's home has no such header — it is the feed itself —
        // so the title block goes and the feed moves up under the bar.
        '#HomeContainer>.section:first-of-type{display:none!important}',
        '#HomeContainer{margin-top:0!important;padding-top:0!important}',
        // The feed's own wrapper still carries a 24 px top padding for that title row, so with
        // the row hidden a bare white band was left between the bar and "Recommended For You"
        // (measured: first glyph at y=94.7 with a 48 px header, i.e. ~47 px of nothing). The
        // app's home starts under the bar, so the padding goes — scoped to the page that has a
        // HomeContainer, because /catalog and /users/profile use that same wrapper for their
        // own first row and need it.
        '#container-main>.content:has(#HomeContainer){padding-top:0!important}',
        // The account page carries the same 24 px from that shared wrapper above its avatar
        // card, so the Аватар tab opened with a 40 px white band under the bar (24 padding +
        // the card's own 16 px margin; measured: card top y=88 under a 48 px header). Zeroing
        // the wrapper padding leaves the card's own 16 px — the gap the app has — and is scoped
        // to the page that holds `.profile-platform-container`, so the catalog's first row keeps
        // the padding it needs.
        '#container-main>.content:has(.profile-platform-container){padding-top:0!important}',
        // The catalog is the web marketplace, not the app's: a 34 px "Marketplace" page title
        // with an in-page "Buy Robux" CTA on the same row (both at y=60, under a 48 px bar).
        // The app has neither — the tab bar names the section and Robux is its own tab — so
        // the row goes. Scoped to the catalog page: with it gone the tab opens on the search
        // field (y=60) and the first card moves from y=350 to y=159, the way the app's
        // Marketplace starts. The header's own Robux hexagon still routes to the native tab.
        '#catalog-react-page .heading-container{display:none!important}',
        '#catalog-react-page .catalog-header a.buy-robux{display:none!important}',
        // The catalog's own search row carries a drawer button of its own (`button.mobile-menu-button`,
        // 34x38 at x=0 next to the field) that opens roblox.com's left nav — Charts / Marketplace /
        // Create / Robux / settings. It is the same browser menu the shell already removes from the
        // global header, sitting one row lower, and the app's Marketplace opens on the search field.
        // With it gone the field takes the width it was leaving for it: measured on /catalog?Category=1
        // at 390x844, `.form-group` moves 40,68,350x38 → 0,68,390x38, flush under the 48 px bar.
        '#catalog-react-page .mobile-menu-button{display:none!important}',
        '#catalog-react-page .mobile-search-container .form-group{width:100%!important;',
        'margin-left:0!important}',
        '#cookie-banner-wrapper,.cookie-banner-wrapper,.cookie-banner,.cookie-banner-bg,',
        '.alert-cookie-notice,.cookie-btn-float,[class*="cookie-banner"]{display:none!important}',
        'footer#footer-container,footer.container-footer,footer{display:none!important}',
        'a[href^="roblox://"],a[href*="itunes.apple.com"],a[href*="play.google.com"],',
        'a[href*="roblox.com/mobile"]{display:none!important}',
        // The browser's own "Skip to Main Content" escape hatch. A native screen has no such
        // control, and VoiceOver reads it out as the first element of every page.
        '.skip-link,[class*="skip-to"],a[href="#main"],a[href="#content"]{display:none!important}'
      ].join('');
        host.appendChild(style);
        return true;
      }

      if (!ensureStyle()) { return; }
      window.__flexAppShell = true;

      function hide(el) {
        if (el && el.style) { el.style.setProperty('display', 'none', 'important'); }
      }

      // textContent, not innerText: innerText forces layout for every node it touches, and this
      // sweep runs on every DOM mutation of a 27k-pixel document.
      function text(el) {
        return (el.textContent || '').trim().toLowerCase();
      }

      function pinned(el) {
        var cs = window.getComputedStyle(el);
        return cs.position === 'fixed' || cs.position === 'sticky';
      }

      // "Open Roblox app" / "Get the app" are plain links inside a promo section; CSS cannot
      // match on text, so hide the link and the small promo block around it.
      function hideUpsell() {
        var words = ['open roblox app', 'get the app', 'get roblox', 'open in app',
                     'download the app'];
        var nodes = document.querySelectorAll('a,button');
        for (var i = 0; i < nodes.length; i++) {
          var t = text(nodes[i]);
          if (t.length > 40 || words.indexOf(t) < 0) { continue; }
          var block = nodes[i].closest('section');
          if (!block || text(block).length > 400) { block = nodes[i]; }
          hide(block);
        }
        var promos = document.querySelectorAll('[class*="upsell"],[class*="Upsell"],' +
          '[data-testid*="upsell"],[data-testid*="Upsell"]');
        for (var j = 0; j < promos.length; j++) {
          if (text(promos[j]).indexOf('roblox app') >= 0) { hide(promos[j]); }
        }
      }

      // The consent sheet is a Tailwind-built sticky panel whose class list carries no "cookie"
      // token at all (it is `sticky bottom-[0] bg-surface-100`), so a class selector misses it.
      // It is a direct child of <body>, so look there first: that is one cheap query instead
      // of an innerText walk over every div on the page. The page root also contains that
      // sentence, so a box is only hidden when it is pinned or short enough to be the sheet.
      function hideCookieBanner() {
        var line = 'we use cookies to personalize';
        // The consent sentence is also in the page shell's alert slot, and at document end the
        // app root may not be attached yet — an unbuilt `#wrap` has height 0 and a few hundred
        // characters of text, so the "tall box is the page" test below did not fire and the whole
        // document was hidden before the feed painted. That is the intermittent blank Home tab:
        // measured twice in a row on /home, one load 27653 px and the next 844 px with no text.
        // Nothing at body level is a candidate until the app root exists; the mutation observer
        // and the bounded interval run this again once it does.
        var root = document.getElementById('wrap')
          || document.getElementById('container-main')
          || document.getElementById('HomeContainer');
        // Existing is not enough: the shell attaches #wrap before React mounts, so it is 0 px
        // tall with no text, and hiding it then leaves the feed rendering into a hidden parent
        // for good. Only sweep body-level boxes once that root actually occupies the screen.
        if (!root || root.getBoundingClientRect().height < 300) { return; }
        var shallow = document.querySelectorAll('body > div, body > section, body > aside');
        for (var i = 0; i < shallow.length; i++) {
          var el = shallow[i];
          if (el.getAttribute('data-flex-app-shell') === '1') { continue; }
          if (text(el).indexOf(line) < 0) { continue; }
          // The page shell carries the same sentence in its alert slot at document end, while
          // the feed has not painted yet — so "short box that mentions cookies" also matched the
          // whole main column, hid it for good, and the feed then rendered into a display:none
          // parent: a white page behind the header on every tab. Anything holding the page body,
          // or carrying a paragraph's worth of text, is not the consent sheet.
          var main = document.getElementById('container-main');
          if (main && (el === main || el.contains(main))) { continue; }
          if (el === root || el.contains(root)) { continue; }
          if (text(el).length > 700) { continue; }
          if (!pinned(el) && el.getBoundingClientRect().height > 500) { continue; }
          hide(el);
          // Belt on top of the height gate: if hiding it took the page with it, put it back.
          // The sweep runs again after the next paint, when the same box has real content and
          // the guards above reject it.
          if (root.getBoundingClientRect().height < 300) { el.style.removeProperty('display'); }
          return;
        }
        // Fallback for a sheet nested deeper: any pinned box carrying the sentence or the pair
        // of consent buttons.
        var all = document.querySelectorAll('div,aside,section');
        for (var k = 0; k < all.length; k++) {
          var box = all[k];
          if (!pinned(box)) { continue; }
          var t = text(box);
          if (t.length > 2000) { continue; }
          if (t.indexOf(line) >= 0
              || (t.indexOf('decline all') >= 0 && t.indexOf('accept all') >= 0)) { hide(box); }
        }
      }

      // The mobile site's skip control is a <button> with no distinguishing class in some
      // builds, so match its own label as well; it is the first thing VoiceOver lands on.
      function hideSkipLink() {
        var nodes = document.querySelectorAll('a,button');
        for (var i = 0; i < nodes.length; i++) {
          if (text(nodes[i]) === 'skip to main content') { hide(nodes[i]); }
        }
      }

      function sweep() {
        // The page can rebuild its <head> between sweeps; the sheet has to be in place before
        // anything below measures a banner's position.
        ensureStyle();
        hideUpsell();
        hideCookieBanner();
        hideSkipLink();
      }

      sweep();

      document.addEventListener('contextmenu', function (e) { e.preventDefault(); }, true);
      document.addEventListener('dragstart', function (e) { e.preventDefault(); }, true);
      document.addEventListener('selectstart', function (e) {
        var t = e.target;
        var tag = t && t.tagName ? t.tagName : '';
        if (tag !== 'INPUT' && tag !== 'TEXTAREA') { e.preventDefault(); }
      }, true);

      // The site is a client-rendered app: banners appear after hydration and route changes.
      // The observer catches nodes added later; a short bounded interval covers the case where
      // Next.js swaps a whole subtree in one paint and the observer fires before the sheet has
      // its styles. It stops on its own so it never runs for the life of the tab.
      var pending = false;
      var observer = new MutationObserver(function () {
        if (pending) { return; }
        pending = true;
        setTimeout(function () { pending = false; sweep(); }, 250);
      });
      observer.observe(document.documentElement, { childList: true, subtree: true });

      var ticks = 0;
      var timer = setInterval(function () {
        sweep();
        if (++ticks >= 20) { clearInterval(timer); }
      }, 800);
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
        if userAgent == MirrorWebView.desktopUserAgent {
            controller.addUserScript(WKUserScript(source: MirrorWebView.desktopUAOverrideScript,
                                                  injectionTime: .atDocumentStart,
                                                  forMainFrameOnly: true))
        }
        controller.addUserScript(WKUserScript(source: MirrorWebView.appShellScript,
                                              injectionTime: .atDocumentEnd,
                                              forMainFrameOnly: false))
        config.userContentController = controller

        let web = WKWebView(frame: .zero, configuration: config)
        web.customUserAgent = userAgent
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator

        // Navigation gestures + no browser chrome.
        web.allowsBackForwardNavigationGestures = true
        web.allowsLinkPreview = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.showsVerticalScrollIndicator = false
        web.scrollView.showsHorizontalScrollIndicator = false
        // No browser pinch-zoom: iOS Safari ignores `user-scalable=no`, and this scroll view is
        // the app's screen, not a page in a browser. A two-finger pinch that enlarges a card grid
        // is the single clearest "this is a website" tell left after the chrome is gone.
        web.scrollView.minimumZoomScale = 1.0
        web.scrollView.maximumZoomScale = 1.0
        web.scrollView.keyboardDismissMode = .onDrag

        // Pull to refresh keeps the page current without a reload button in the chrome.
        let refresh = UIRefreshControl()
        // A light page wants a dark spinner; the white one is invisible on it.
        refresh.tintColor = UIColor(white: 0.45, alpha: 1)
        refresh.addTarget(context.coordinator,
                          action: #selector(Coordinator.pullToRefresh(_:)),
                          for: .valueChanged)
        web.scrollView.refreshControl = refresh

        web.isOpaque = false
        // Not black: the page is white and the site header sits at the very top, so a black
        // bed flashes as a dark rectangle on every load and shows as a black band in the
        // pull-to-refresh overscroll. The header's own colour makes both disappear.
        let bed = UIColor(red: 247.0 / 255.0, green: 247.0 / 255.0, blue: 248.0 / 255.0, alpha: 1)
        web.backgroundColor = bed
        web.scrollView.backgroundColor = bed
        // The strip behind the page while it is still loading and in the overscroll gap. UIKit's
        // default is a translucent grey that reads as a browser's canvas showing through.
        web.underPageBackgroundColor = bed
        web.load(URLRequest(url: url))
        context.coordinator.web = web
        context.coordinator.epoch = epoch

        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        // A balance written on the native Robux tab is what the site's header should print, so a
        // bumped epoch reloads whatever page this view is currently showing.
        if context.coordinator.epoch != epoch {
            context.coordinator.epoch = epoch
            if web.url != nil {
                web.reload()
                return
            }
        }
        // Only the very first appearance needs a load; after that the page owns its own history
        // and a tab switch must not throw the user back to the top.
        if web.url == nil, !web.isLoading {
            web.load(URLRequest(url: url))
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        weak var web: WKWebView?
        var epoch = 0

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
        /// shell has no app to hand them to, so the tap is simply not a navigation — and the
        /// mobile avatar editor is a wall ("use the Avatar Editor on the App" plus an app-store
        /// button that the shell hides), so /my/avatar is not a navigation either: cancelling it
        /// keeps the profile page the user was on instead of dropping them on a dead end.
        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }
            let scheme = url.scheme?.lowercased() ?? ""
            if scheme != "http", scheme != "https", scheme != "about" {
                decisionHandler(.cancel)
                return
            }
            if url.path.lowercased().hasPrefix("/my/avatar") {
                // The tap still has to feel registered, so give it the same tick a native
                // unavailable control would.
                UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
                decisionHandler(.cancel)
                return
            }
            // "Buy Robux" on the web pages points at roblox.com's browser store. A purchase
            // cannot be completed inside the shell, and a checkout page is not the app's Robux
            // screen, so the tap switches to the native Robux tab instead of opening it.
            if url.path.lowercased().hasPrefix("/upgrades/robux") {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                NotificationCenter.default.post(name: .flexOpenRobux, object: nil)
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
