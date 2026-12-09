import 'dart:async';
import 'dart:convert';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// صفحة محمّلة: HTML + روابط الأماكن مع أسمائها (aria-label).
class RenderedPage {
  final String html;
  final String linksJson;

  const RenderedPage(this.html, this.linksJson);
}

/// المحرك الأساسي: يفتح صفحة البحث في متصفح حقيقي مخفي،
/// ينتظر اكتمال التحميل وينزّل كل النتائج بالتمرير،
/// ثم يعيد HTML المحمّل + روابط الأماكن بأسمائها الحقيقية.
class WebViewMapsScanner {

  static const String _linksJs =
      "(function(){try{var out=[];for(var i=0;i<document.links.length;i++){var a=document.links[i];var h=a.href||'';if(h.indexOf('/maps/place/')>=0){var p=a.parentElement;var t='';try{t=p&&p.innerText?p.innerText.slice(0,150):'';}catch(e){}out.push({href:h,aria:a.getAttribute('aria-label')||'',card:t});}if(out.length>=120){break;}}return JSON.stringify(out);}catch(e){return 'ERR:'+(e&&e.message?e.message:'unknown');}})()";
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36';

  static const String _detailJs =
      '(function(){var o={web:"",phone:"",addr:""};'
      'var w=document.querySelector("a[data-item-id=authority]");if(w){o.web=w.href||"";}'
      'var p=document.querySelector("button[data-item-id^=phone]");if(p){o.phone=p.getAttribute("aria-label")||"";}'
      'var a=document.querySelector("button[data-item-id=address]");if(a){o.addr=a.getAttribute("aria-label")||"";}'
      'return JSON.stringify(o);})()';

  /// زيارة صفحة تفاصيل المكان واستخراج الهاتف/الموقع/العنوان.
  Future<Map<String, String>> fetchPlaceDetails(
    String url, {
    Duration timeout = const Duration(seconds: 25),
  }) async {
    final completer = Completer<Map<String, String>>();
    final headless = HeadlessInAppWebView(
      initialUrlRequest: URLRequest(url: WebUri(url)),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        userAgent: _userAgent,
        useShouldOverrideUrlLoading: false,
        transparentBackground: true,
      ),
      onLoadStop: (controller, url) async {
        await Future.delayed(const Duration(milliseconds: 1800));
        try {
          final res = await controller.evaluateJavascript(source: _detailJs);
          final map = <String, String>{};
          if (res != null) {
            final decoded = jsonDecode(res.toString()) as Map<String, dynamic>;
            decoded.forEach((k, v) {
              map[k] = v.toString();
            });
          }
          if (!completer.isCompleted) completer.complete(map);
        } catch (_) {
          if (!completer.isCompleted) completer.complete(<String, String>{});
        }
      },
      onReceivedError: (controller, request, error) {
        if (!completer.isCompleted) completer.complete(<String, String>{});
      },
    );
    try {
      await headless.run();
      return await completer.future
          .timeout(timeout, onTimeout: () => <String, String>{});
    } catch (_) {
      return <String, String>{};
    } finally {
      try {
        await headless.dispose();
      } catch (_) {}
    }
  }

  Future<RenderedPage?> fetchRenderedPage(
    String url, {
    Duration timeout = const Duration(seconds: 60),
    Duration settle = const Duration(seconds: 3),
    int scrollRounds = 8,
  }) async {
    final completer = Completer<RenderedPage?>();
    late final HeadlessInAppWebView headless;

    headless = HeadlessInAppWebView(
      initialUrlRequest: URLRequest(url: WebUri(url)),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        userAgent: _userAgent,
        useShouldOverrideUrlLoading: false,
        mediaPlaybackRequiresUserGesture: false,
        transparentBackground: true,
      ),
      onLoadStop: (controller, url) async {
        // انتظر قليلاً لتنزّل البيانات الديناميكية داخل الصفحة
        await Future.delayed(settle);
        // تمرير تلقائي داخل قائمة النتائج لتحميل كل الدفعات
        const scrollJs =
            "(function(){var f=document.querySelector('div[role=feed]');"
            "if(f){f.scrollBy(0,4000);return 'feed';}"
            "window.scrollBy(0,4000);return 'win';})()";
        for (var i = 0; i < scrollRounds; i++) {
          try {
            await controller.evaluateJavascript(source: scrollJs);
          } catch (_) {}
          await Future.delayed(const Duration(milliseconds: 1200));
        }
        try {
          final html = await controller.evaluateJavascript(
              source: 'document.documentElement.outerHTML');
          final links = await controller.evaluateJavascript(source: _linksJs);
          if (!completer.isCompleted) {
            completer.complete(RenderedPage(
              html == null ? '' : html.toString(),
              links == null ? '[]' : links.toString(),
            ));
          }
        } catch (_) {
          if (!completer.isCompleted) completer.complete(null);
        }
      },
      onReceivedError: (controller, request, error) {
        if (!completer.isCompleted) completer.complete(null);
      },
    );

    try {
      await headless.run();
      return await completer.future
          .timeout(timeout, onTimeout: () => null);
    } catch (_) {
      return null;
    } finally {
      try {
        await headless.dispose();
      } catch (_) {}
    }
  }
}