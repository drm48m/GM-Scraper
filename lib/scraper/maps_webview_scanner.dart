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
    Duration timeout = const Duration(seconds: 35),
    Duration settle = const Duration(seconds: 3),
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
      onReceivedError: (controller, url, code, message) {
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
