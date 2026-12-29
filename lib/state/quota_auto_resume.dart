import 'dart:async';

/// الاستئناف التلقائي بعد الحصة — وحدة مستقلة (R4c).
///
/// تُجدول استئنافاً واحداً عند وقت فتح الحصة؛ يُستبدل أي جدول سابق،
/// ويُلغى بأي تشغيل جديد. [guard] يُفحص قبل التنفيذ — false = لا شيء.
class QuotaAutoResume {
  Timer? _timer;
  DateTime? resumeAt;

  bool get scheduled => _timer != null && _timer!.isActive;

  /// يجدول [onResume] عند [at] — يُستبدل أي جدول سابق.
  void schedule(DateTime at,
      {required Future<void> Function() onResume,
      required bool Function() guard}) {
    cancel();
    resumeAt = at;
    final d = at.difference(DateTime.now());
    _timer = Timer(d.isNegative ? Duration.zero : d, () async {
      _timer = null;
      resumeAt = null;
      if (!guard()) return;
      await onResume();
    });
  }

  /// إلغاء أي استئناف مجدول.
  void cancel() {
    _timer?.cancel();
    _timer = null;
    resumeAt = null;
  }

  void dispose() => cancel();
}
