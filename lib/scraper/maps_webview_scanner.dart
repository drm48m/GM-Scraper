import 'dart:async';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// المحرك الاحتياطي: يفتح صفحة البحث في متصفح حقيقي مخفي،
/// ينتظر اكتمال التحميل، ثم يعيد HTML المحمّل لاستخراج النتائج منه.
class WebViewMapsScanner {
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36';

  Future<String?> fetchRenderedHtml(
    String url, {
    Duration timeout = const Duration(seconds: 60),
    Duration settle = const Duration(seconds: 3),
    int scrollRounds = 8,
  }) async {
    final completer = Completer<String?>();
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
          if (!completer.isCompleted) {
            completer.complete(html == null ? null : html.toString());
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
