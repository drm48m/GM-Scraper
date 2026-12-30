part of 'scraper_state.dart';

// M5c — وحدة تنسيق البحث ككلاس حقيقي: الجسوم كما هي حرفاً.

/// 4أ-1 (عامة للاختبار): ربعيات المنطقة المزدحمة — المركز ± نصف قطر
/// (ربع خطوة الشبكة 0.05). عمق واحد فقط — لا انفجار للطلبات.
List<List<double>> splitQuadrants(List<double> center) {
  const d = 0.0125;
  return [
    [center[0] - d, center[1] - d],
    [center[0] - d, center[1] + d],
    [center[0] + d, center[1] - d],
    [center[0] + d, center[1] + d],
  ];
}

/// 4أ-1 (عامة للاختبار): هل المنطقة مزدحمة وتستحق التقسيم؟
/// الإشارة الوحيدة الموثوقة: التمرير بلغ حدّه والنتائج ما زالت تأتي
/// (max-rounds)، أو عدد النتائج قارب حد جوجل (~60).
bool shouldSplitArea({
  required String status,
  required String stopReason,
  required int count,
}) {
  if (status != 'ok') return false;
  return stopReason == 'max-rounds' || count >= 50;
}

class SearchCoordinator extends ScrapeUnit {
  SearchCoordinator(super.state);

  /// إصلاح (2026-12-29) — عامة للاختبار: نقطة الاستئناف الآمنة —
  /// لا يتجاوز الحفظ أقدم خطوة فاشلة ما زالت مفتوحة (الظل المحلي
  /// كان يضيّعها فتُتخطّى بالاستئناف بعد الإلغاء/الانقطاع).
  int safeResumeIndex(int current) {
    if (failedAreas.isEmpty) return current;
    var lowest = failedAreas.first;
    for (final f in failedAreas) {
      if (f < lowest) lowest = f;
    }
    return current < lowest ? current : lowest;
  }

  Future<void> _phaseSearch(
      MapsClient maps, MapsBrowser browser, int startPoint) async {
    phaseLabel = 'البحث';
    state._memLog('search');
    List<double>? center;
    if (jobCity.isNotEmpty) {
      try {
        center = await maps.geocode(jobCity);
      } catch (_) {
        center = null;
      }
      // M7/الخطأ 7: مركز محفوظ من تشغيل سابق — الاستئناف لا يفقد الشبكة.
      if (center == null && cityCenter.isNotEmpty) {
        final parts = cityCenter.split(',');
        final lat = double.tryParse(parts.isNotEmpty ? parts[0] : '');
        final lng = double.tryParse(parts.length > 1 ? parts[1] : '');
        if (lat != null && lng != null) {
          center = [lat, lng];
          _log('📍 استخدام إحداثيات المدينة المحفوظة', phase: 'prep');
        }
      }
      if (center == null) {
        lastError =
            'ما لقيت إحداثيات "$jobCity" — رح أبحث بمنطقة وحدة (نطاق البحث ما رح يتطبق)';
        status = 'تحذير: ما لقيت المدينة — البحث بمنطقة وحدة';
        _notify();
      }
    }

    if (center != null) cityCenter = '${center[0]},${center[1]}';
    final points = <List<double>?>[];
    if (center == null) {
      points.add(null);
    } else {
      const step = 0.05;
      final n = jobGrid < 1 ? 1 : jobGrid;
      for (var i = 0; i < n; i++) {
        for (var j = 0; j < n; j++) {
          points.add([
            center[0] + (i - (n - 1) / 2) * step,
            center[1] + (j - (n - 1) / 2) * step,
          ]);
        }
      }
      // Snake order: area 1 -> 2 -> 3 in a row, then back, instead of a random
      // jump across the city. Google sees the same number of requests either
      // way, but the movement looks like a person panning the map.
      if (settings.gridOrder != 'random') {
        for (var i = 0; i < n; i++) {
          final row = points.sublist(i * n, i * n + n);
          if (i.isOdd) {
            final rev = row.reversed.toList();
            points.setRange(i * n, i * n + n, rev);
          }
        }
      }
    }

    // R4 «الكلمات المتعددة»: كل كلمة تُبحث على حدة بنفس الشبكة — والنتائج
    // تُدمج بلا تكرار (نفس المكان بكلمتين = بطاقة واحدة بكلمتيه).
    final keywords = parseKeywords(jobQuery);
    // Older saved jobs sometimes used the full Maps URL as placeId. Normalize
    // those identities before comparing new results, otherwise resuming a job
    // can add the same business a second time under its newer feature id.
    // R4: خريطة الهوية ← المكان — الكلمات المتعددة تضيف كلمات لا بطاقات.
    final byKey = <String, Lead>{};
    for (final lead in leads) {
      final key = _identityFor(lead);
      if (key.isNotEmpty) {
        lead.placeId = key;
        byKey[key] = lead;
      }
    }

    final cityMissing = cityNotFound(jobCity, center);
    _log(
        cityMissing
            ? '⚠️ ما انلقت المدينة — بحث بمنطقة وحدة'
            : 'المدينة: ' +
                (jobCity.isEmpty ? 'منطقة وحدة' : jobCity) +
                ' — ' +
                points.length.toString() +
                ' منطقة بحث' +
                (keywords.length > 1
                    ? ' × ' + keywords.length.toString() + ' كلمات'
                    : ''),
        phase: 'prep',
        level: cityMissing ? 'warn' : 'info');

    // R4: خطوة مسطّحة = (كلمة × منطقة) — الاستئناف يبدأ من الخطوة المحفوظة.
    final totalSteps = keywords.length * points.length;
    var stopAll = false;
    for (var g = startPoint; g < totalSteps; g++) {
      if (cancelled || _halted) break;
      final kwIdx = g ~/ points.length;
      final p = g % points.length;
      final kw = keywords[kwIdx];
      jobKeywordIndex = kwIdx;
      status = 'البحث في خرائط جوجل (كلمة ' +
          (kwIdx + 1).toString() +
          '/' +
          keywords.length.toString() +
          ' — منطقة ' +
          (p + 1).toString() +
          '/' +
          points.length.toString() +
          ')...';
      progress = 0.05 + 0.35 * g / totalSteps;
      _notify();

      // الإحداثيات تثبت المنطقة بدقة؛ صيغة "in المدينة" تدفع جوجل
      // لإعادة صياغة الاستعلام وتبديل المنطقة — تُستخدم فقط بدون إحداثيات.
      final searchQuery = (center != null || jobCity.isEmpty)
          ? kw
          : kw + ' in ' + jobCity;
      // 4أ-1: النقطة الأساسية أولاً — والربعيات تُضاف فقط إذا كانت
      // المنطقة مزدحمة (انظر shouldSplitArea). عمق واحد فقط.
      final subPts = <List<double>?>[points[p]];
      for (var si = 0; si < subPts.length; si++) {
        if (cancelled || _halted) break;
        final pt = subPts[si];
      final url = MapsClient.buildSearchUrl(searchQuery,
          lat: pt?[0], lng: pt?[1], hl: settings.language);
      if (settings.debugMode) {
        _debug('url: ' + url + '\n');
        // R3.2/AC6: مجموع الأحداث المتجاهلة بالتقرير.
        _debug(browser.navDiagnostics() + '\n');
      }
      var page = state._usable(await state._searchWithRetry(browser, url,
          liteQuery: kw + (jobCity.isEmpty ? '' : ' in ' + jobCity)));
      if (page == null) {
        stopAll = true;
        break;
      }

      // The result list sometimes does not render (slow page, layout change).
      // Wait and retry the same area on the SAME browser session — we never
      // switch the device User-Agent. How many retries happen, and whether an
      // empty area is skipped, is controlled from the settings.
      final maxNoFeedRetries = settings.noFeedAction == 'once' ? 1 : 2;
      for (var r = 0;
          page != null &&
              page.status == 'no-feed' &&
              r < maxNoFeedRetries &&
              settings.noFeedAction != 'skip' &&
              settings.noFeedAction != 'stop';
          r++) {
        if (settings.debugMode) {
          _debug('no-feed — إعادة المحاولة ${r + 1} من $maxNoFeedRetries بعد انتظار\n');
        }
        // The failure is deterministic (same page, same layout), so a long
        // wait does not help: a short pause, then a fresh load of the page.
        final waited = await _sleep(Duration(seconds: 4 + _rng.nextInt(5)),
            label: 'ما ظهرت قائمة النتائج — إعادة تحميل الصفحة بعد');
        _log('🔄 إعادة محاولة — انتظار ثم إعادة الجلب', phase: 'search', level: 'warn');
        if (!waited) break;
        page = state._usable(await state._searchWithRetry(browser, url,
            liteQuery: kw + (jobCity.isEmpty ? '' : ' in ' + jobCity)));
      }
      if (page == null) {
        stopAll = true;
        break;
      }

      // بند 1.3: "جوجل فهمتها كـ" — أول منطقة ناجحة فقط.
      final meta = state.jobById(activeJobId);
      if (meta != null && meta.googleInterpretedAs.isEmpty && page.count > 0) {
        final t = await browser.currentTitle();
        meta.googleInterpretedAs = extractInterpretedAs(t);
      }

      lastPageType = page.status;
      if ((page.status == 'no-feed' || page.status == 'no-data') &&
          settings.debugMode &&
          _probesLeft > 0) {
        _probesLeft--;
        _debug('trace: ${browser.searchTrace}\n');
        _debug('probe(search): ${browser.lastProbe.isNotEmpty ? browser.lastProbe : await browser.probe()}\n');
      }
      if (page.status == 'no-feed') {
        _noFeedStrikes++;
        // One empty area can be normal (sea, desert). Stop when nothing was
        // found yet, or when it happens twice in a row.
        final giveUp = leads.isEmpty || _noFeedStrikes >= 2;
        if (settings.noFeedAction == 'stop' && giveUp) {
          lastError = state._noFeedMessage();
          status = 'توقف: ما ظهرت قائمة النتائج';
          _halted = true;
      _haltedByGoogle = true;
          stopAll = true;
          break;
        }
        if (giveUp && settings.noFeedAction == 'skip') {
          // Skip only this area; the job keeps going and is not marked as
          // halted. The report still shows how many areas were empty.
          _debug('منطقة ${p + 1}: تخطّي (ما ظهرت القائمة)\n');
          _noFeedStrikes = 0;
          await state._saveJobThrottled('search', safeResumeIndex(g + 1));
          _notify();
          if (!await state._afterGooglePage()) {
            stopAll = true;
            break;
          }
          continue;
        }
        if (giveUp) {
          lastError = state._noFeedMessage();
          status = 'توقف: ما ظهرت قائمة النتائج';
          _halted = true;
      _haltedByGoogle = true;
          stopAll = true;
          break;
        }
      }
      if (page.status == 'consent') {
        lastError =
            'جوجل عرضت صفحة موافقة ولم أقدر أتجاوزها — جرّب شبكة ثانية أو افتح خرائط جوجل مرة بالمتصفح';
        status = 'توقف: صفحة موافقة من جوجل';
        _halted = true;
      _haltedByGoogle = true;
        stopAll = true;
        break;
      }
      // إلغاء المستخدم ليس خطأ — لا نُظهر "تعذر تحميل الصفحة" (بند 6.2).
      if (!cancelled &&
          (page.status == 'load-error' ||
              page.status == 'timeout' ||
              page.status == 'nav-error' ||
              page.status == 'page-error' ||
              page.status == 'init-error')) {
        lastError = state._pageStatusMessage(page.status) +
            (browser.lastErrorDetail.isEmpty
                ? ''
                : ' [${browser.lastErrorDetail}]');
        // M7/الخطأ 5: منطقة فشلت تُسجَّل — لا تُحسب "خلصت" بصمت.
        if (!failedAreas.contains(g)) failedAreas.add(g);
      }

      var found = maps.parseLinks(page.linksJson);
      if (found.isEmpty && page.status != 'load-error') {
    found = await maps.parseHtmlLinksAsync(await browser.currentHtml());
      }
      var fresh = 0;
      var cached = 0;
      var dupSkipped = 0;
      for (final l in found) {
        final key = _identityFor(l);
        final existing = key.isEmpty ? null : byKey[key];
        if (key.isEmpty || existing != null) {
          // R4: المكان مكتشف بكلمة أخرى — نضيف الكلمة لا بطاقة ثانية.
          existing?.addSourceKeyword(kw);
          dupSkipped++;
          continue;
        }
        l.placeId = key;
        l.addSourceKeyword(kw);
        // R4b: تاريخ ومدينة الجمع — تتبع كامل لكل صفّة.
        l.collectedAt = DateTime.now().toIso8601String().substring(0, 10);
        l.sourceCity = jobCity;
        if (_applyCache(l)) {
          cached++;
        } else {
          fresh++;
        }
        leads.add(l);
        byKey[key] = l;
      }
      freshCount += fresh;
      cachedCount += cached;
      _log('📋 ' +
          (keywords.length > 1 ? 'كلمة ' + kw + ' — ' : '') +
          'منطقة ' +
          (p + 1).toString() +
          '/' +
          points.length.toString() +
          ': ' +
          found.length.toString() +
          ' منشأة — ' +
          fresh.toString() +
          ' جديدة، ' +
          cached.toString() +
          ' من الكاش (بدون فتح صفحاتها)' +
          (fresh == 0 && cached > 0 ? ' — جوجل رجّعت أماكن معروفة فقط' : ''),
          phase: 'search',
          level: fresh > 0 ? 'success' : 'info');
      _log('روابط خام ' +
          page.count.toString() +
          ' ← فريدة ' +
          (found.length - dupSkipped).toString() +
          ' — وقف التمرير: ' +
          MapsClient.stopReasonText(page.stopReason) +
          (page.articles >= 0
              ? ' — بطاقات بالصفحة: ' + page.articles.toString()
              : ''),
          phase: 'search');
      final uniqueCount = found.length - dupSkipped;
      if (page.articles >= 0 && page.articles - uniqueCount >= 3) {
        _log('⚠️ بالصفحة ' +
            page.articles.toString() +
            ' بطاقة بس انقرا ' +
            uniqueCount.toString() +
            ' مكان',
            phase: 'search',
            level: 'warn');
      }
      if (settings.debugMode) {
        _debug('--- منطقة ${p + 1} ---\nstatus=${page.status} | raw=${page.count} | unique=' +
            uniqueCount.toString() +
            ' | dup=$dupSkipped | fresh=$fresh | cached=$cached | stop=${page.stopReason} | articles=${page.articles}\n');
      }
      if (page.status == 'ok') {
        _blockStrikes = 0;
        _noFeedStrikes = 0;
        // إصلاح (2026-12-29): الخطوة نجحت — أزلها من الفاشلة إن كانت.
        failedAreas.remove(g);
      }

      // M7/الخطأ 6: إلغاء/توقف وسط المنطقة — لا يُحسب الفهرس تالياً.
      if (cancelled || _halted) {
        await state._saveJob('search', safeResumeIndex(g));
        stopAll = true;
        break;
      }
      // 4أ-1: منطقة مزدحمة — تُقسم لأربع ربعيات وتُمسح فوراً.
      if (si == 0 &&
          subPts.length == 1 &&
          points[p] != null &&
          shouldSplitArea(
              status: page.status,
              stopReason: page.stopReason,
              count: page.count)) {
        _log('🧩 منطقة مزدحمة (' +
            page.count.toString() +
            ' نتيجة) — تقسيمها لأربع ربعيات',
            phase: 'search',
            level: 'warn');
        subPts.addAll(splitQuadrants(points[p]!));
      }
      // الخطوة تكتمل فقط بعد كل ربعياتها — الاستئناف لا يفقد نصف منطقة.
      await state._saveJobThrottled(
          'search', safeResumeIndex(si == subPts.length - 1 ? g + 1 : g));
      _notify();
      if (!await state._afterGooglePage()) {
        stopAll = true;
        break;
      }
    }
    if (stopAll) break;
    }
    // M7/الخطأ 5: مناطق فشلت بعد الجولة — وقفة قابلة للاستئناف لا اكتمال كاذب.
    if (failedAreas.isNotEmpty && !cancelled && !_halted) {
      final firstFailed = failedAreas.reduce((a, b) => a < b ? a : b);
      status = 'توقف: فشل فتح ' + failedAreas.length.toString() +
          ' منطقة — استأنف لإعادة المحاولة';
      await state._saveJob('search', firstFailed);
      _halted = true;
    }
  }

  /// رسالة "ما ظهرت قائمة النتائج" — تخطيط سطح المكتب دائماً.
  String _noFeedMessage() {
    return 'ما ظهرت قائمة النتائج (سطح المكتب) — ابعت تقرير التشخيص من الإعدادات > متقدم';
  }

  Future<SearchPage?> _searchWithRetry(MapsBrowser b, String url,
      {String liteQuery = ''}) async {
    // Bounded: a browser that keeps returning the block page must not loop
    // forever (each `_handleBlock` already waits 10-30 minutes).
    for (var attempt = 0; attempt < 3 && !cancelled; attempt++) {
      final page = await b.searchPage(url,
          isCancelled: () => cancelled, liteQuery: liteQuery);
      // R3.2: إن انتهت المهلة وكان في أحداث تحميل متجاهلة — سطر warn
      // فيه رابط آخر حدث مرفوض + رابط الطلب.
      if (page.status == 'timeout' && b.ignoredLoadEvents > 0) {
        _log('⚠️ تجاهل حدث تحميل قديم: ' +
            b.lastIgnoredUrl +
            ' — الطلب: ' +
            url, level: 'warn', phase: 'search');
      }
      if (page.status == 'blocked') {
        if (!await state._handleBlock(b)) {
          _halted = true;
      _haltedByGoogle = true;
          return null;
        }
        continue;
      }
      return page;
    }
    if (!cancelled) {
      lastError = 'جوجل رفضت الصفحة أكثر من 3 مرات — أوقفت المحاولة';
      status = 'توقف: حظر من جوجل';
      _halted = true;
      _haltedByGoogle = true;
    }
    return null;
  }

  /// تأخير عشوائي بعد كل صفحة جوجل + استراحة كل N صفحة.
  Future<bool> _afterGooglePage() async {
    _googlePages++;
    final span = max(1, settings.delayMaxMs - settings.delayMinMs + 1);
    final ms = settings.delayMinMs + _rng.nextInt(span);
    if (!await _sleep(Duration(milliseconds: ms))) return false;
    if (settings.breakEvery > 0 && _googlePages % settings.breakEvery == 0) {
      final secs = 60 + _rng.nextInt(121);
      return _sleep(Duration(seconds: secs),
          label: 'استراحة قصيرة لتجنب الحظر —');
    }
    return true;
  }

  /// جوجل طلبت تهدئة: ننتظر 10 دقايق ثم 30، وبعدها نوقف المهمة.
  /// true = نكمل (بعد الانتظار)، false = نوقف.
  Future<bool> _handleBlock(MapsBrowser b) async {
    _blockStrikes++;
    if (settings.debugMode) {
      _debug('حظر مؤقت رقم $_blockStrikes\n');
    }
    if (_blockStrikes > 2) {
      lastError =
          'جوجل ما زالت تحظر الطلبات — توقفت المهمة. بدّل الشبكة (واي فاي/بيانات) ثم اضغط استئناف';
      status = 'توقف: حظر مؤقت من جوجل';
      return false;
    }
    final minutes = _blockStrikes == 1 ? 10 : 30;
    lastError = 'جوجل طلبت تهدئة — الانتظار $minutes دقيقة ثم إعادة المحاولة تلقائياً';
    final ok = await _sleep(Duration(minutes: minutes),
        label: 'جوجل طلبت تهدئة — انتظار');
    if (!ok) return false;
    // A fresh session also resets the fingerprint; if the new browser cannot
    // be created, stop instead of continuing on a dead one.
    final restarted = await b.restart();
    if (!restarted) {
      lastError = 'تعذر إنشاء جلسة متصفح جديدة — توقفت المهمة. أعد تشغيل التطبيق.';
      status = 'توقف: تعذر إنشاء الجلسة';
      return false;
    }
    if (!await _sleep(Duration(seconds: 5 + _rng.nextInt(8)))) return false;
    return true;
  }

  /// صفحة فيها روابط = صفحة ناجحة مهما كان شكل الخريطة.
  SearchPage? _usable(SearchPage? p) {
    if (p != null && p.status == 'no-feed' && p.count > 0) {
      // CR-5: الحفاظ على stopReason وarticles عند الترقية إلى ok —
      // سبب وقف التمرير محسوب ولا يُفقد من السجل.
      return SearchPage('ok', p.linksJson, p.url, p.count,
          stopReason: p.stopReason, articles: p.articles);
    }
    return p;
  }

  /// Text shown to the user for each page status.
  String _pageStatusMessage(String st) {
    switch (st) {
      case 'init-error':
        return 'تعذر تشغيل المتصفح المخفي — حدّث Android System WebView من متجر Play ثم أعد المحاولة';
      case 'timeout':
        return 'الشبكة بطيئة — صفحة البحث تجاوزت المهلة. جرّب اتصالاً أسرع أو أعد المحاولة';
      case 'nav-error':
        return 'فشل تحميل الصفحة (خطأ تنقل) — أعد المحاولة، وحدّث Android System WebView';
      case 'page-error':
        return 'جوجل/المتصفح أعادا خطأ تحميل للصفحة';
      case 'load-error':
      default:
        return 'تعذر تحميل صفحة البحث — تأكد من الإنترنت';
    }
  }
}
