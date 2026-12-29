import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../models/lead.dart';

/// Remembers places that were already fully collected, so the same place is
/// never opened on Google again (fewer requests = lower ban risk).
class PlaceCache {
  static const int maxEntries = 5000;
  static const Duration maxAge = Duration(days: 30);

  final Map<String, _Entry> _items = {};

  int get length => _items.length;

  /// مراجعة (2026-12) #16: الأحجام للعرض — عدد الأماكن وحجم ملف الكاش
  /// التقريبي بالبايت (تقدير: حجم JSON المُخزَّن لكل مدخل).
  int get approxBytes {
    var n = 0;
    for (final e in _items.values) {
      n += e.lead.toJson().toString().length + 40;
    }
    return n;
  }

  /// مراجعة (2026-12) #16: أسماء الأماكن المخزنة (مرتّبة) لعرضها بالحوار.
  List<String> titles() {
    final out = _items.values.map((e) => e.lead.title).toList();
    out.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return out;
  }

  /// مراجعة (2026-12) #16: حذف أماكن محددة بالاسم (حذف انتقائي).
  void removeByTitles(Set<String> titles) {
    _items.removeWhere((_, e) => titles.contains(e.lead.title));
  }

  Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/place_cache.json');
  }

  Future<void> load() async {
    try {
      final f = await _file();
      if (!await f.exists()) return;
      final data = jsonDecode(await f.readAsString());
      if (data is! Map) return;
      _items.clear();
      data.forEach((k, v) {
        if (v is Map && v['lead'] is Map) {
          final t = v['t'] is int ? v['t'] as int : 0;
          _items[k.toString()] = _Entry(
            t,
            Lead.fromJson(Map<String, dynamic>.from(v['lead'] as Map)),
          );
        }
      });
    } catch (_) {}
  }

  Lead? get(String key, {DateTime? at}) {
    if (key.isEmpty) return null;
    final e = _items[key];
    if (e == null) return null;
    final age = (at ?? DateTime.now()).millisecondsSinceEpoch - e.t;
    if (age > maxAge.inMilliseconds) return null;
    if (!e.lead.detailsDone) return null;
    return e.lead;
  }

  void put(Lead l) {
    if (l.placeId.isEmpty || !l.detailsDone) return;
    _items[l.placeId] = _Entry(
      DateTime.now().millisecondsSinceEpoch,
      Lead.fromJson(l.toJson()),
    );
  }

  Future<void> save() async {
    try {
      if (_items.length > maxEntries) {
        final sorted = _items.entries.toList()
          ..sort((a, b) => b.value.t.compareTo(a.value.t));
        _items
          ..clear()
          ..addEntries(sorted.take(maxEntries));
      }
      final f = await _file();
      final out = <String, dynamic>{
        for (final e in _items.entries)
          e.key: {'t': e.value.t, 'lead': e.value.lead.toJson()},
      };
      // M7/الخطأ 16: كتابة ذرية (tmp ثم rename) — انقطاع بالنص لا يخرب
      // الكاش كله بصمت.
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(jsonEncode(out), flush: true);
      await tmp.rename(f.path);
    } catch (_) {}
  }

  Future<void> clear() async {
    _items.clear();
    try {
      final f = await _file();
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }
}

class _Entry {
  final int t;
  final Lead lead;
  _Entry(this.t, this.lead);
}
