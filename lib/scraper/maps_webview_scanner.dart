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
  /// Fingerprint rule: the default is the device's own WebView User-Agent.
  // The desktop option (opt-in) sends a Windows Chrome UA — a deliberate,
  // user-chosen fallback, not a silent switch.
  /// A desktop UA running inside an Android WebView is a hard contradiction
  /// (touch screen + mobile GPU + Windows UA) and is one of the strongest bot
  /// signals Google uses. So [desktop] is false by default and, when false, we
  /// send no User-Agent at all and let the WebView report the device's own.
  ///
  /// [desktop] is therefore used for the desktop *layout* only: the Android
  /// WebView can be told to pretend it is not touch capable (`hover: hover`,
  /// no touch points), which makes Google render the desktop Maps layout while
  /// the real device User-Agent is still sent.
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
  var o={web:"",phone:"",addr:"",rating:"",reviews:"",cat:"",name:""};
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

  /// Finds the "View list" control of the mobile Maps layout. Only short
  /// labels (<= 40 chars) are accepted: a big container that merely *contains*
  /// the words "View list" somewhere in its text is not the button, and
  /// clicking its centre does nothing. The smallest matching element wins and
  /// is lifted to its clickable ancestor (button / link) when there is one.
  static const String _listBtnFn = r'''function gmListBtn(){
  var want=['view list','show list','عرض القائمة','إظهار القائمة','عرض النتائج','قائمة النتائج'];
  var els=document.querySelectorAll('button,[role="button"],[role="link"],a,div[jsaction],span');
  var best=null,bl=1e9;
  for(var i=0;i<els.length&&i<3000;i++){
    var e=els[i];
    var t=((e.innerText||'')+' '+(e.getAttribute('aria-label')||'')).toLowerCase().replace(/\s+/g,' ').trim();
    if(!t||t.length>40)continue;
    var ok=false;
    for(var k=0;k<want.length;k++){if(t.indexOf(want[k])>=0){ok=true;break;}}
    if(!ok)continue;
    var r=e.getBoundingClientRect();
    if(r.width<8||r.height<8)continue;
    if(t.length<bl){best=e;bl=t.length;}
  }
  if(!best)return null;
  var c=null;
  try{c=best.closest('button,[role="button"],a,[role="link"]');}catch(x){}
  return c||best;
}''';

  /// Taps the list button. Returns: none | covered:<what covers it> | clicked.
  /// It checks (elementFromPoint) that the button is really the element on top
  /// before tapping, removes an empty full-screen scrim if that is what covers
  /// it, and sends ONE click at the end (two clicks would open and re-close
  /// the list).
  static const String _openListBody = r'''
  var e=gmListBtn();
  if(!e)return 'none';
  function ctr(el){var r=el.getBoundingClientRect();return [r.left+r.width/2,r.top+r.height/2];}
  var c=ctr(e);
  if(c[1]<0||c[1]>window.innerHeight||c[0]<0||c[0]>window.innerWidth){
    try{e.scrollIntoView({block:'center'});}catch(x0){}
    c=ctr(e);
  }
  var x=c[0],y=c[1];
  var hit=null;
  try{hit=document.elementFromPoint(x,y);}catch(x1){}
  function blocked(h){return !!(h&&h!==e&&!e.contains(h)&&!h.contains(e));}
  // أخفِ كل طبقة تغطي الزر (نافذة/حجاب) مهما كان طول نصها — حتى 3 طبقات.
  for(var k=0;k<3&&blocked(hit);k++){
    try{hit.style.pointerEvents='none';}catch(x2){}
    try{hit.setAttribute('aria-hidden','true');}catch(x2b){}
    try{hit=document.elementFromPoint(x,y);}catch(x3){}
  }
  if(blocked(hit)){
    return 'covered:'+(((hit.innerText||hit.getAttribute('aria-label')||hit.tagName)+'').replace(/\s+/g,' ').slice(0,40));
  }
  var o={bubbles:true,cancelable:true,composed:true,clientX:x,clientY:y,pointerType:'touch',isPrimary:true};
  try{e.dispatchEvent(new PointerEvent('pointerdown',o));}catch(e1){}
  try{
    var tch=new Touch({identifier:1,target:e,clientX:x,clientY:y});
    e.dispatchEvent(new TouchEvent('touchstart',{bubbles:true,cancelable:true,touches:[tch],targetTouches:[tch],changedTouches:[tch]}));
  }catch(e2){}
  try{e.dispatchEvent(new MouseEvent('mousedown',o));}catch(e3){}
  try{e.dispatchEvent(new PointerEvent('pointerup',o));}catch(e4){}
  try{
    var tch2=new Touch({identifier:1,target:e,clientX:x,clientY:y});
    e.dispatchEvent(new TouchEvent('touchend',{bubbles:true,cancelable:true,touches:[],targetTouches:[],changedTouches:[tch2]}));
  }catch(e5){}
  try{e.dispatchEvent(new MouseEvent('mouseup',o));}catch(e6){}
  try{e.click();}catch(e7){}
  return 'clicked';
''';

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
  var e=gmListBtn();
  if(e){
    var r=e.getBoundingClientRect();
    var x=r.left+r.width/2,y=r.top+r.height/2;
    var hit=null;
    try{hit=document.elementFromPoint(x,y);}catch(z){}
    out.list={found:true,v:vis(e),x:Math.round(x),y:Math.round(y),tag:e.tagName,
      covered:!!(hit&&hit!==e&&!e.contains(hit)&&!hit.contains(e)),
      hit:hit?((hit.tagName||'')+':'+((hit.innerText||'').replace(/\s+/g,' ').slice(0,20))):''};
  }else{out.list={found:false};}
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
        // null = the WebView sends the device's own User-Agent, which is what
        // keeps the fingerprint consistent (mobile UA on a mobile device).
        // In desktop mode the desktop UA is only sent together with the
        // matching media features below, so UA and layout agree.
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
      shouldInterceptRequest: (controller, request) async {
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
      onLoadStop: (c, u) {
        final d = _loadDone;
        if (d != null && !d.isCompleted) d.complete();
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
  ///
  /// [desktop] switches the layout of the new session (default: keep the
  /// current one). The device User-Agent is kept when [desktop] is false.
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
    final done = Completer<void>();
    _loadDone = done;
    try {
      await c.loadUrl(urlRequest: URLRequest(url: WebUri(url)));
      await done.future.timeout(timeout);
    } on TimeoutException {
      _lastGoError = 'timeout';
      try {
        await c.stopLoading();
      } catch (_) {}
      return false;
    } catch (_) {
      _lastGoError = 'nav-error';
      return false;
    }
    if (!_loadError) return true;
    // فحص أخير: أحياناً يصل خطأ بعد تحميل الصفحة فعلاً — نتأكد من المحتوى.
    return await _looksLoaded();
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

  /// Short description of the current page structure for diagnostics.
  Future<String> probe() async {
    final base = await _js(_probeJs);
    final ov = await _js('(function(){try{' +
        _listBtnFn +
        _overlayProbeBody +
        '}catch(e){return "ERR";}})()');
    return base + '\noverlay=' + ov + '\ntrace=' + searchTrace;
  }

  // ------------------------------------------------------------- search ----

  Future<SearchPage> searchPage(
    String url, {
    required bool Function() isCancelled,
    String liteQuery = '',
    int maxRounds = 25,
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
      // Mobile Maps opens on the map with the results list collapsed behind
      // "View list" / "عرض القائمة", often with an "Open the app?" dialog on
      // top. Close the dialog, check that nothing covers the button, tap it
      // once and wait for the place links to appear.
      for (var round = 0; round < 3 && !hasFeed && !isCancelled(); round++) {
        await _dismissOverlays();
        final res = await _openResultsList();
        _t('open-list#${round + 1}:$res');
        if (res == 'clicked') {
          hasFeed = await _waitForResults(isCancelled, 10, linksOnly: true);
          _t('after-click:${hasFeed ? 'ok' : 'no-links'}');
          // لا تنقر مرتين والقائمة مفتوحة (تُغلقها) — إعادة النقر آمنة
          // فقط لو الزر لسه "عرض القائمة" (القائمة لم تُفتح).
          if (hasFeed || !await _listBtnVisible()) break;
        }
        // 'none' (button not rendered yet) or 'covered:...' → wait, retry.
        await Future.delayed(const Duration(seconds: 2));
      }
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
          links = MapsClient().liteLinksFromHtml(stateStr);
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
          links = MapsClient().liteLinksFromHtml(raw);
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
    var card0Done = false;
    // بطاقات القائمة المفتوحة (article) — للجوال بلا روابط href: الاسم
    // أول سطر والهاتف والتقييم بالنص.
    Future<void> captureCards() async {
      final raw2 = await _js(_cardsJs);
      try {
        final decoded = jsonDecode(raw2);
        if (decoded is! List) return;
        for (final item in decoded) {
          if (item is! String || item.trim().isEmpty) continue;
          final entry = MapsClient().parseCardText(item);
          if (entry == null) continue;
          collected.putIfAbsent('card:' + (entry['aria'] ?? ''),
              () => Map<String, dynamic>.from(entry));
        }
        if (!card0Done && collected.keys.any((k) => k.startsWith('card:'))) {
          card0Done = true;
          _t('card0:' + await _js(_card0Js));
        }
      } catch (_) {}
    }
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
    await captureCards();
    var stableRounds = 0;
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
      await captureCards();

      final end = await _js(
          "(function(){$_feedFn $_feedFnWide var f=gmFeedW();var t=(f||document.body).innerText||'';return (t.indexOf(\"reached the end\")>=0||t.indexOf('نهاية القائمة')>=0||t.indexOf('وصلت إلى النهاية')>=0)?'1':'0';})()");
      if (end == '1') break;
      final atBottom = await _js(
          "(function(){$_feedFn $_feedFnWide var f=gmFeedW();if(!f)return '1';return (f.scrollTop+f.clientHeight>=f.scrollHeight-8)?'1':'0';})()");
      if (atBottom == '1' && stableRounds >= 2) break;

      if (collected.length == lastUniqueCount) {
        stableRounds++;
        if (stableRounds >= 5) break;
      } else {
        stableRounds = 0;
        lastUniqueCount = collected.length;
      }
    }

    final links = jsonEncode(collected.values.toList());
    final count = collected.length;
    return SearchPage(count > 0 ? 'ok' : 'no-data', links, await _url(), count);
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

  /// بطاقات القائمة المفتوحة (article): نص كل بطاقة — الاسم أول سطر
  /// والهاتف والتقييم بالنص (بطاقات الجوال بلا روابط href).
  static const String _cardsJs = r'''
(function(){
  var out=[];
  var els=document.querySelectorAll('article,[role="article"]');
  for(var i=0;i<els.length&&i<40;i++){
    var t=(els[i].innerText||'').replace(/\n{2,}/g,'\n').trim();
    if(t)out.push(t);
  }
  return JSON.stringify(out);
})()''';

  /// لتشخيص التقرير: بنية أول بطاقة (وسوم + aria) حتى لو تغيّر شكل جوجل.
  static const String _card0Js = r'''
(function(){
  var e=document.querySelector('article,[role="article"]');
  if(!e)return 'none';
  var kids=e.querySelectorAll('*');
  var tags=[];
  for(var i=0;i<kids.length&&i<12;i++){
    tags.push(kids[i].tagName.toLowerCase()+(kids[i].getAttribute('aria-label')?('[aria='+kids[i].getAttribute('aria-label').slice(0,20)+']'):''));
  }
  return e.tagName+' '+tags.join('>')+' || '+(e.innerText||'').replace(/\n/g,' | ').slice(0,180);
})()''';

  /// هل زر "عرض القائمة" لسه ظاهر؟ (اختفى = القائمة انفتحت والزر صار "عرض الخريطة")
  Future<bool> _listBtnVisible() async {
    return (await _js(_listBtnFn + ";gmListBtn()?'1':'0'")) == '1';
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

  /// Taps the "View list" / "عرض القائمة" control (see [_openListBody]).
  /// Returns 'none' | 'covered:...' | 'clicked'.
  Future<String> _openResultsList() async {
    final r = await _js(
        '(function(){try{' + _listBtnFn + _openListBody + '}catch(e){return "err";}})()');
    return r.isEmpty ? 'err' : r;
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
    final html = await currentHtml();
    return html.isEmpty ? null : html;
  }
}
