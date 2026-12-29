import 'dart:collection';
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'dart:io';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'maps_client.dart';

class SearchPage {
  /// ok | no-data | no-feed | consent | blocked | init-error | timeout | nav-error | load-error
  final String status;
  final String linksJson;
  final String url;
  final int count;

  /// سبب وقف تمرير القائمة: end-of-list | bottom-stable | stable-5 |
  /// max-rounds | cancelled (فارغ لغير صفحات البحث).
  final String stopReason;

  /// بطاقات [role=article] المرئية بعد التمرير — تشخيص فقط.
  final int articles;
  const SearchPage(this.status, this.linksJson, this.url, this.count,
      {this.stopReason = '', this.articles = 0});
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

  /// R4b: هاتف ثاني + ساعات العمل + Plus Code (يُقرأان من صفحة التفاصيل).
  final String phone2;
  final String hours;
  final String plus;

  const PlaceDetails({
    this.ok = false,
    this.blocked = false,
    this.web = '',
    this.phone = '',
    this.addr = '',
    this.rating = '',
    this.reviews = '',
    this.category = '',
    this.phone2 = '',
    this.hours = '',
    this.plus = '',
  });
}

/// One long-lived hidden browser (a single session, like a real user).
///
/// قواعد البصمة (الحقيقة بعد v1.5.0 — وضع سطح المكتب دائماً):
/// - متصفح الخرائط (`desktop: true`) يرسل دائماً User-Agent لـWindows Chrome
///   مع viewport واسع (`useWideViewPort`) لتوليد تخطيط سطح المكتب. هذا قرار
///   المستخدم الصريح، وهو معلوم التناقض مع جهاز لمسي (يُقبل عمداً).
/// - متصفح مواقع الشركات (`siteBrowser` — `desktop: false`) يرسل بصمة الجهاز
///   نفسها (WebView الافتراضي بلا User-Agent مخصص) لمواقع الشركات الخارجية.
/// - `_desktopMedia` و`window.__gmMedia` يُحقنان كمتغير جافاسكريبت فقط، وما في
///   كود يقرأهما — لا تدّعِ أنهما يغيّران media features (لا تُحذف بلا اعتماد).
class MapsBrowser {
  MapsBrowser({bool desktop = false}) : _desktop = desktop;

  /// Desktop layout is the one the original selectors were built for.
  /// Kept only as a fallback: the selectors below work on both layouts.
  /// It is mutable so a failed mobile area can be retried in the desktop
  /// layout on the same session (see [restart]).
  bool _desktop;

  bool get isDesktop => _desktop;

  static const String _desktopUA =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/138.0.0.0 Safari/537.36';

  /// Media-feature overrides that make the mobile WebView look like a
  /// non-touch desktop browser to the site. Only used when [desktop] is true.
  static const String _desktopMedia =
      'hover: hover, pointer: fine, any-hover: hover, any-pointer: fine';

  HeadlessInAppWebView? _headless;
  InAppWebViewController? _c;
  Completer<void>? _loadDone;
  bool _loadError = false;

  /// B3 (R3.2): أحداث التحميل المتجاهلة داخل التنقّل الحالي + مجموعها.
  int ignoredLoadEvents = 0;
  int navIgnoredTotal = 0;
  String lastIgnoredUrl = '';
  String lastNavRequestUrl = '';

  // --- B3: جيل التنقّل — يميّز حدث التحميل المتأخر للصفحة السابقة ---
  /// يزداد مع كل loadUrl في [_go].
  int _navSeq = 0;

  /// رابط التنقّل الجاري (يُقارن مع رابط الحدث).
  String _pendingUrl = '';

  /// آخر صفحة أُعلن بدء تحميلها (يغطي التحويل redirect).
  int _startedSeq = -1;
  String _startedUrl = '';

  final Random _rng = Random();

  // ---------------------------------------------------------------- JS ----

  static const String _linksJs =
      r'''(function(){try{var out=[];var seen={};var L=document.links;for(var i=0;i<L.length;i++){var a=L[i];var h=a.href||'';if(h.indexOf('/maps/place/')<0)continue;if(seen[h])continue;seen[h]=1;var p=a.parentElement;var t='';try{t=p&&p.innerText?p.innerText.slice(0,180):'';}catch(e){}out.push({href:h,aria:a.getAttribute('aria-label')||'',card:t});if(out.length>=1000)break;}return JSON.stringify(out);}catch(e){return '[]';}})()''';

  /// Finds the scrolling results list: Google's role=feed container, or (for
  /// other layouts such as mobile) the nearest scrollable parent of a place link.
  static const String _feedFn =
      r'''function gmFeed(){var x=document.querySelector('div[role="feed"]');if(x)return x;var a=document.querySelector('a[href*="/maps/place/"]');var e=a;while(e&&e!==document.body){var cs=getComputedStyle(e);if((cs.overflowY==='auto'||cs.overflowY==='scroll')&&e.scrollHeight>e.clientHeight+20)return e;e=e.parentElement;}return null;}''';

  /// `gmFeed` above, plus a fallback: on some mobile layouts the results list
  /// has no role=feed and no scrollable ancestor (the window scrolls instead).
  /// Then the nearest container that holds many place links is used, and
  /// `window` as the last resort, so the list is still scrolled and read.
  static const String _feedFnWide =
      r'''function gmFeedW(){var x=gmFeed();if(x)return x;var a=document.querySelector('a[href*="/maps/place/"]');if(!a)return null;var e=a.parentElement;for(var d=0;e&&d<8;d++){if(e.querySelectorAll('a[href*="/maps/place/"]').length>1)return e;e=e.parentElement;}return window;}''';

  /// Hybrid place-details reader. Every field tries the desktop markup first
  /// and then the mobile markup (English and Arabic labels), so the same
  /// script works on both layouts and in either language. There are no
  /// "first external link" or page-text guesses: a missing field stays empty
  /// instead of being filled with a wrong value.
  static const String _detailJs = r'''
(function(){
  var o={web:"",phone:"",addr:"",rating:"",reviews:"",cat:"",name:"",phone2:"",hours:"",plus:""};
  function nd(s){
    return (s||"")
      .replace(/[\u0660-\u0669]/g,function(c){return String(c.charCodeAt(0)-1632);})
      .replace(/[\u06F0-\u06F9]/g,function(c){return String(c.charCodeAt(0)-1776);})
      .replace(/\u066B/g,".").replace(/\u066C/g,",");
  }
  function txt(el){return el?((el.innerText||el.textContent||"")+"").trim():"";}
  function attr(el,a){return el?(el.getAttribute(a)||""):"";}
  try{
    var w=document.querySelector('a[data-item-id="authority"]')
       || document.querySelector('a[jsaction*="pane.website"]')
       || document.querySelector('a[aria-label^="Website:"]')
       || document.querySelector('a[aria-label^="الموقع الإلكتروني"]');
    if(w && (w.href||"").indexOf("http")===0) o.web=w.href;
    var p=document.querySelector('[data-item-id^="phone"]');
    if(p) o.phone=attr(p,"aria-label")||txt(p);
    if(!o.phone){
      var t=document.querySelector('a[href^="tel:"]');
      if(t) o.phone=(t.getAttribute("href")||"").replace("tel:","");
    }
    if(!o.phone){
      var q=document.querySelector('[aria-label^="Phone:"]')
         || document.querySelector('[aria-label^="الهاتف"]');
      if(q) o.phone=attr(q,"aria-label");
    }
    o.phone=nd(o.phone);
    try{
      var tels=document.querySelectorAll('a[href^="tel:"]');
      if(tels.length>1) o.phone2=nd((tels[1].getAttribute("href")||"").replace("tel:",""));
    }catch(e2){}
    try{
      var hh=document.querySelector('[aria-label*="hours" i]')||document.querySelector('[aria-label*="ساعات"]');
      if(hh) o.hours=((hh.innerText||hh.getAttribute("aria-label")||"")+"").replace(/\s+/g," ").trim().slice(0,200);
    }catch(e2){}
    try{
      var pm=((document.body&&document.body.innerText)||"").match(/[0-9A-HJ-NP-Z]{4,7}\+[0-9A-Z]{2,3}/);
      if(pm) o.plus=pm[0];
    }catch(e2){}
    var a=document.querySelector('[data-item-id="address"]');
    if(a) o.addr=attr(a,"aria-label")||txt(a);
    if(!o.addr){
      var b=document.querySelector('[aria-label^="Address:"]')
         || document.querySelector('[aria-label^="العنوان"]');
      if(b) o.addr=attr(b,"aria-label");
    }
    var h1=document.querySelector('h1');
    if(h1) o.name=txt(h1);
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
    var els=document.querySelectorAll('[aria-label]');
    var n=els.length>3000?3000:els.length;
    for(var k=0;k<n;k++){
      var l=nd(attr(els[k],"aria-label"));
      if(!l) continue;
      if(!o.rating && /^[0-5][.,][0-9]\s*(stars?|نجوم|نجمة)/i.test(l)) o.rating=l;
      if(!o.reviews && /^[0-9][0-9,.\s]*\s*(reviews?|مراجعة|مراجعات|تقييمات|تقييم)/i.test(l)) o.reviews=l;
      if(o.rating && o.reviews) break;
    }
  }catch(e){}
  return JSON.stringify(o);
})()''';

  /// Describes the page structure (for the diagnostics report).
  ///
  /// Besides the role counters it now reports what decides the feed check:
  /// how many scrollable containers exist, the width of the results panel and
  /// whether the device reports a touch screen. That is enough to tell a
  /// "results list did not render" page from a "results are there but the
  /// reader did not recognise the container" page.
  static const String _probeJs =
      r'''(function(){try{var roles={};var els=document.querySelectorAll('[role]');for(var i=0;i<els.length&&i<2000;i++){var r=els[i].getAttribute('role');roles[r]=(roles[r]||0)+1;}
var scrollers=0;var all=document.querySelectorAll('div');for(var j=0;j<all.length&&j<4000;j++){var cs=getComputedStyle(all[j]);if((cs.overflowY==='auto'||cs.overflowY==='scroll')&&all[j].scrollHeight>all[j].clientHeight+50)scrollers++;}
var panel=0;var a=document.querySelector('a[href*="/maps/place/"]');if(a){var e=a;while(e&&e!==document.body){var r2=e.getBoundingClientRect();if(r2.width>150){panel=Math.round(r2.width);break;}e=e.parentElement;}}
return JSON.stringify({url:location.href.slice(0,160),title:document.title,placeLinks:document.querySelectorAll('a[href*="/maps/place/"]').length,h1:document.querySelectorAll('h1').length,roles:roles,w:window.innerWidth,h:window.innerHeight,coarse:!!(window.matchMedia&&window.matchMedia('(pointer: coarse)').matches),touch:('ontouchstart' in window),scrollers:scrollers,panelW:panel,feed:!!document.querySelector('div[role="feed"]'),text:(document.body&&document.body.innerText||'').slice(0,300)});}catch(e){return 'ERR';}})()''';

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





  /// Closes the "Open the Google Maps app?" dialog and hides the "Open app"
  /// banner. Dialogs: the button is chosen by its label (cancel / not now /
  /// close ...) and the "open the app" buttons are never touched. If the
  /// dialog has no such button it gets Escape and, when it is the app prompt,
  /// it is hidden. Returns a short log ('' when nothing was found).
  static const String _dismissJs = r'''
(function(){
  var neg=['cancel','no thanks','no, thanks','not now','dismiss','close','stay on web','stay on the web','keep using web','keep browsing','remain on web','continue on web','continue in browser','continue to the web','إلغاء','ليس الآن','لا شكرا','لا شكراً','إغلاق','استخدام الويب','البقاء على الويب','متابعة في المتصفح','المتابعة في المتصفح'];
  function danger(t){return (t.indexOf('continue')>=0&&t.indexOf('web')<0)||t.indexOf('open app')>=0||t.indexOf('open the app')>=0||t.indexOf('get the app')>=0||t.indexOf('download')>=0||t.indexOf('افتح التطبيق')>=0||t.indexOf('فتح التطبيق')>=0||t.indexOf('حمل التطبيق')>=0;}
  var banner=['open app','فتح التطبيق','افتح التطبيق','get the app','use the app'];
  var log=[];
  function norm(s){return (s||'').toLowerCase().replace(/\s+/g,' ').trim();}
  function vis(e){try{var r=e.getBoundingClientRect();var cs=getComputedStyle(e);return r.width>4&&r.height>4&&cs.visibility!=='hidden'&&cs.display!=='none';}catch(x){return false;}}
  function label(e){return norm((e.innerText||'')+' '+(e.getAttribute('aria-label')||''));}
  function isNeg(t){for(var k=0;k<neg.length;k++){if(t.indexOf(neg[k])>=0)return true;}return false;}
  try{
    var ds=document.querySelectorAll('[role="dialog"],[aria-modal="true"],dialog');
    for(var i=0;i<ds.length&&i<8;i++){
      var d=ds[i];
      if(!vis(d))continue;
      var bs=d.querySelectorAll('button,[role="button"],a,div[jsaction],span');
      var hit=null;
      for(var j=0;j<bs.length&&j<80;j++){
        var t=label(bs[j]);
        if(!t||t.length>30)continue;
        if(isNeg(t)&&!danger(t)&&vis(bs[j])){hit=bs[j];break;}
      }
      if(hit){
        try{hit.click();}catch(x){}
        log.push('dlg-click:'+label(hit));
        return log.join(';');
      }
      try{document.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',keyCode:27,bubbles:true}));}catch(x){}
      var dt=norm(d.innerText);
      log.push('dlg-esc:'+dt.slice(0,40));
      if(dt.indexOf('app')>=0||dt.indexOf('تطبيق')>=0){
        try{d.style.display='none';}catch(x){}
        log.push('dlg-hid');
      }
      return log.join(';');
    }
    // نافذة "افتح تطبيق خرائط Google" — DIV عادي (مو role="dialog") بتغطي
    // أسفل الشاشة وتحجب زر "عرض القائمة". نغلقها بنصها لا بنوعها.
    var promo=['open the google maps app','فتح تطبيق خرائط','افتح تطبيق خرائط'];
    var allp=document.querySelectorAll('div,section');
    for(var pi=0;pi<allp.length&&pi<1500;pi++){
      var pe=allp[pi];
      if(!vis(pe))continue;
      var pt=norm(pe.innerText);
      if(!pt||pt.length>300)continue;
      var pOk=false;
      for(var pk=0;pk<promo.length;pk++){if(pt.indexOf(promo[pk])>=0){pOk=true;break;}}
      if(!pOk)continue;
      var sheet=pe;
      for(var up=0;up<6&&sheet.parentElement&&sheet.parentElement!==document.body;up++){
        var ps2=getComputedStyle(sheet).position;
        if(ps2==='fixed'||ps2==='sticky'||ps2==='absolute')break;
        sheet=sheet.parentElement;
      }
      var pb=sheet.querySelectorAll('button,[role="button"],a');
      var ph=null;
      for(var pj=0;pj<pb.length&&pj<40;pj++){
        var pbt=label(pb[pj]);
        if(pbt&&pbt.length<=30&&isNeg(pbt)&&!danger(pbt)&&vis(pb[pj])){ph=pb[pj];break;}
      }
      if(ph){try{ph.click();}catch(x){} log.push('promo-click:'+label(ph));}
      else{try{sheet.style.display='none';}catch(x){} log.push('promo-hid');}
      return log.join(';');
    }
    var cand=document.querySelectorAll('a,button,div,span');
    for(var m=0;m<cand.length&&m<2500;m++){
      var e=cand[m];
      var tt=norm(e.innerText);
      if(!tt||tt.length>20)continue;
      if(banner.indexOf(tt)<0)continue;
      if(!vis(e))continue;
      var h=e;
      for(var d2=0;d2<6&&h.parentElement&&h.parentElement!==document.body;d2++){
        var ps=getComputedStyle(h).position;
        if(ps==='fixed'||ps==='sticky'||ps==='absolute')break;
        h=h.parentElement;
      }
      var hr=h.getBoundingClientRect();
      var target=(hr.height>0&&hr.height<140)?h:e;
      target.style.display='none';
      log.push('hid:'+tt);
      return log.join(';');
    }
  }catch(err){log.push('err');}
  return log.join(';');
})()''';

  /// For the diagnostics report: every dialog (visible?, text, its buttons)
  /// and the list button (found? visible? covered by what?).
  static const String _overlayProbeBody = r'''
  function vis(e){try{var r=e.getBoundingClientRect();var cs=getComputedStyle(e);return r.width>4&&r.height>4&&cs.visibility!=='hidden'&&cs.display!=='none';}catch(x){return false;}}
  var out={dialogs:[],list:null};
  var ds=document.querySelectorAll('[role="dialog"],[aria-modal="true"],dialog');
  for(var i=0;i<ds.length&&i<6;i++){
    var d=ds[i];
    var bs=d.querySelectorAll('button,[role="button"],a');
    var b=[];
    for(var j=0;j<bs.length&&j<6;j++){
      b.push(((bs[j].innerText||'')+'|'+(bs[j].getAttribute('aria-label')||'')).replace(/\s+/g,' ').trim().slice(0,30));
    }
    out.dialogs.push({v:vis(d),t:(d.innerText||'').replace(/\s+/g,' ').trim().slice(0,60),b:b});
  }
  // نافذة "افتح التطبيق" غير التقليدية (DIV عادي) + أزرارها للتقرير.
  out.promo='';
  var allp=document.querySelectorAll('div,section');
  for(var pi=0;pi<allp.length&&pi<1500;pi++){
    var pe=allp[pi];
    if(!vis(pe))continue;
    var pt=(pe.innerText||'').replace(/\s+/g,' ').trim();
    if(!pt||pt.length>300)continue;
    if(pt.toLowerCase().indexOf('open the google maps app')<0&&
       pt.indexOf('فتح تطبيق خرائط')<0&&pt.indexOf('افتح تطبيق خرائط')<0)continue;
    var pb=pe.querySelectorAll('button,[role="button"],a');
    var b2=[];
    for(var pj=0;pj<pb.length&&pj<8;pj++){
      b2.push(((pb[pj].innerText||'')+'|'+(pb[pj].getAttribute('aria-label')||'')).replace(/\s+/g,' ').trim().slice(0,30));
    }
    out.promo=pt.slice(0,120)+' || buttons: '+b2.join(', ');
    break;
  }

  out.list={found:false};
  return JSON.stringify(out);
''';

  /// Short trace of what the search page did (filled while searching, printed
  /// in the diagnostics report).
  final List<String> _trace = [];

  /// Page description taken when the results list could not be opened.
  String lastProbe = '';
  String get searchTrace => _trace.join(' | ');
  void _t(String s) {
    if (_trace.length < 40) _trace.add(s);
  }

  // ------------------------------------------------------------ session ----

  Future<void> start() async {
    if (_headless != null) return;
    final ready = Completer<void>();
    final h = HeadlessInAppWebView(
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        useShouldOverrideUrlLoading: true,
        // سطح المكتب: Windows Chrome UA دائماً (قرار المستخدم). وضع الشركات:
        // بصمة الجهاز الافتراضية. ملاحظة: `_desktopMedia` المحقون أسفله متغير
        // جافاسكريبت غير مقروء — لا يغيّر media features فعلياً.
        userAgent: _desktop ? _desktopUA : null,
        // Ask the page for the desktop layout. Without this an Android WebView
        // still reports a touch screen and Google keeps the mobile layout.
        useWideViewPort: _desktop,
        loadWithOverviewMode: _desktop,
        supportZoom: true,
        mediaPlaybackRequiresUserGesture: true,
        transparentBackground: true,
        allowFileAccess: false,
        allowFileAccessFromFileURLs: false,
        allowUniversalAccessFromFileURLs: false,
        // الصور غير مطلوبة لاستخراج الإيميل (بند 3) — موقع الشركات فقط؛
        // متصفح الخرائط (_desktop == true) يبقى بلا تغيير.
        blockNetworkImage: !_desktop,
        contentBlockers: _desktop
            ? null
            : [
              // حماية المضيفين الداخليين تُنفَّذ داخل WebView بدون المرور
              // على Dart (بند 4) — نفس الحظر القديم حرفياً.
              ContentBlocker(
                trigger: ContentBlockerTrigger(
                    urlFilter:
                        r'https?://(localhost|127\.0\.0\.1|0\.0\.0\.0|\[::1\])([:/]|$)'),
                action: ContentBlockerAction(
                    type: ContentBlockerActionType.BLOCK),
              ),
              ContentBlocker(
                trigger: ContentBlockerTrigger(
                    urlFilter: r'https?://10\.\d{1,3}\.\d{1,3}\.\d{1,3}'),
                action: ContentBlockerAction(
                    type: ContentBlockerActionType.BLOCK),
              ),
              ContentBlocker(
                trigger: ContentBlockerTrigger(
                    urlFilter:
                        r'https?://192\.168\.\d{1,3}\.\d{1,3}'),
                action: ContentBlockerAction(
                    type: ContentBlockerActionType.BLOCK),
              ),
              ContentBlocker(
                trigger: ContentBlockerTrigger(
                    urlFilter:
                        r'https?://172\.(1[6-9]|2\d|3[01])\.\d{1,3}\.\d{1,3}'),
                action: ContentBlockerAction(
                    type: ContentBlockerActionType.BLOCK),
              ),
              ContentBlocker(
                trigger: ContentBlockerTrigger(
                    urlFilter:
                        r'https?://169\.254\.\d{1,3}\.\d{1,3}'),
                action: ContentBlockerAction(
                    type: ContentBlockerActionType.BLOCK),
              ),
              ContentBlocker(
                trigger: ContentBlockerTrigger(
                    urlFilter:
                        r'https?://[^/]*\.(local|lan|internal|home)([:/]|$)'),
                action: ContentBlockerAction(
                    type: ContentBlockerActionType.BLOCK),
              ),
            ],
      ),
      initialUserScripts: UnmodifiableListView<UserScript>([
        UserScript(
          source: _desktop
              ? 'window.__gmDesktop=true;window.__gmMedia="$_desktopMedia";'
              : 'window.__gmDesktop=false;',
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        ),
      ]),
      shouldOverrideUrlLoading: (controller, navigationAction) async {
        final requestUrl = navigationAction.request.url?.toString() ?? '';
        return await _isAllowedNavigation(requestUrl)
            ? NavigationActionPolicy.ALLOW
            : NavigationActionPolicy.CANCEL;
      },
      // موقع الشركات (_desktop == false): الحماية عبر contentBlockers
      // فقط (بند 4) — المعالج يبقى لمتصفح الخرائط.
      shouldInterceptRequest: !_desktop ? null : (controller, request) async {
        // حماية الموارد الفرعية: منع المضيفين الداخليين فقط، مع السماح
        // بموارد data/blob والمضيفين العامة (جوجل، مواقع الشركات).
        try {
          final s = request.url.toString();
          if (s.startsWith('data:') || s.startsWith('blob:')) return null;
          final host = request.url.host.toLowerCase();
          const blocked = ['localhost', '127.0.0.1', '0.0.0.0', '::1'];
          if (blocked.contains(host) ||
              host.endsWith('.local') ||
              host.endsWith('.lan') ||
              host.endsWith('.internal') ||
              host.endsWith('.home')) {
            return WebResourceResponse(
                contentType: 'text/plain', data: Uint8List(0));
          }
          final addr = InternetAddress.tryParse(host);
          if (addr != null) {
            final b = addr.rawAddress;
            final priv = addr.isLoopback ||
                addr.isLinkLocal ||
                addr.isMulticast ||
                (addr.type == InternetAddressType.IPv4 &&
                    (b[0] == 10 ||
                        b[0] == 127 ||
                        (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
                        (b[0] == 192 && b[1] == 168) ||
                        (b[0] == 169 && b[1] == 254)));
            if (priv) {
              return WebResourceResponse(
                  contentType: 'text/plain', data: Uint8List(0));
            }
          }
        } catch (_) {}
        return null;
      },
      onWebViewCreated: (c) {
        _c = c;
        if (!ready.isCompleted) ready.complete();
      },
      onLoadStart: (c, u) {
        // بداية تحميل حقيقية ضمن الجيل الحالي — تُستخدم لقبول حدث
        // الصفحة نفسها حتى بعد تحويل (redirect) (B3).
        _startedSeq = _navSeq;
        _startedUrl = _normNavUrl(u?.toString() ?? '');
      },
      onLoadStop: (c, u) {
        _completeLoad(u?.toString() ?? '');
      },
      onReceivedError: (c, req, err) {
        // net::ERR_ABORTED is a normal "navigation cancelled" event that
        // WebView fires on redirects and replaced loads — not a failure.
        final desc = err.description.toLowerCase();
        if (desc.contains('abort')) return;
        if (req.isForMainFrame == true) {
          _loadError = true;
          _lastGoError = 'page-error';
          _lastErrorDetail = err.description;
          _completeLoad(req.url?.toString() ?? '');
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
    _loadDone = null; // B3: لا انتظار بعد الإغلاق
    _navSeq = _navSeq + 1; // B3: إبطال أي حدث متأخر
    try {
      await h?.dispose();
    } catch (_) {}
  }

  /// Fresh session (new browser instance). Returns false if the new browser
  /// could not be created, so callers can stop instead of retrying forever.
  ///
  /// [desktop] switches the layout of the new session (default: keep the
  /// current one). `desktop: true` = Windows UA + viewport واسع (للخرائط)،
  /// و`desktop: false` = بصمة الجهاز (لمواقع الشركات).
  Future<bool> restart({bool? desktop}) async {
    _desktop = desktop ?? _desktop;
    await dispose();
    try {
      await start();
    } catch (_) {}
    return _c != null;
  }

  Future<bool> _ensure() async {
    if (_c != null) return true;
    // جلسة فاشلة سابقاً (_headless موجود بدون متحكم) يجب التخلص منها أولاً.
    if (_headless != null) {
      try {
        await dispose();
      } catch (_) {}
    }
    try {
      await start();
    } catch (_) {
      return false;
    }
    return _c != null;
  }

  // --------------------------------------------------------- primitives ----

  String _lastGoError = '';
  String _lastErrorDetail = '';

  String get lastErrorDetail => _lastErrorDetail;

  /// مراجعة (2026-12) #4 (عامة للاختبار): المنافذ المسموحة 80/443 والافتراضي.
  static bool hasAllowedNavPort(Uri uri) =>
      !uri.hasPort || uri.port == 80 || uri.port == 443;

  /// Validate top-level browser navigations before allowing them.
  /// DNS failures are rejected rather than treated as safe.
  Future<bool> _isAllowedNavigation(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return false;
    }

    // مراجعة (2026-12) #4: منافذ غير قياسية مرفوضة — 80 و 443 والافتراضي فقط.
    if (!hasAllowedNavPort(uri)) return false;

    // Known-good Google hosts: skip the DNS round-trip entirely.
    final fastHost = uri.host.toLowerCase();
    if (fastHost == 'google.com' ||
        fastHost.endsWith('.google.com') ||
        fastHost == 'gstatic.com' ||
        fastHost.endsWith('.gstatic.com') ||
        fastHost == 'googleapis.com' ||
        fastHost.endsWith('.googleapis.com') ||
        fastHost == 'ggpht.com') {
      return true;
    }

    final host = uri.host.toLowerCase().replaceAll('[', '').replaceAll(']', '');
    if (host == 'localhost' ||
        host.endsWith('.localhost') ||
        host.endsWith('.local') ||
        host.endsWith('.internal') ||
        host.endsWith('.lan') ||
        host.endsWith('.home') ||
        host.endsWith('.test') ||
        host.endsWith('.invalid')) {
      return false;
    }

    bool isPrivateAddress(InternetAddress address) {
      if (address.isLoopback || address.isLinkLocal || address.isMulticast) {
        return true;
      }
      final bytes = address.rawAddress;
      if (address.type == InternetAddressType.IPv4) {
        final a = bytes[0];
        final b = bytes[1];
        return a == 0 || a == 10 || a == 127 || a >= 224 ||
            (a == 169 && b == 254) ||
            (a == 172 && b >= 16 && b <= 31) ||
            (a == 192 && (b == 0 || b == 2 || b == 168)) ||
            (a == 100 && b >= 64 && b <= 127) ||
            (a == 198 && (b == 18 || b == 19 || b == 51)) ||
            (a == 203 && b == 0);
      }
      if (address.type == InternetAddressType.IPv6) {
        final mapped = bytes.take(10).every((v) => v == 0) &&
            bytes[10] == 255 && bytes[11] == 255;
        if (mapped) {
          final v4 = bytes.sublist(12);
          final a = v4[0];
          final b = v4[1];
          return a == 0 || a == 10 || a == 127 || a >= 224 ||
              (a == 169 && b == 254) ||
              (a == 172 && b >= 16 && b <= 31) ||
              (a == 192 && (b == 0 || b == 2 || b == 168)) ||
              (a == 100 && b >= 64 && b <= 127);
        }
        return (bytes[0] & 0xfe) == 0xfc ||
            (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) ||
            bytes.every((v) => v == 0);
      }
      return true;
    }

    final literal = InternetAddress.tryParse(host);
    if (literal != null) return !isPrivateAddress(literal);
    if (RegExp(r'^[0-9.]+$').hasMatch(host)) return false;

    try {
      final addresses = await InternetAddress.lookup(host)
          .timeout(const Duration(seconds: 4));
      return addresses.isNotEmpty && !addresses.any(isPrivateAddress);
    } catch (_) {
      return false;
    }
  }

  Future<bool> _go(String url, Duration timeout) async {
    final c = _c;
    if (c == null) {
      _lastGoError = 'init-error';
      return false;
    }
    if (!await _isAllowedNavigation(url)) {
      _lastGoError = 'blocked-url';
      return false;
    }
    _loadError = false;
    _lastGoError = '';
    // جيل تنقّل جديد (B3): أي حدث تحميل متبقي من التنقّل السابق يُتجاهل.
    _navSeq = _navSeq + 1;
    _pendingUrl = url;
    ignoredLoadEvents = 0; // R3.2: يُصفَّر عند كل تنقّل
    lastNavRequestUrl = url;
    final done = Completer<void>();
    _loadDone = done;
    try {
      await c.loadUrl(urlRequest: URLRequest(url: WebUri(url)));
      await done.future.timeout(timeout);
    } on TimeoutException {
      _lastGoError = 'timeout';
      _loadDone = null;
      try {
        await c.stopLoading();
      } catch (_) {}
      return false;
    } catch (_) {
      _lastGoError = 'nav-error';
      _loadDone = null;
      return false;
    }
    if (!_loadError) return true;
    // فحص أخير: أحياناً يصل خطأ بعد تحميل الصفحة فعلاً — نتأكد من المحتوى.
    return await _looksLoaded();
  }

  /// تطبيع الرابط للمقارنة: يُسقط جزء # والشرطات الأخيرة.
  static String _normNavUrl(String raw) {
    var u = raw.trim();
    if (u.isEmpty) return '';
    final hash = u.indexOf('#');
    if (hash >= 0) {
      u = u.substring(0, hash);
    }
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    return u;
  }

  /// B3 (عامة للاختبار): هل يُكمل حدث تحميل هذا التنقّل الجاري؟
  ///
  /// يُكمل فقط إذا كان الحدث للصفحة المطلوبة نفسها (finishedUrl ==
  /// pendingUrl)، أو لصفحة أُعلن بدء تحميلها ضمن نفس جيل التنقّل
  /// (startedSeq == navSeq) وهي الحالة التي يظهر فيها التحويل redirect.
  /// الحدث المتأخر للصفحة السابقة يُتجاهل تماماً فلا يُقرأ HTML قديم.
  static bool loadEventCompletesNav({
    required String finishedUrl,
    required String pendingUrl,
    String startedUrl = '',
    int startedSeq = -1,
    required int navSeq,
  }) {
    final f = _normNavUrl(finishedUrl);
    if (f.isEmpty) return false;
    if (f == _normNavUrl(pendingUrl)) return true;
    // R3.1: قبول أي حدث بدأ تحميله ضمن هذا الجيل — مهما تغيّر الرابط
    // (http→https، www، ترميز عربي). الحدث المتأخر القديم (بدأ قبل
    // الجيل) يُرفض. معامل [startedUrl] محفوظ للتوافق فقط.
    return startedSeq == navSeq;
  }

  /// B3 (R3.2): سطر التقرير — مجموع الأحداث المتجاهلة.
  String navDiagnostics() =>
      'nav_ignored_total=' + navIgnoredTotal.toString();

  void _completeLoad(String finishedUrl) {
    final d = _loadDone;
    if (d == null || d.isCompleted) return;
    if (!loadEventCompletesNav(
      finishedUrl: finishedUrl,
      pendingUrl: _pendingUrl,
      startedUrl: _startedUrl,
      startedSeq: _startedSeq,
      navSeq: _navSeq,
    )) {
      // R3.2: تشخيص — حدث متجاهل (غالباً متأخر لصفحة سابقة).
      ignoredLoadEvents++;
      navIgnoredTotal++;
      lastIgnoredUrl = finishedUrl;
      return;
    }
    d.complete();
  }

  Future<bool> _looksLoaded() async {
    try {
      final html = await currentHtml();
      return html.length > 3000;
    } catch (_) {
      return false;
    }
  }

  /// يغلق نافذة "افتح تطبيق خرائط جوجل؟" ويخفي شريط "Open app" اللي بيمنع
  /// التفاعل مع الصفحة (انظر [_dismissJs]).
  Future<void> _dismissOverlays() async {
    await Future.delayed(const Duration(milliseconds: 900));
    for (var pass = 0; pass < 3; pass++) {
      final r = await _js(_dismissJs);
      if (r.isEmpty) break;
      _t('overlay:$r');
      await Future.delayed(const Duration(milliseconds: 700));
    }
  }

  /// خطة أخيرة: استخراج روابط الأماكن من HTML الخام (تشمل بيانات التهيئة
  /// المضمنة) عندما لا تُفتح قائمة النتائج أصلاً.
  String _linksFromRawHtml(String html) {
    var text = html;
    text = text.replaceAll(r'\/', '/').replaceAll(r'\"', '"');
    final out = <Map<String, String>>[];
    final seen = <String>{};
    final patterns = [
      RegExp(r'href="([^"]*/maps/place/[^"]+)"'),
      RegExp(r'href":"([^"]*/maps/place/[^"]+)"'),
    ];
    for (final re in patterns) {
      for (final m in re.allMatches(text)) {
        var href = m.group(1)!;
        if (href.startsWith('/')) {
          href = 'https://www.google.com' + href;
        }
        if (seen.add(href)) {
          out.add({'href': href, 'aria': '', 'card': ''});
        }
        if (out.length >= 120) break;
      }
      if (out.isNotEmpty) break;
    }
    return jsonEncode(out);
  }

  int _linksCount(String json) {
    try {
      final d = jsonDecode(json);
      if (d is List) return d.length;
    } catch (_) {}
    return 0;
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

  /// عنوان الصفحة الحالي — لاستخراج ما "فهمته" جوجل (بند 1.3).
  Future<String> currentTitle() async {
    try {
      return await _js('document.title');
    } catch (_) {
      return '';
    }
  }

  /// Short description of the current page structure for diagnostics.
  Future<String> probe() async {
    final base = await _js(_probeJs);
    final ov = await _js('(function(){try{' +
        _overlayProbeBody +
        '}catch(e){return "ERR";}})()');
    return base + '\noverlay=' + ov + '\ntrace=' + searchTrace;
  }

  // ------------------------------------------------------------- search ----

  Future<SearchPage> searchPage(
    String url, {
    required bool Function() isCancelled,
    String liteQuery = '',
    // 4أ-2: الحد 60 (كان 25) — والإيقاف الذكي يوقف مبكراً عند نهاية
    // القائمة أو ثبات النتائج، فالحد الأعلى لا يكلّف شيئاً حين لا حاجة له.
    int maxRounds = 60,
  }) async {
    if (!await _ensure()) return const SearchPage('init-error', '[]', '', 0);
    var loaded = false;
    for (var attempt = 0; attempt < 3 && !loaded; attempt++) {
      if (attempt > 0) {
        await Future.delayed(Duration(seconds: 4 + attempt * 4));
        await restart();
      }
      loaded = await _go(url, Duration(seconds: attempt == 0 ? 120 : 90));
      if (isCancelled()) break;
    }
    if (!loaded) {
      final kind = _lastGoError.isEmpty ? 'load-error' : _lastGoError;
      return SearchPage(kind, '[]', '', 0);
    }
    var cls = await _classify();
    if (cls == 'consent') {
      cls = await _tryConsent();
    }
    final cur = await _url();
    if (cls != 'ok') return SearchPage(cls, '[]', cur, 0);

    _trace.clear();
    lastProbe = '';
    _t('layout:${_desktop ? 'desktop' : 'mobile'}');
    await _dismissOverlays();
    var hasFeed = await _waitForResults(isCancelled, 12, linksOnly: false);
    _t('first-wait:${hasFeed ? 'ok' : 'empty'}');

    if (!hasFeed) {
      // Google may jump straight to the place when there is one result.
      final here = await _url();
      final placeUrl = here.contains('/maps/place/') ? here : cur;
      if (placeUrl.contains('/maps/place/')) {
        final name =
            await _js("(document.querySelector('h1')||{}).innerText||''");
        final json = jsonEncode([
          {'href': placeUrl, 'aria': name.trim(), 'card': ''}
        ]);
        return SearchPage('ok', json, placeUrl, 1);
      }
      // إغلاق أي نوافذ منبثقة (مثل "افتح التطبيق") — تخطيط سطح المكتب
      // يعرض القائمة مباشرة بلا زر "عرض القائمة".
      await _dismissOverlays();
      hasFeed = await _waitForResults(isCancelled, 15, linksOnly: false);
      _t('re-wait:${hasFeed ? 'ok' : 'empty'}');
    }
    if (!hasFeed) {
      // Describe the Maps page now: the fallback below navigates away from it.
      lastProbe = await probe();
      // القائمة لم تُفتح (نافذة أو تخطيط): اقرأ الروابط من كود الصفحة الخام.
      var raw = await currentHtml();
      var links = _linksFromRawHtml(raw);
      var count = _linksCount(links);
      if (count == 0) {
        // كنز الصفحة: حالة الصفحة المضمّنة (APP_INITIALIZATION_STATE) تحمل
        // نتائج البحث نفسها (ما رسم الدبابيس) حتى لو القائمة مطوية.
        _t('state-probe:' + await _js(_stateProbeJs));
        final stateStr = await _stateText();
        if (stateStr.length > 200) {
          links = await MapsClient().liteLinksFromHtmlAsync(stateStr);
          count = _linksCount(links);
        }
        _t('state:links=' + count.toString());
      }
      if (count == 0) {
        // الحل القوي: صفحة "lite map-search" — HTML ثابتة فيها نتائج
        // البحث حتى بدون قائمة متحركة (نفس ما يستخدمه المحترفون).
        final qm = RegExp(r'/maps/search/([^/@?]+)').firstMatch(url);
        final q = liteQuery.isNotEmpty
            ? Uri.encodeComponent(liteQuery)
            : (qm == null ? '' : qm.group(1)!);
        final lite = 'https://www.google.com/search?tbm=map&hl=en&q=' + q;
        await _go(lite, const Duration(seconds: 60));
        await Future.delayed(const Duration(seconds: 2));
        raw = await currentHtml();
        links = _linksFromRawHtml(raw);
        count = _linksCount(links);
        if (count == 0) {
          links = await MapsClient().liteLinksFromHtmlAsync(raw);
          count = _linksCount(links);
        }
      }
      _t('lite:links=' + count.toString());
      // صفحة فيها روابط = صفحة ناجحة مهما كان شكل الخريطة.
      if (count > 0) return SearchPage('ok', links, cur, count);
      return SearchPage('no-feed', links, cur, count);
    }

    // Google Maps virtualizes result cards: old anchors can disappear from
    // the DOM as the user scrolls. Snapshot and merge after every movement,
    // instead of reading only the final DOM and silently losing earlier cards.
    final collected = <String, Map<String, dynamic>>{};
    Future<void> captureVisibleLinks() async {
      final raw = await _js(_linksJs);
      try {
        final decoded = jsonDecode(raw);
        if (decoded is! List) return;
        for (final item in decoded) {
          if (item is! Map) continue;
          final href = (item['href'] ?? '').toString().trim();
          if (href.isEmpty) continue;
          collected.putIfAbsent(href, () => Map<String, dynamic>.from(item));
        }
      } catch (_) {
        // A transient DOM/script error should not discard snapshots already read.
      }
    }

    await captureVisibleLinks();
    var stableRounds = 0;
    var stopReason = 'max-rounds';
    var lastUniqueCount = collected.length;
    for (var round = 0; round < maxRounds && !isCancelled(); round++) {
      final step = 1000 + _rng.nextInt(1000);
      final toBottom = round % 4 == 3;
      await _js(
        "(function(){$_feedFn $_feedFnWide var f=gmFeedW();"
        "${toBottom ? '(f?f.scrollTo(0,f.scrollHeight):window.scrollTo(0,document.body.scrollHeight));' : '(f?f.scrollBy(0,$step):window.scrollBy(0,$step));'}"
        "return 1;})()",
      );
      await Future.delayed(Duration(milliseconds: 1100 + _rng.nextInt(900)));
      await captureVisibleLinks();

      final end = await _js(
          "(function(){$_feedFn $_feedFnWide var f=gmFeedW();var t=(f||document.body).innerText||'';return (t.indexOf(\"reached the end\")>=0||t.indexOf('نهاية القائمة')>=0||t.indexOf('وصلت إلى النهاية')>=0)?'1':'0';})()");
      if (end == '1') {
        stopReason = 'end-of-list';
        break;
      }
      final atBottom = await _js(
          "(function(){$_feedFn $_feedFnWide var f=gmFeedW();if(!f)return '1';return (f.scrollTop+f.clientHeight>=f.scrollHeight-8)?'1':'0';})()");
      if (atBottom == '1' && stableRounds >= 2) {
        stopReason = 'bottom-stable';
        break;
      }

      if (collected.length == lastUniqueCount) {
        stableRounds++;
        if (stableRounds >= 5) {
          stopReason = 'stable-5';
          break;
        }
      } else {
        stableRounds = 0;
        lastUniqueCount = collected.length;
      }
    }

    if (isCancelled()) stopReason = 'cancelled';
    // تشخيص فقط: عدد بطاقات النتائج المرئية بعد التمرير.
    // -1 يعني فشل الاستعلام (لا تحذير ولا عرض بالسجل).
    var articles = -1;
    try {
      final a = await _js(r'''(function(){try{return (document.querySelectorAll('div[role="article"]').length||0).toString();}catch(e){return '-1';}})()''');
      articles = int.tryParse(a.trim()) ?? -1;
    } catch (_) {}
    final links = jsonEncode(collected.values.toList());
    final count = collected.length;
    return SearchPage(count > 0 ? 'ok' : 'no-data', links, await _url(), count,
        stopReason: stopReason, articles: articles);
  }

  /// تشخيص كنز الصفحة: هل حالة الصفحة المضمّنة تحوي أسماء النتائج
  /// وهواتفها؟ (نتائج البحث تُحمَّل للذاكرة لرسم الدبابيس حتى لو القائمة مطوية).
  static const String _stateProbeJs = r'''
(function(){
  try{
    var st=window.APP_INITIALIZATION_STATE;
    if(!st)return 'no-state';
    var s='';
    try{s=JSON.stringify(st);}catch(e){s=''+st;}
    var fid=(s.match(/0x[0-9a-fA-F]+:0x[0-9a-fA-F]+/)||[''])[0];
    var chij=(s.match(/ChIJ[A-Za-z0-9_-]{8,}/)||[''])[0];
    var phone=(s.match(/\+?\d[\d ()-]{8,}\d/)||[''])[0];
    return 'len:'+s.length+' fid:'+fid+' chij:'+chij+' phone:'+phone;
  }catch(e){return 'err';}
})()''';

  /// نص حالة الصفحة المضمّنة (محدود الحجم) — يُغذّى نفس مستخرج الأسماء.
  Future<String> _stateText() async {
    return await _js(
        "(function(){try{var st=window.APP_INITIALIZATION_STATE;if(!st)return '';var s='';try{s=JSON.stringify(st);}catch(e){s=''+st;}return s.slice(0,200000);}catch(e){return '';}})()");
  }



  /// Waits until the results are readable: place links in the page (and, when
  /// [linksOnly] is false, a role=feed container also counts, which is what
  /// the desktop layout shows). Returns false when nothing appeared.
  Future<bool> _waitForResults(bool Function() isCancelled, int tries,
      {required bool linksOnly}) async {
    final js = linksOnly
        ? "document.querySelectorAll('a[href*=\"/maps/place/\"]').length>0?'1':'0'"
        : "(function(){$_feedFn return (gmFeed()||document.querySelector('a[href*=\"/maps/place/\"]'))?'1':'0';})()";
    for (var i = 0; i < tries && !isCancelled(); i++) {
      if (await _js(js) == '1') return true;
      await Future.delayed(const Duration(milliseconds: 800));
    }
    return false;
  }



  // ------------------------------------------------------------ details ----

  Future<PlaceDetails> placeDetails(String url) async {
    if (!await _ensure()) return const PlaceDetails();
    if (!await _go(url, const Duration(seconds: 90))) {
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
          "document.querySelector('[data-item-id],a[href^=\"tel:\"],[aria-label^=\"Phone:\"],[aria-label^=\"Address:\"],[aria-label^=\"الهاتف\"],[aria-label^=\"العنوان\"],[jsaction*=\"pane.website\"]')?'1':'0'");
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
        phone2: g('phone2'),
        hours: g('hours'),
        plus: g('plus'),
      );
    } catch (_) {
      return const PlaceDetails();
    }
  }

  // --------------------------------------------------------- other sites ----

  /// Renders a normal website (JavaScript executed) and returns its HTML.
  Future<String?> renderSite(String url) async {
    if (!await _ensure()) return null;
    if (!await _go(url, const Duration(seconds: 25))) return null;
    await Future.delayed(const Duration(milliseconds: 2500));
    for (var i = 0; i < 2; i++) {
      await _js('window.scrollBy(0, document.body.scrollHeight);');
      await Future.delayed(const Duration(milliseconds: 1200));
    }
    // حدّ الحجم: مليونا حرف فقط لصفحات الشركات (بند 3) — صفحات جوجل
    // تبقى بـcurrentHtml() غير المحدودة.
    final html = await _js(
        '(function(){try{return document.documentElement.outerHTML.slice(0,2000000);}catch(e){return "";}})()');
    return html.isEmpty ? null : html;
  }

  /// تفريغ الصفحة من الذاكرة بين مواقع الشركات (بند 3) — يُتجاهل الفشل.
  Future<void> clearPage() async {
    try {
      final c = _c;
      if (c == null) return;
      await c.loadUrl(urlRequest: URLRequest(url: WebUri('about:blank')));
      await Future.delayed(const Duration(milliseconds: 300));
    } catch (_) {}
  }
}
