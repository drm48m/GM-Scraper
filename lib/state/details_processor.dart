part of 'scraper_state.dart';

// M5c — وحدة التفاصيل ككلاس حقيقي: الجسوم كما هي حرفاً.

class DetailsProcessor extends ScrapeUnit {
  DetailsProcessor(super.state);

  Future<void> _phaseEnrich(MapsBrowser browser) async {
    phaseLabel = 'جمع التفاصيل';
    state._memLog('details');
    var k = 0;
    // M7/الخطأ 4: جولتان — الثانية تعيد فقط الشركات الفاشلة (محاولتان).
    for (var pass = 0; pass < 2; pass++) {
    final limit = min(leads.length, settings.maxSites);
    final pending = <int>[
      for (var i = 0; i < limit; i++)
        if (!leads[i].detailsDone && leads[i].mapsUrl.isNotEmpty) i
    ];
    if (pending.isEmpty) break;
    if (pass == 1) {
      _log('🔄 جولة ثانية: إعادة ' + pending.length.toString() + ' شركة فشلت',
          phase: 'details', level: 'warn');
    }
    pending.shuffle(_rng);

    for (final i in pending) {
      if (cancelled || _halted) break;
      if (!state._detailQuotaOk()) {
        _halted = true;
      _haltedByGoogle = true;
        _quotaStopped = true; // بند 2.3: توقف لحد الحصة — قابل للاستئناف
        break;
      }
      final l = leads[i];
      _log('🏢 ' + (k + 1).toString() + '/' + pending.length.toString() + ': ' + _iso(l.title),
          phase: 'details');
      status = 'جمع تفاصيل الشركات (${k + 1} من ${pending.length})...';
      _notify();

      PlaceDetails? d;
      var attempts = 0;
      while (!cancelled && attempts < 3) {
        attempts++;
        final sw = Stopwatch()..start();
        d = await browser.placeDetails(l.mapsUrl);
        sw.stop();
        // بند 3.3: معايرة زمن التفاصيل (عينة لكل شركة).
        state._sampleTime(_detailSecSamples, sw.elapsedMilliseconds / 1000.0);
        // كل صفحة تفاصيل حُمّلت تُحسب بالحصة حتى لو تعذّر قراءتها —
        // كانت طلباً فعلياً لجوجل، وهذا ما تحميه الحصة (بند 6.3).
        state._recordDetail();
        if (d.blocked) {
          if (!await state._handleBlock(browser)) {
            _halted = true;
      _haltedByGoogle = true;
            d = null;
            break;
          }
          continue;
        }
        break;
      }
      if (attempts >= 3 && d != null && d.blocked) {
        _halted = true;
      _haltedByGoogle = true;
        lastError = 'جوجل رفضت صفحات التفاصيل أكثر من 3 مرات — أوقفت المهمة';
        status = 'توقف: حظر من جوجل';
      }
      if (_halted || cancelled || d == null) break;

      if (!d.ok && settings.debugMode && _probesLeft > 0) {
        _probesLeft--;
        _debug('probe(details): ${await browser.probe()}\n');
      }
      if (d.ok) {
        _blockStrikes = 0;
        state._applyDetails(l, d);
        _log('   ' + _iso(l.title),
            phase: 'details',
            chips: [
              l.phone.isEmpty ? '📞 ✗' : '📞 ✓',
              l.website.isEmpty ? '🌐 ✗' : '🌐 ✓',
            ]);
        // صفحة فاضية (بطيئة أو غير مكتملة) لا تُعلّم "تم": ستُعاد لاحقاً.
        final anyField = l.phone.isNotEmpty ||
            l.website.isNotEmpty ||
            l.address.isNotEmpty ||
            l.rating.isNotEmpty ||
            l.category.isNotEmpty;
        l.detailsDone = anyField;
        l.updateScore();
      }
      k++;
      progress = 0.4 + 0.3 * k / max(1, limit * 2);
      // M7/الخطأ 16: حفظ بعد كل شركة (مخفّف 5 ثوانٍ + تخطي غير المتغيّر — M6).
      await state._saveJobThrottled('enrich', k);
      _notify();
      if (!await state._afterGooglePage()) break;
    }
    if (cancelled || _halted) break;
    }
    await state._saveJob('enrich', k);
  }

  void _applyDetails(Lead l, PlaceDetails d) {
    final phone = cleanPhone(d.phone);
    if (phone.isNotEmpty) l.phone = phone;
    // R4b: الأعمدة الإضافية — هاتف ثاني، ساعات العمل، Plus Code، واتساب.
    final phone2 = cleanPhone(d.phone2);
    if (phone2.isNotEmpty && l.phone2.isEmpty) l.phone2 = phone2;
    if (d.hours.isNotEmpty && l.hours.isEmpty) l.hours = d.hours;
    if (d.plus.isNotEmpty && l.plusCode.isEmpty) l.plusCode = d.plus;
    if (l.whatsapp.isEmpty) {
      l.whatsapp = whatsappDigits(l.phone2.isNotEmpty ? l.phone2 : l.phone,
          countryDial: settings.phoneCountryCode);
    }
    if (d.web.isNotEmpty && !state._applySocialWebsite(l, d.web)) {
      final web = _cleanWeb(d.web);
      if (web.isNotEmpty) l.website = web;
    }
    final addr = _cleanAddr(d.addr);
    if (addr.isNotEmpty) l.address = addr;
    final r = RegExp(r'([0-5][.,]\d)').firstMatch(normalizeDigits(d.rating));
    if (r != null) l.rating = r.group(1)!.replaceAll(',', '.');
    final rv = RegExp(r'\d[\d,.\s]*').firstMatch(normalizeDigits(d.reviews));
    if (rv != null) {
      final digits = rv.group(0)!.replaceAll(RegExp(r'[^\d]'), '');
      if (digits.isNotEmpty) l.reviewCount = digits;
    }
    // M7/الخطأ 9: تصنيف صفحة التفاصيل يغلب دائماً (تصنيف البطاقة مساعد فقط).
    if (d.category.trim().isNotEmpty) {
      l.category = d.category.trim();
    }
    // M7/الخطأ 2: وصل موقع لشركة كانت معلّمة "بدون موقع" — أفرغ الحالة
    // حتى تُفحص لاحقاً.
    if (l.website.isNotEmpty && l.fetchStatus == 'no_website') {
      l.fetchStatus = '';
    }
  }

  /// A "website" that is really a Facebook / Instagram / ... page goes to the
  /// matching social column and is not scanned as a website (scanning the
  /// home page of facebook.com would only collect junk).
  bool _applySocialWebsite(Lead l, String raw) {
    final m = classifySocialUrl(raw);
    if (m == null) return false;
    if (m.url.isNotEmpty) {
      switch (m.field) {
      case 'phone':
        if (l.phone.isEmpty) l.phone = m.url;
        return true;
        case 'facebook':
          if (l.facebook.isEmpty) l.facebook = m.url;
          break;
        case 'instagram':
          if (l.instagram.isEmpty) l.instagram = m.url;
          break;
        case 'tiktok':
          if (l.tiktok.isEmpty) l.tiktok = m.url;
          break;
        case 'linkedin':
          if (l.linkedin.isEmpty) l.linkedin = m.url;
          break;
        case 'youtube':
          if (l.youtube.isEmpty) l.youtube = m.url;
          break;
        case 'x':
          if (l.x.isEmpty) l.x = m.url;
          break;
      }
    }
    l.website = '';
    l.fetchStatus = 'social_only';
    return true;
  }
}
