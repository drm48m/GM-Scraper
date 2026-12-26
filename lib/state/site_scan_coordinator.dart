part of 'scraper_state.dart';

// M5c — وحدة فحص المواقع ككلاس حقيقي: الجسوم كما هي حرفاً.

class SiteScanCoordinator extends ScrapeUnit {
  SiteScanCoordinator(super.state);

  Future<void> _phaseScan(SiteScanner scanner, MapsBrowser siteBrowser) async {
    phaseLabel = 'فحص المواقع';
    state._memLog('scan');
    final limit = min(leads.length, settings.maxSites);
    final todo = <int>[
      for (var i = 0; i < limit; i++)
        if (leads[i].fetchStatus.isEmpty) i
    ];
    var next = 0;
    var done = 0;

    Future<void> worker() async {
      while (!cancelled) {
        if (next >= todo.length) return;
        final l = leads[todo[next++]];
        try {
          final sw = Stopwatch()..start();
          await scanner.scan(l, withSocials: settings.withSocials);
          sw.stop();
          // بند 3.3: معايرة زمن فحص المواقع.
          state._sampleTime(_siteSecSamples, sw.elapsedMilliseconds / 1000.0);
        } catch (_) {
          l.fetchStatus = 'error';
        }
        l.updateScore();
        _log('🌐 ' + _iso(l.title) + ' — ' + scanStatusLabel(l) +
            (l.scanNote.isEmpty ? '' : ' — ' + l.scanNote),
            phase: 'scan',
            chips: [l.emails.isEmpty ? '✉ ✗' : '✉ ✓']);
        done++;
        progress = 0.7 + 0.2 * done / todo.length;
        status = 'فحص مواقع الشركات ($done من ${todo.length})...';
        if (done % 5 == 0) await state._saveJobThrottled('scan', done);
        _notify();
      }
    }

    if (todo.isNotEmpty) {
      await Future.wait(List.generate(kSiteScanWorkers, (_) => worker()));
    }
    await state._saveJob('scan', done);

    if (settings.deepScan && !cancelled) {
      phaseLabel = 'فحص عميق';
      state._memLog('scan');
      final deep = <int>[
        for (var i = 0; i < limit; i++)
          if (leads[i].emails.isEmpty &&
              leads[i].website.isNotEmpty &&
              (leads[i].fetchStatus == 'http' || leads[i].fetchStatus == 'error'))
            i
      ];
      var di = 0;
      deepWithMail = 0;
      deepTotal = deep.length;
      if (deep.isNotEmpty) {
        _log('🔬 فحص عميق: ' +
            deep.length.toString() +
            ' موقع بلا إيميل',
            phase: 'scan');
      }
      for (final i in deep) {
        if (cancelled) break;
        final l = leads[i];
        status = 'فحص عميق للمواقع (${di + 1} من ${deep.length})...';
        _notify();
        var site = l.website.trim();
        if (!site.startsWith('http')) site = 'https://$site';
        final hadMail = l.emails.isNotEmpty;
        final sw = Stopwatch()..start();
        String? html;
        var timedOut = false;
        try {
          // مهلة كلية لكل موقع (بند 3): 40 ثانية.
          html = await siteBrowser
              .renderSite(site)
              .timeout(const Duration(seconds: 40));
        } on TimeoutException {
          timedOut = true;
          // أعد إنشاء المتصفح بعد المهلة (بند 3).
          await siteBrowser.dispose();
        } catch (_) {}
        sw.stop();
        final secs = sw.elapsedMilliseconds / 1000.0;
        // بند 3.3: معايرة زمن الفحص العميق.
        state._sampleTime(_deepSecSamples, secs);
        if (secs > deepMaxSecs) deepMaxSecs = secs;
        final kb = html == null ? 0 : html.length ~/ 1024;
        if (kb > deepMaxHtmlKb) deepMaxHtmlKb = kb;
        final mb = (ProcessInfo.currentRss / 1048576).round();
        if (mb > peakRssMb) peakRssMb = mb;
        final metrics = '⏱ ' +
            secs.toStringAsFixed(1) +
            ' ث، ' +
            kb.toString() +
            ' KB، ' +
            mb.toString() +
            ' MB';
        if (html == null) {
          _log('🔬 ' +
              _iso(l.title) +
              ' — ' +
              (timedOut ? 'تعذّر فتح الموقع (مهلة)' : 'ما انفتح الموقع') +
              ' — ' +
              metrics,
              phase: 'scan',
              level: 'warn');
        } else {
          scanner.collectFromHtml(html, l, withSocials: settings.withSocials);
          // M7/الخطأ 12: مواقع JavaScript — الإيميل غالباً بصفحة التواصل،
          // والرئيسية وحدها لا تكفي.
          if (l.emails.isEmpty && !cancelled) {
            for (final p in const [
              '/contact',
              '/contact-us',
              '/%D8%AA%D9%88%D8%A7%D8%B5%D9%84',
            ]) {
              if (l.emails.isNotEmpty || cancelled) break;
              try {
                final contactHtml = await siteBrowser
                    .renderSite(site + p)
                    .timeout(const Duration(seconds: 30));
                if (contactHtml != null && contactHtml.length >= 300) {
                  scanner.collectFromHtml(contactHtml, l,
                      withSocials: settings.withSocials);
                }
              } catch (_) {}
              await siteBrowser.clearPage();
            }
          }
          l.fetchStatus = 'deep';
          l.updateScore();
          if (l.emails.isNotEmpty) {
            // قارن قبل وبعد collectFromHtml: الزيادة تعني إن الفحص العميق
            // هو الذي وجد الإيميل.
            if (!hadMail) deepWithMail++;
            _log('🔬 ' +
                _iso(l.title) +
                ' — ✉ ✓ (فحص عميق) — ' +
                metrics,
                phase: 'scan',
                level: 'success');
          } else {
            _log('🔬 ' +
                _iso(l.title) +
                ' — ✉ ✗ (فحص عميق: ما ظهر إيميل) — ' +
                metrics,
                phase: 'scan');
          }
        }
        // تفريغ الصفحة من الذاكرة بعد كل موقع (بند 3).
        await siteBrowser.clearPage();
        di++;
        // إعادة إنشاء المتصفح كل 5 مواقع (بند 3).
        if (di % 5 == 0) await siteBrowser.dispose();
        progress = 0.9 + 0.1 * di / deep.length;
        if (di % 5 == 0) await state._saveJobThrottled('scan', done + di);
        _notify();
      }
      if (deep.isNotEmpty && !cancelled) {
        _log('🔬 الفحص العميق: ' +
            deepWithMail.toString() +
            ' من ' +
            deep.length.toString() +
            ' طلع منها إيميل',
            phase: 'scan',
            level: deepWithMail > 0 ? 'success' : 'info');
      }
      await state._saveJob('scan', done + di);
    }
  }

  /// سطر تشخيصي: استهلاك الذاكرة اللحظي (بند 1).
  void _memLog(String phase) {
    final mb = (ProcessInfo.currentRss / 1048576).round();
    if (mb > peakRssMb) peakRssMb = mb;
    _log('🧠 الذاكرة: ' + mb.toString() + ' MB', phase: phase);
  }

  /// تقرير تشخيصي: توزيع حالات الفحص.
  String _scanStatusDebug(List<Lead> leads) {
    var http = 0, deep = 0, err = 0, noSite = 0, social = 0;
    for (final l in leads) {
      switch (l.fetchStatus) {
        case 'http':
          http++;
          break;
        case 'deep':
          deep++;
          break;
        case 'error':
          err++;
          break;
        case 'no_website':
          noSite++;
          break;
        case 'social_only':
          social++;
          break;
      }
    }
    return 'scan_status: http=' +
        http.toString() +
        ' | deep=' +
        deep.toString() +
        ' | error=' +
        err.toString() +
        ' | no_website=' +
        noSite.toString() +
        ' | social_only=' +
        social.toString();
  }

  /// تقرير تشخيصي: أسباب فشل فتح المواقع (scanNote لشركات error).
  String _scanErrorsDebug(List<Lead> leads) {
    final counts = <String, int>{};
    for (final l in leads) {
      if (l.fetchStatus != 'error') continue;
      final k = l.scanNote.isEmpty ? 'غير محدد' : l.scanNote;
      counts[k] = (counts[k] ?? 0) + 1;
    }
    if (counts.isEmpty) return '(لا يوجد)';
    return counts.entries
        .map((e) => e.key + '=' + e.value.toString())
        .join(', ');
  }
}
