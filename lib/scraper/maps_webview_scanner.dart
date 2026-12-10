import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

class SearchPage {
  /// ok | no-data | no-feed | consent | blocked | load-error
  final String status;
  final String linksJson;
  final String url;
  final int count;
  const SearchPage(this.status, this.linksJson, this.url, this.count);
}

class PlaceDetails {
  /// The page loaded and was read (even if the place has no phone/website).
  final bool ok;

  /// Google showed its "unusual traffic" page.
  final bool blocked;
  final String web;
  final String phone;
  final String addr;
  final String rating;
  final String reviews;
  final String category;

  const PlaceDetails({
    this.ok = false,
    this.blocked = false,
    this.web = '',
    this.phone = '',
    this.addr = '',
    this.rating = '',
    this.reviews = '',
    this.category = '',
  });
}

/// One long-lived hidden browser (a single session, like a real user).
/// It is used to load Google Maps pages and, with a second instance, to render
/// JavaScript-heavy business websites.
///
/// Fingerprint rule (important): the User-Agent must match the real device.
/// A desktop UA running inside an Android WebView is a hard contradiction
/// (touch screen + mobile GPU + Windows UA) and is one of the strongest bot
/// signals Google uses. So [desktop] is false by default and, when false, we
/// send no User-Agent at all and let the WebView report the device's own.
class MapsBrowser {
  MapsBrowser({this.desktop = false});

  /// Desktop layout is the one the original selectors were built for.
  /// Kept only as a fallback: the selectors below work on both layouts.
  final bool desktop;

  static const String _desktopUA =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/138.0.0.0 Safari/537.36';

  HeadlessInAppWebView? _headless;
  InAppWebViewController? _c;
  Completer<void>? _loadDone;
  bool _loadError = false;
  final Random _rng = Random();

  // ---------------------------------------------------------------- JS ----

  static const String _linksJs =
      r'''(function(){try{var out=[];var seen={};var L=document.links;for(var i=0;i<L.length;i++){var a=L[i];var h=a.href||'';if(h.indexOf('/maps/place/')<0)continue;if(seen[h])continue;seen[h]=1;var p=a.parentElement;var t='';try{t=p&&p.innerText?p.innerText.slice(0,150):'';}catch(e){}out.push({href:h,aria:a.getAttribute('aria-label')||'',card:t});if(out.length>=250)break;}return JSON.stringify(out);}catch(e){return 'ERR:'+(e&&e.message?e.message:'unknown');}})()''';

  /// Finds the scrolling results list: Google's role=feed container, or (for
  /// other layouts such as mobile) the nearest scrollable parent of a place link.
  static const String _feedFn =
      r'''function gmFeed(){var x=document.querySelector('div[role="feed"]');if(x)return x;var a=document.querySelector('a[href*="/maps/place/"]');var e=a;while(e&&e!==document.body){var cs=getComputedStyle(e);if((cs.overflowY==='auto'||cs.overflowY==='scroll')&&e.scrollHeight>e.clientHeight+20)return e;e=e.parentElement;}return null;}''';

  /// Hybrid place-details reader. Every field tries the desktop markup first
  /// and then the mobile markup, so the same script works on both layouts
  /// (mobile drops data-item-id on some fields and uses different jsactions).
  static const String _detailJs = r'''
(function(){
  var o={web:"",phone:"",addr:"",rating:"",reviews:"",cat:"",name:""};
  function txt(el){return el?((el.innerText||el.textContent||"")+"").trim():"";}
  function attr(el,a){return el?(el.getAttribute(a)||""):"";}
  try{
    // ---- website (desktop: authority link, mobile: jsaction pane.website)
    var w=document.querySelector('a[data-item-id="authority"]')
       || document.querySelector('a[jsaction*="pane.website"]')
       || document.querySelector('a[aria-label^="Website:"]');
    if(w && (w.href||"").indexOf("http")===0) o.web=w.href;
    if(!o.web){
      var all=document.querySelectorAll('a[href^="http"]');
      for(var i=0;i<all.length;i++){
        var h=all[i].href||"";
        if(h.indexOf("google.")>=0||h.indexOf("gstatic.")>=0||
           h.indexOf("googleusercontent.")>=0||h.indexOf("ggpht.")>=0||
           h.indexOf("schema.org")>=0||h.indexOf("maps/place")>=0) continue;
        if((all[i].getAttribute("data-item-id")||"")==="authority"){o.web=h;break;}
        if(!o.web && txt(all[i]).length>2) o.web=h;
      }
    }
    // ---- phone
    var p=document.querySelector('[data-item-id^="phone"]')
       || document.querySelector('button[data-item-id^="phone"]')
       || document.querySelector('a[data-item-id^="phone"]');
    if(p) o.phone=attr(p,"aria-label")||txt(p);
    if(!o.phone){var t=document.querySelector('a[href^="tel:"]');
      if(t) o.phone=(t.getAttribute("href")||"").replace("tel:","");}
    if(!o.phone){var q=document.querySelector('[aria-label^="Phone:"]');
      if(q) o.phone=attr(q,"aria-label");}
    // ---- address
    var a=document.querySelector('[data-item-id="address"]')
       || document.querySelector('button[data-item-id="address"]');
    if(a) o.addr=attr(a,"aria-label")||txt(a);
    if(!o.addr){var b=document.querySelector('[aria-label^="Address:"]');
      if(b) o.addr=attr(b,"aria-label");}
    // ---- name
    var h1=document.querySelector('h1');
    if(h1) o.name=txt(h1);
    // ---- category (desktop button, mobile rating-category jsaction)
    var c=document.querySelector('button[jsaction*="pane.rating.category"]')
       || document.querySelector('button[jsaction*="category"]')
       || document.querySelector('[jsaction*="pane.rating.category"]');
    if(c) o.cat=txt(c);
    if(!o.cat){
      var b2=document.querySelectorAll('button');
      for(var i=0;i<b2.length;i++){
        var j=(b2[i].getAttribute("jsaction")||"")+"";
        if(j.indexOf("category")>=0){o.cat=txt(b2[i]);break;}
      }
    }
    // ---- rating & reviews (label may sit on a parent role=img)
    var els=document.querySelectorAll('[aria-label]');
    var n=els.length>3000?3000:els.length;
    for(var i=0;i<n;i++){
      var l=attr(els[i],"aria-label");
      if(!l) continue;
      if(!o.rating && /^[0-5][.,][0-9]\s*(stars?|نجوم|نجمة)/i.test(l)) o.rating=l;
      if(!o.reviews && /^[0-9][0-9,.\s]*\s*(reviews?|مراجعة|تقييمات)/i.test(l)) o.reviews=l;
      if(o.rating && o.reviews) break;
    }
    if(!o.rating){
      var m=(document.body.innerText||"").match(/([0-5][.,][0-9])\s*(?:\n|$)/);
      if(m) o.rating=m[1];
    }
    if(!o.reviews){
      var m2=(document.body.innerText||"").match(/\(([0-9][0-9,.\s]{0,9})\)/);
      if(m2) o.reviews=m2[1];
    }
  }catch(e){}
  return JSON.stringify(o);
})()''';

  /// Describes the page structure (for the diagnostics report).
  static const String _probeJs =
      r'''(function(){try{var roles={};var els=document.querySelectorAll('[role]');for(var i=0;i<els.length&&i<2000;i++){var r=els[i].getAttribute('role');roles[r]=(roles[r]||0)+1;}return JSON.stringify({url:location.href.slice(0,120),title:document.title,placeLinks:document.querySelectorAll('a[href*="/maps/place/"]').length,h1:document.querySelectorAll('h1').length,roles:roles,w:window.innerWidth,text:(document.body&&document.body.innerText||'').slice(0,200)});}catch(e){return 'ERR';}})()''';

  /// Consent screen: Google localises the buttons, so match by several
  /// languages instead of only English.
  static const String _consentJs = r'''
(function(){
  var reject=["reject all","رفض الكل","tout refuser","alle ablehnen",
              "rechazar todo","rifiuta tutto","tümünü reddet","reddet"];
  var accept=["accept all","قبول الكل","tout accepter","alle akzeptieren",
              "aceptar todo","accetta tutto","tümünü kabul et"];
  function norm(s){return (s||"").toLowerCase().replace(/\s+/g," ").trim();}
  var b=document.querySelectorAll('button,[role="button"],input[type=submit]');
  var best=null;
  for(var i=0;i<b.length;i++){
    var t=norm((b[i].innerText||b[i].value||"")+" "+(b[i].getAttribute("aria-label")||""));
    if(!t) continue;
    for(var k=0;k<reject.length;k++){
      if(t.indexOf(reject[k])>=0){b[i].click();return "reject";}
    }
    if(!best){
      for(var j=0;j<accept.length;j++){
        if(t.indexOf(accept[j])>=0){best=b[i];break;}
      }
    }
  }
  if(best){best.click();return "accept";}
  return "none";
})()''';

  // ------------------------------------------------------------ session ----

  Future<void> start() async {
    if (_headless != null) return;
    final ready = Completer<void>();
    final h = HeadlessInAppWebView(
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        // null = the WebView sends the device's own User-Agent, which is what
        // keeps the fingerprint consistent (mobile UA on a mobile device).
        userAgent: desktop ? _desktopUA : null,
        mediaPlaybackRequiresUserGesture: true,
        transparentBackground: true,
      ),
      onWebViewCreated: (c) {
        _c = c;
        if (!ready.isCompleted) ready.complete();
      },
      onLoadStop: (c, u) {
        final d = _loadDone;
        if (d != null && !d.isCompleted) d.complete();
      },
      onReceivedError: (c, req, err) {
        if (req.isForMainFrame == true) {
          _loadError = true;
          final d = _loadDone;
          if (d != null && !d.isCompleted) d.complete();
        }
      },
    );
    _headless = h;
    await h.run();
    await ready.future.timeout(const Duration(seconds: 20));
  }

  Future<void> dispose() async {
    final h = _headless;
    _headless = null;
    _c = null;
    try {
      await h?.dispose();
    } catch (_) {}
  }

  /// Fresh session (new browser instance). Returns false if the new browser
  /// could not be created, so callers can stop instead of retrying forever.
  Future<bool> restart() async {
    await dispose();
    try {
      await start();
    } catch (_) {}
    return _c != null;
  }

  Future<bool> _ensure() async {
    if (_c != null) return true;
    try {
      await start();
    } catch (_) {
      return false;
    }
    return _c != null;
  }

  // --------------------------------------------------------- primitives ----

  Future<bool> _go(String url, Duration timeout) async {
    final c = _c;
    if (c == null) return false;
    _loadError = false;
    final done = Completer<void>();
    _loadDone = done;
    try {
      await c.loadUrl(urlRequest: URLRequest(url: WebUri(url)));
      await done.future.timeout(timeout);
    } catch (_) {
      return false;
    }
    return !_loadError;
  }

  Future<String> _js(String src) async {
    try {
      final r = await _c?.evaluateJavascript(source: src);
      return r == null ? '' : r.toString();
    } catch (_) {
      return '';
    }
  }

  Future<String> _url() async {
    try {
      return (await _c?.getUrl())?.toString() ?? '';
    } catch (_) {
      return '';
    }
  }

  /// ok | blocked | consent
  Future<String> _classify() async {
    final l = (await _url()).toLowerCase();
    if (l.contains('/sorry/') || l.contains('google.com/sorry')) return 'blocked';
    if (l.contains('consent.google.') || l.contains('consent.youtube.')) {
      return 'consent';
    }
    final t = (await _js(
            "(document.body&&document.body.innerText||'').slice(0,900)"))
        .toLowerCase();
    if (t.contains('unusual traffic') ||
        t.contains('not a robot') ||
        t.contains('حركة مرور غير عادية') ||
        t.contains('لست روبوت')) {
      return 'blocked';
    }
    if (t.contains('before you continue') ||
        t.contains('قبل المتابعة') ||
        t.contains('avant de continuer')) {
      return 'consent';
    }
    return 'ok';
  }

  /// Runs the consent handler and re-checks. Returns the new classification.
  Future<String> _tryConsent() async {
    await _js(_consentJs);
    await Future.delayed(const Duration(seconds: 3));
    return _classify();
  }

  Future<String> currentHtml() => _js('document.documentElement.outerHTML');

  /// Short description of the current page structure for diagnostics.
  Future<String> probe() => _js(_probeJs);

  // ------------------------------------------------------------- search ----

  Future<SearchPage> searchPage(
    String url, {
    required bool Function() isCancelled,
    int maxRounds = 25,
  }) async {
    if (!await _ensure()) return const SearchPage('load-error', '[]', '', 0);
    if (!await _go(url, const Duration(seconds: 40))) {
      return const SearchPage('load-error', '[]', '', 0);
    }
    var cls = await _classify();
    if (cls == 'consent') {
      cls = await _tryConsent();
    }
    final cur = await _url();
    if (cls != 'ok') return SearchPage(cls, '[]', cur, 0);

    var hasFeed = false;
    for (var i = 0; i < 12 && !isCancelled(); i++) {
      final r = await _js(
          "(function(){$_feedFn return (gmFeed()||document.querySelector('a[href*=\"/maps/place/\"]'))?'1':'0';})()");
      if (r == '1') {
        hasFeed = true;
        break;
      }
      await Future.delayed(const Duration(milliseconds: 800));
    }

    if (!hasFeed) {
      // Google may jump straight to the place when there is one result.
      if (cur.contains('/maps/place/')) {
        final name =
            await _js("(document.querySelector('h1')||{}).innerText||''");
        final json = jsonEncode([
          {'href': cur, 'aria': name.trim(), 'card': ''}
        ]);
        return SearchPage('ok', json, cur, 1);
      }
      return SearchPage('no-feed', '[]', cur, 0);
    }

    var stable = 0;
    var last = -1;
    for (var round = 0; round < maxRounds && !isCancelled(); round++) {
      final step = 1200 + _rng.nextInt(1800);
      final toBottom = round % 4 == 3;
      await _js(
        "(function(){$_feedFn var f=gmFeed();"
        "${toBottom ? '(f?f.scrollTo(0,f.scrollHeight):window.scrollTo(0,document.body.scrollHeight));' : '(f?f.scrollBy(0,$step):window.scrollBy(0,$step));'}"
        "return 1;})()",
      );
      await Future.delayed(Duration(milliseconds: 900 + _rng.nextInt(1100)));
      final cnt = int.tryParse(await _js(
              "String(document.querySelectorAll('a[href*=\"/maps/place/\"]').length)")) ??
          0;
      final end = await _js(
          "(function(){$_feedFn var f=gmFeed();var t=(f||document.body).innerText||'';return (t.indexOf(\"You've reached the end\")>=0||t.indexOf('وصلت إلى النهاية')>=0)?'1':'0';})()");
      if (end == '1') break;
      if (cnt == last) {
        stable++;
        if (stable >= 3) break;
      } else {
        stable = 0;
        last = cnt;
      }
    }

    final links = await _js(_linksJs);
    var count = 0;
    try {
      final d = jsonDecode(links);
      if (d is List) count = d.length;
    } catch (_) {}
    return SearchPage(count > 0 ? 'ok' : 'no-data', links, await _url(), count);
  }

  // ------------------------------------------------------------ details ----

  Future<PlaceDetails> placeDetails(String url) async {
    if (!await _ensure()) return const PlaceDetails();
    if (!await _go(url, const Duration(seconds: 35))) {
      return const PlaceDetails();
    }
    var cls = await _classify();
    if (cls == 'blocked') return const PlaceDetails(blocked: true);
    if (cls == 'consent') {
      cls = await _tryConsent();
      if (cls == 'blocked') return const PlaceDetails(blocked: true);
      if (cls != 'ok') return const PlaceDetails();
    }

    var ready = false;
    for (var i = 0; i < 12; i++) {
      final r = await _js(
          "document.querySelector('h1,[data-item-id],a[href^=\"tel:\"]')?'1':'0'");
      if (r == '1') {
        ready = true;
        break;
      }
      await Future.delayed(const Duration(milliseconds: 700));
    }
    if (!ready) return const PlaceDetails();

    // Wait until at least one contact field is rendered (desktop and mobile
    // use different containers, so accept any of them).
    for (var i = 0; i < 6; i++) {
      final r = await _js(
          "document.querySelector('[data-item-id],a[href^=\"tel:\"],[aria-label^=\"Phone:\"],[aria-label^=\"Address:\"],[jsaction*=\"pane.website\"]')?'1':'0'");
      if (r == '1') break;
      await Future.delayed(const Duration(milliseconds: 700));
    }
    await Future.delayed(Duration(milliseconds: 600 + _rng.nextInt(800)));

    final raw = await _js(_detailJs);
    try {
      final m = jsonDecode(raw);
      if (m is! Map) return const PlaceDetails();
      String g(String k) => (m[k] ?? '').toString();
      return PlaceDetails(
        ok: true,
        web: g('web'),
        phone: g('phone'),
        addr: g('addr'),
        rating: g('rating'),
        reviews: g('reviews'),
        category: g('cat'),
      );
    } catch (_) {
      return const PlaceDetails();
    }
  }

  // --------------------------------------------------------- other sites ----

  /// Renders a normal website (JavaScript executed) and returns its HTML.
  Future<String?> renderSite(String url) async {
    if (!await _ensure()) return null;
    if (!await _go(url, const Duration(seconds: 30))) return null;
    await Future.delayed(const Duration(milliseconds: 2500));
    for (var i = 0; i < 2; i++) {
      await _js('window.scrollBy(0, document.body.scrollHeight);');
      await Future.delayed(const Duration(milliseconds: 1200));
    }
    final html = await currentHtml();
    return html.isEmpty ? null : html;
  }
}
