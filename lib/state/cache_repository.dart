// M2 — استُخرج من scraper_state.dart (المنطق كما هو، مع تمرير الاعتماديات
// بدل الوصول لحالة المُنشئ) — لا تغيير سلوكي.
// المسؤولية: كاش الأماكن المفحوصة (PlaceCache) + هوية المكان.
import '../models/lead.dart';
import '../scraper/maps_client.dart';
import 'place_cache.dart';

class CacheRepository {
  final PlaceCache _cache = PlaceCache();

  int get size => _cache.length;
  int get approxBytes => _cache.approxBytes;
  List<String> cachedTitles() => _cache.titles();
  void removeByTitles(Set<String> titles) => _cache.removeByTitles(titles);

  /// هوية المكان (id ثابت للمكان مهما تغير رابطه).
  String identityFor(Lead lead) {
    final savedId = lead.placeId.trim();
    if (savedId.startsWith('http://') || savedId.startsWith('https://')) {
      return MapsClient.placeKey(savedId, lead.title);
    }
    if (savedId.isNotEmpty) return savedId.toLowerCase();
    return MapsClient.placeKey(lead.mapsUrl, lead.title);
  }

  bool applyCache(Lead l) {
    final c = _cache.get(l.placeId);
    if (c != null) {
      l.copyFrom(c);
      return true;
    }
    return false;
  }

  void put(Lead l) => _cache.put(l);

  Lead? get(String key, {DateTime? at}) => _cache.get(key, at: at);

  Future<void> cacheLeads(List<Lead> leads, {required bool scanSites}) async {
    for (final l in leads) {
      // Only cache a place when the site scan actually ran (or was skipped),
      // otherwise the next run would skip its website check.
      // M7/الخطأ 14: مواقع الـerror (موقع واقع لحظتها) لا تدخل الكاش —
      // وإلا لن تُفحص بالمهام القادمة 30 يوماً.
      if (l.detailsDone &&
          ((l.fetchStatus.isNotEmpty && l.fetchStatus != 'error') ||
              !scanSites)) {
        _cache.put(l);
      }
    }
    await _cache.save();
  }

  Future<void> load() => _cache.load();

  Future<void> save() => _cache.save();

  Future<void> clear() => _cache.clear();
}
