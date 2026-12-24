part of 'scraper_state.dart';

// M4 — استُخرجت وظائف الإشعارات والخدمة الأمامية كما هي حرفاً.
// تعديلان حرفيان فقط: `ScraperState.pushTitleFor(...)` و`ScraperState.pushBodyFor(...)`
// بالاسم الصريح لأن static الأعضاء لا تُحلّ من داخل extension. الدوال
// الثابتة نفسها (pushTitleFor/pushBodyFor/describeServiceResult) تبقى
// بالكلاس للتوافق مع الاختبارات والواجهة.

/// إشعار الخدمة الأمامية + جدولة الدفع المؤجَّل + الاختبار اليدوي.
extension NotificationService on ScraperState {
  /// إشعار الخدمة الأمامية (بند 10): العنوان نسبة والنص حالة + عدّاد إيميلات.
  /// التحديث فقط عند التغيّر وبحد أقصى كل ثانيتين — الحالة النهائية دائماً.
  Future<void> _pushNotification({String extra = ''}) async {
    // بند 3.4: "باقي ≈ N د" بالإشعار — بعد المعايرة فقط.
    if (extra.isEmpty && calibrated) {
      final est = estimateNow;
      final mins = est == null ? 0 : est.low.inMinutes;
      if (mins > 0) extra = 'باقي ≈ ' + mins.toString() + ' د';
    }
    final title = _pushTitle();
    final text = _pushBody(extra: extra);
    final isFinal = !running;
    final now = DateTime.now();
    if (!isFinal) {
      if (title == _lastPushTitle && text == _lastPushText) return;
      final since = now.difference(_lastPushAt);
      if (since.inMilliseconds < 2000) {
        // لا يُفقد التحديث: مؤقت واحد يدفع القيمة الأحدث بعد انتهاء
        // الثانيتين (بند 3.1) — الحالة النهائية تُلغيه وتُدفع فوراً.
        _schedulePush(Duration(milliseconds: 2000 - since.inMilliseconds));
        return;
      }
    }
    _pushTimer?.cancel();
    _pushTimer = null;
    _lastPushTitle = title;
    _lastPushText = text;
    _lastPushAt = now;
    try {
      final r = await FlutterForegroundTask.updateService(
          notificationTitle: title, notificationText: text);
      notificationCheckedAt = DateTime.now();
      if (r is ServiceRequestFailure) {
        // بند 1.4: سطر واحد عند أول فشل فقط، ولا يتكرر قبل نجاح جديد.
        if (!_pushFailLogged) {
          _pushFailLogged = true;
          // تنظيف السجل: الخدمة تبدأ لاحقاً بشكل طبيعي — ServiceNotStarted
          // يُسجَّل info لا warn، ولا يُسجَّل إطلاقاً قبل بدء المهمة.
          final err = r.error.toString();
          final serviceNotStarted = err.contains('ServiceNotStarted');
          if (running || !serviceNotStarted) {
            _log('🔔 تعذّر تحديث الإشعار: ' + err,
                level: serviceNotStarted ? 'info' : 'warn',
                phase: 'system');
          }
        }
        if (notificationState != 'denied') {
          notificationState = 'failed: ' + r.error.toString();
        }
      } else {
        _pushFailLogged = false;
        if (notificationState != 'denied') notificationState = 'ok';
      }
    } catch (_) {}
  }

  Future<void> _startForeground() async {
    try {
      // بند 2: صلاحية الإشعارات قبل التشغيل — رفضها لا يوقف المهمة.
      var perm = await FlutterForegroundTask.checkNotificationPermission();
      if (perm != NotificationPermission.granted) {
        perm = await FlutterForegroundTask.requestNotificationPermission();
      }
      notificationCheckedAt = DateTime.now();
      if (perm != NotificationPermission.granted) {
        notificationState = 'denied';
        _log('🔔 صلاحية الإشعارات غير ممنوحة — مسموح للتطبيق يشتغل بدون إشعار لكن بدون عدّاد',
            level: 'warn', phase: 'system');
      }
      Object? r;
      if (await FlutterForegroundTask.isRunningService) {
        r = await FlutterForegroundTask.updateService(
            notificationTitle: 'GM Scraper — 0%',
            notificationText: 'جاري جمع البيانات...');
      } else {
        // بند 3.1: serviceTypes غير متوفرة بمكتبة 8.17.0 (مسجّلة بالانحرافات).
        r = await FlutterForegroundTask.startService(
          notificationTitle: 'GM Scraper — 0%',
          callback: startCallback,
          notificationText: 'جاري جمع البيانات...',
        );
      }
      // بند 1: النتيجة تُخزَّن وتُسجَّل بدل تجاهلها بصمت.
      if (r is ServiceRequestFailure) {
        _log('🔔 تعذّر تشغيل الإشعار: ' + r.error.toString(),
            level: 'warn', phase: 'system');
        if (notificationState != 'denied') {
          notificationState = 'failed: ' + r.error.toString();
        }
      } else if (notificationState == 'denied') {
        _log('🔔 الخدمة تعمل بدون إذن إشعار (بلا عدّاد)',
            level: 'warn', phase: 'system');
      } else {
        notificationState = 'ok';
        _log('🔔 الخدمة الأمامية بدأت (الإشعار فعّال)', level: 'info', phase: 'system');
      }
      _serviceHeld = false;
      // بند 1.2: تأكيد أن الخدمة تعمل فعلاً بعد إدعاء النجاح.
      final running = await FlutterForegroundTask.isRunningService;
      _log('🔔 isRunningService=' + running.toString(),
          level: running ? 'info' : 'warn', phase: 'system');
      if (!running && notificationState == 'ok') {
        notificationState = 'failed: isRunningService=false';
        _log('⚠️ الخدمة تقول نجحت لكنها لا تعمل فعلاً', level: 'warn', phase: 'system');
      }
    } catch (e) {
      // بند 1.3: رسالة الفشل تحوي السبب لا نصاً ثابتاً فقط.
      notificationCheckedAt = DateTime.now();
      notificationState = 'failed: ' + e.toString();
      lastError = 'تعذر تشغيل الخدمة الأمامية (' +
          e.toString() +
          ') — قد تتوقف المهمة عند إغلاق التطبيق';
    }
  }

  /// اختبار الإشعار (بند 4): إشعار تجريبي ثم إيقافه — لا يمسّ المهام ولا
  /// يغيّر running.
  Future<String> testNotification() async {
    try {
      var perm = await FlutterForegroundTask.checkNotificationPermission();
      if (perm != NotificationPermission.granted) {
        perm = await FlutterForegroundTask.requestNotificationPermission();
      }
      notificationCheckedAt = DateTime.now();
      if (perm != NotificationPermission.granted) {
        notificationState = 'denied';
        _log('🔔 اختبار الإشعار: الصلاحية مرفوضة', level: 'warn', phase: 'system');
        return '⚠️ الصلاحية مرفوضة';
      }
      Object? r;
      if (await FlutterForegroundTask.isRunningService) {
        r = await FlutterForegroundTask.updateService(
          notificationTitle: 'GM Scraper — اختبار',
          notificationText: 'هذا إشعار تجريبي',
        );
      } else {
        r = await FlutterForegroundTask.startService(
          notificationTitle: 'GM Scraper — اختبار',
          notificationText: 'هذا إشعار تجريبي',
          callback: startCallback,
        );
      }
      await Future.delayed(const Duration(seconds: 8));
      final running = await FlutterForegroundTask.isRunningService;
      String out;
      if (r is ServiceRequestFailure) {
        notificationState = 'failed: ' + r.error.toString();
        out = '❌ فشل: ' + r.error.toString();
      } else if (!running) {
        notificationState = 'failed: isRunningService=false';
        out = '❌ فشل: الخدمة لم تعمل رغم النجاح';
      } else {
        notificationState = 'ok';
        out = '✅ الإشعار اشتغل';
      }
      try {
        final s = await FlutterForegroundTask.stopService();
        if (s is ServiceRequestFailure) {
          _log('🔔 تعذّر إيقاف الخدمة بعد الاختبار: ' + s.error.toString(),
              level: 'warn', phase: 'system');
        }
      } catch (_) {}
      _log('🔔 اختبار الإشعار: ' + out,
          level: out.startsWith('✅') ? 'success' : 'warn', phase: 'system');
      return out;
    } catch (e) {
      notificationCheckedAt = DateTime.now();
      notificationState = 'failed: ' + e.toString();
      final out = '❌ فشل: ' + e.toString();
      _log('🔔 اختبار الإشعار: ' + out, level: 'warn', phase: 'system');
      return out;
    }
  }

  /// دفع مؤجَّل واحد للإشعار بعد [delay] (بند 3.1) — يُستبدل بآخر دائماً
  /// ويُلغى كلياً في [dispose] (B5).
  void _schedulePush(Duration delay) {
    _pushTimer?.cancel();
    _pushTimer = Timer(delay, () {
      _pushTimer = null;
      _pushNotification();
    });
  }

  String _pushTitle() => ScraperState.pushTitleFor(
      running: running,
      cancelled: cancelled,
      halted: _halted,
      lastError: lastError,
      progress: progress);

  /// نص الإشعار — [extra] جزء اختياري للوقت المتبقي (بند 6 بمرحلة C2).
  String _pushBody({String extra = ''}) => ScraperState.pushBodyFor(
      running: running,
      cancelled: cancelled,
      halted: _halted,
      lastError: lastError,
      status: status,
      leadsCount: leads.length,
      withEmail: withEmail,
      extra: extra);
}
