// M1 — استُخرج حرفاً بحرف من scraper_state.dart (لا تغيير سلوكي).
// المسؤولية: سجل نشاط المهمة (LogEntry) — نموذج بيانات فقط.

class LogEntry {
  final DateTime time;
  final String phase; // prep | search | details | scan | done | system
  final String level; // info | success | warn | error
  final String message;
  final List<String> chips;
  LogEntry(this.time, this.phase, this.level, this.message,
      [this.chips = const []]);

  Map<String, dynamic> toJson() => {
        'time': time.toIso8601String(),
        'phase': phase,
        'level': level,
        'message': message,
        'chips': chips,
      };

  factory LogEntry.fromJson(Map<String, dynamic> j) => LogEntry(
        DateTime.tryParse((j['time'] ?? '').toString()) ?? DateTime.now(),
        (j['phase'] ?? 'system').toString(),
        (j['level'] ?? 'info').toString(),
        (j['message'] ?? '').toString(),
        [for (final c in ((j['chips'] ?? []) as List)) c.toString()],
      );
}
