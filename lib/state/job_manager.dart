part of 'scraper_state.dart';

// M5b — وحدة المهام ككلاس حقيقي (كانت M3 امتداداً): الجسوم كما هي حرفاً،
// والحالة عبر ممرات [ScrapeUnit] فقط. تُنشأ وتُختبر مستقلة: JobManager(state).

/// منطق دورة حياة المهمة: إنشاء/حذف/فتح/استئناف + حفظ وتحميل ملفات المهام.
class JobManager extends ScrapeUnit {
  JobManager(super.state);

  /// توقيع آخر حفظ — لتخطي الكتابة عند عدم التغيير (M6/F-01).
  int _lastSaveSig = 0;

  /// للاختبار: عدد الكتابات المتخطّاة لعدم التغيير.
  int debugSkippedSaves = 0;

  /// مهمة جديدة تُنشأ وتضاف للقائمة. false = بلغنا الحد الأقصى.
  /// عامة للاختبار (بند 2.5).
  @visibleForTesting
  Future<bool> createJob(String query, String city, int grid) async {
    if (jobs.length >= kMaxSavedJobs) return false;
    final id = 'job_' + DateTime.now().millisecondsSinceEpoch.toString();
    activeJobId = id;
    jobQuery = query;
    jobCity = city;
    jobGrid = grid;
    jobPhase = 'search';
    jobIndex = 0;
    jobKeywordIndex = 0;
    autoExportIndex = 1;
    autoExportedIds = [];
    failedAreas = [];
    cityCenter = '';
    freshCount = 0;
    cachedCount = 0;
    leads.clear();
    activityLog.clear();
    lastError = null;
    lastPageType = '';
    jobs.insert(
        0,
        JobMeta(
            id: id,
            query: query,
            city: city,
            grid: grid,
            areasTotal: (grid < 1 ? 1 : grid * grid) *
                parseKeywords(query).length));
    await _saveJob('search', 0);
    return true;
  }

  /// حذف مهمة وملف سجلها — يدوياً فقط (لا حذف تلقائي أبداً).
  Future<void> deleteJob(String id) async {
    if (running && id == activeJobId) return;
    // اصرف الكتابات المعلّقة أولاً حتى لا تصل كتابة بعد الحذف (بند 1.6).
    await _saveChain;
    try {
      final dir = await _jobsDir();
      for (final name in ['$id.json', '$id.json.tmp', '$id.log.json', '$id.log.json.tmp']) {
        final f = File('${dir.path}/$name');
        if (await f.exists()) await f.delete();
      }
    } catch (_) {}
    jobs.removeWhere((j) => j.id == id);
    if (id == activeJobId) {
      activeJobId = '';
      leads.clear();
      activityLog.clear();
      jobQuery = '';
      jobCity = '';
      jobGrid = 1;
      jobPhase = 'done';
      jobIndex = 0;
    }
    status = 'تم حذف المهمة';
    _notify();
  }

  /// فتح مهمة محفوظة (نتائجها وسجلها) — تُرفض لو في مهمة جارية غيرها.
  Future<bool> openJob(String id) async {
    if (running && id != activeJobId) return false;
    if (id == activeJobId && leads.isNotEmpty) return true;
    activeJobId = id;
    await loadJob(logForDoneJob: true);
    _notify();
    return true;
  }

  Future<void> loadJob({bool logForDoneJob = false}) async {
    try {
      final id = activeJobId; // التقاط قبل أي await (بند 1.3)
      if (id.isEmpty) {
        leads.clear();
        activityLog.clear();
        return;
      }
      final dir = await _jobsDir();
      final file = File('${dir.path}/$id.json');
      if (await file.exists()) {
        final data =
            jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        // إن تغيّرت المهمة أثناء القراءة لا تُطبَّق النتيجة على الحالة (بند 1.3).
        if (id != activeJobId) return;
        jobQuery = (data['query'] ?? '').toString();
        jobCity = (data['city'] ?? '').toString();
        jobGrid = (data['grid'] is int) ? data['grid'] as int : 1;
        // M7: حقول الاستئناف الآمن (المركز + المناطق الفاشلة).
        cityCenter = (data['cityCenter'] ?? '').toString();
        failedAreas = [
          for (final v in ((data['failedAreas'] ?? []) as List))
            int.tryParse(v.toString()) ?? 0
        ];
        jobPhase = (data['phase'] ?? 'done').toString();
        jobIndex = (data['index'] is int) ? data['index'] as int : 0;
        jobKeywordIndex =
            (data['keywordIndex'] is int) ? data['keywordIndex'] as int : 0;
        // 4د: عدادات الحفظ التلقائي (الملفات المرقّمة لا تتكرر بعد الاستئناف).
        autoExportIndex =
            (data['autoExportIndex'] is int) ? data['autoExportIndex'] as int : 1;
        autoExportedIds = [
          for (final v in ((data['autoExportedIds'] ?? []) as List))
            v.toString()
        ];
        freshCount = (data['freshCount'] is int) ? data['freshCount'] as int : 0;
        cachedCount = (data['cachedCount'] is int) ? data['cachedCount'] as int : 0;
        // بند 1.2: حقول البطاقة — الملفات القديمة بدونها = افتراضي.
        final meta = jobById(id);
        if (meta != null) {
          meta.googleInterpretedAs =
              (data['googleInterpretedAs'] ?? '').toString();
          meta.stopReason = (data['stopReason'] ?? '').toString();
          meta.keywordIndex = jobKeywordIndex;
          meta.keywordCount = parseKeywords(jobQuery).length;
          meta.areasDone = (data['areasDone'] is int) ? data['areasDone'] as int : 0;
          meta.areasTotal = (data['areasTotal'] is int)
              ? data['areasTotal'] as int
              : (jobGrid < 1 ? 1 : jobGrid * jobGrid);
          meta.detailRemaining = (data['detailRemaining'] is int)
              ? data['detailRemaining'] as int
              : 0;
          meta.siteRemaining = (data['siteRemaining'] is int)
              ? data['siteRemaining'] as int
              : 0;
          meta.deepRemaining = (data['deepRemaining'] is int)
              ? data['deepRemaining'] as int
              : 0;
        }
        leads.clear();
        final list = (data['leads'] ?? []) as List<dynamic>;
        for (final item in list) {
          leads.add(Lead.fromJson(Map<String, dynamic>.from(item as Map)));
        }
        // تنظيف السجل: السجل يبدأ فاضياً — لا يُحمَّل سجل جلسة سابقة
        // لمهمة منتهية إلا بفتح صريح من المستخدم (سجل المهمة).
        if (jobPhase == 'done' && !logForDoneJob) {
          activityLog.clear();
          _logDirty = false;
        } else {
          await _loadJobLog();
        }
        status = canResume
            ? 'مهمة غير مكتملة (${leads.length} نتيجة) — اضغط استئناف'
            : 'تم استرجاع ${leads.length} نتيجة محفوظة';
        _notify();
      }
    } catch (_) {}
  }

  Future<void> _loadJobs() async {
    jobs.clear();
    try {
      final dir = await _jobsDir();
      await for (final f in dir.list()) {
        if (f is! File) continue;
        final name = f.path.split('/').last;
        if (!name.endsWith('.json') || name.endsWith('.log.json')) continue;
        final id = name.substring(0, name.length - 5);
        try {
          final data =
              jsonDecode(await f.readAsString()) as Map<String, dynamic>;
          // اسم الملف هو المعرّف الصحيح (بند 1.7): إن اختلف الحقل الداخلي
          // فالملف تالف (بقايا سباق قديم) — يُتجاهل بسطر تحذير ولا يُحذف.
          final innerId = (data['id'] ?? '').toString();
          if (innerId.isNotEmpty && innerId != id) {
            // M7/الخطأ 16: نسخة .bak قبل التجاهل — لا يختفي ملف بلا أثر.
            try {
              await f.copy('${f.path}.bak');
            } catch (_) {}
            _jobFileWarnings.add('⚠️ ملف مهمة تالف تم تجاهله (حُفظ .bak): $name');
            continue;
          }
          final leadsList = ((data['leads'] ?? []) as List);
          var wp = 0, we = 0;
          for (final item in leadsList) {
            final m = Map<String, dynamic>.from(item as Map);
            if ((m['phone'] ?? '').toString().isNotEmpty) wp++;
            if ((m['emails'] ?? '').toString().isNotEmpty) we++;
          }
          jobs.add(JobMeta.fromJson({
            ...data,
            'id': id,
            'totalLeads': leadsList.length,
            'withPhone': wp,
            'withEmail': we,
          }));
        } catch (_) {
          // M7/الخطأ 16: ملف تالف — احفظ نسخة .bak بدل الاختفاء الصامت.
          try {
            await f.copy('${f.path}.bak');
            _jobFileWarnings.add('⚠️ ملف مهمة تالف (حُفظ .bak): $name');
          } catch (_) {}
        }
      }
    } catch (_) {}
    // النشطة: أول مهمة غير مكتملة (الأحدث نشاطاً)، وإلا الأحدث.
    if (jobs.isNotEmpty) {
      final sorted = List<JobMeta>.from(jobs)
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      JobMeta? pick;
      for (final j in sorted) {
        if (j.phase != 'done') {
          pick = j;
          break;
        }
      }
      pick ??= sorted.first;
      activeJobId = pick.id;
    }
  }

  /// Same as [_saveJob] but skipped when the last write was less than
  /// [minGap] ago, so a 500-lead job does not rewrite ~200 KB per lead.
  Future<void> _saveJobThrottled(String phase, int index,
      {Duration minGap = const Duration(seconds: 5)}) {
    jobPhase = phase;
    jobIndex = index;
    final now = DateTime.now();
    if (now.difference(_lastSaveAt) < minGap) return Future.value();
    _lastSaveAt = now;
    // M6/F-01: لا كتابة إن لم يتغيّر شيء فعلاً (التوقيع يشمل كل الحقول).
    final sig = saveSignature(leads, phase, index);
    if (sig == _lastSaveSig) {
      debugSkippedSaves++;
      return Future.value();
    }
    return _saveJob(phase, index);
  }

  /// الترميز خارج مؤشر الواجهة — نفس ناتج jsonEncode حرفياً (توافق تام).
  static Future<String> encodeSnapshot(Map<String, dynamic> payload) =>
      compute(_encodeJobSnapshot, payload);

  /// توقيع رخيص للتغييرات (M6): يشمل كل حقول الشركات عبر toJson — أرخص
  /// بكثير من الترميز والكتابة، ويمنع الكتابة الفارغة.
  static int saveSignature(List<Lead> leads, String phase, int index) {
    var h = Object.hash(phase, index, leads.length);
    for (final l in leads) {
      final j = l.toJson();
      h = Object.hash(h, Object.hashAll(j.values.map((v) => v?.hashCode ?? 0)));
    }
    return h;
  }

  /// يحفظ حالة المهمة (النسخة تُبنى فوراً والكتابة تتسلسل لتفادي التداخل).
  /// كل مهمة بملف خاص: jobs/<id>.json (بند 4).
  Future<void> _saveJob(String phase, int index) async {
    final prevPhase = jobPhase;
    jobPhase = phase;
    jobIndex = index;
    final now = DateTime.now();
    final meta = jobById(activeJobId);
    if (meta != null) {
      meta.phase = phase;
      meta.index = index;
      meta.keywordIndex = jobKeywordIndex;
      meta.keywordCount = parseKeywords(jobQuery).length;
      meta.totalLeads = leads.length;
      meta.withPhone = withPhone;
      meta.withEmail = withEmail;
      meta.freshCount = freshCount;
      meta.cachedCount = cachedCount;
      meta.updatedAt = now;
      // بند 1.2: حقول البطاقة — النطاق والتقدم وسبب التوقف.
      meta.areasTotal = (jobGrid < 1 ? 1 : jobGrid * jobGrid) *
          parseKeywords(jobQuery).length;
      meta.areasDone = phase == 'search' ? index : meta.areasTotal;
      // R2.3: أعداد التقدير لكل مهمة — تُحفظ معها لعرض تقديرها هي.
      final counts = remainingCounts(leads);
      meta.detailRemaining = counts.detail;
      meta.siteRemaining = counts.site;
      meta.deepRemaining = counts.deep;
      meta.stopReason = cancelled
          ? 'cancelled'
          : (_quotaStopped
              ? 'quota'
              : (_haltedByGoogle
                  ? 'blocked'
                  : (lastError != null ? 'error' : '')));
    }
    // التقاط المعرّف قبل أي await — الكتابة للمعرّف الملتقَط لا لحقل
    // activeJobId الذي قد يتغير بين البناء والكتابة (بند 1.1).
    final jobId = activeJobId;
    // M6/F-01: الحمولة تُبنى كما هي — ثم الترميز خارج مؤشر الواجهة.
    final payload = {
      'id': jobId,
      'query': jobQuery,
      'city': jobCity,
      'grid': jobGrid,
      'phase': phase,
      'index': index,
      'keywordIndex': jobKeywordIndex,
      'autoExportIndex': autoExportIndex,
      'autoExportedIds': autoExportedIds,
      'freshCount': freshCount,
      'cachedCount': cachedCount,
      'createdAt': meta?.createdAt.toIso8601String() ?? now.toIso8601String(),
      'updatedAt': now.toIso8601String(),
      'cancelled': meta?.cancelled ?? false,
      'googleInterpretedAs': meta?.googleInterpretedAs ?? '',
      'stopReason': meta?.stopReason ?? '',
      'areasDone': meta?.areasDone ?? 0,
      'areasTotal': meta?.areasTotal ??
          (jobGrid < 1 ? 1 : jobGrid * jobGrid) * parseKeywords(jobQuery).length,
      'detailRemaining': meta?.detailRemaining ?? 0,
      'siteRemaining': meta?.siteRemaining ?? 0,
      'deepRemaining': meta?.deepRemaining ?? 0,
      'cityCenter': cityCenter,
      'failedAreas': failedAreas,
      'leads': leads.map((l) => l.toJson()).toList(),
    };
    // M6/F-01: التوقيع يُحسب قبل الترميز — بنفس البيانات المحفوظة تحديداً.
    _lastSaveSig = saveSignature(leads, phase, index);
    final snapshot = await encodeSnapshot(payload);
    _saveChain = _saveChain.then((_) async {
      // منع إحياء مهمة محذوفة: اكتب فقط إن كان المعرّف ما زال بالقائمة (بند 1.5).
      if (jobId.isEmpty || !jobs.any((j) => j.id == jobId)) return;
      try {
        final dir = await _jobsDir();
        await ScraperState.writeJobFile(dir, jobId, snapshot);
      } catch (e) {
        // CR-6: فشل حفظ المهمة يُسجَّل ولا يُبتلع.
        _log('تحذير: فشل حفظ المهمة ' + jobId + ': ' + e.toString(),
            level: 'warn', phase: 'system');
      }
      // علامة الجريان + المرحلة للإغلاق غير الطبيعي (بند 11).
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('run_phase', phase);
        await prefs.setString('run_at', DateTime.now().toIso8601String());
      } catch (e) {
        // CR-6: فشل كتابة علامة الإغلاق غير الطبيعي يُسجَّل.
        _log('تحذير: فشل حفظ علامة الجريان: ' + e.toString(),
            level: 'warn', phase: 'system');
      }
    });
    if (prevPhase != phase) {
      _flushLog(force: true);
    }
    await _saveChain;
  }

  /// ترحيل: ملف job_state.json القديم يصير مهمة أولى ثم يُحذف القديم.
  /// المهمة المنقولة تبدأ بسجل فارغ (لا سجل قديم لنرحّله).
  Future<void> _migrateLegacyJob() async {
    try {
      final dir = await _docsDir();
      final legacy = File('${dir.path}/job_state.json');
      if (!await legacy.exists()) return;
      final data =
          jsonDecode(await legacy.readAsString()) as Map<String, dynamic>;
      final id = 'job_' + DateTime.now().millisecondsSinceEpoch.toString();
      final now = DateTime.now().toIso8601String();
      data['id'] = id;
      data['createdAt'] = now;
      data['updatedAt'] = now;
      data['cancelled'] = false;
      final jobsDir = await _jobsDir();
      final tmp = File('${jobsDir.path}/$id.json.tmp');
      await tmp.writeAsString(jsonEncode(data), flush: true);
      await tmp.rename('${jobsDir.path}/$id.json');
      await legacy.delete();
    } catch (_) {}
  }

  /// سجل النشاط المحفوظ لكل مهمة (بند 4): jobs/<id>.log.json.
  Future<void> _loadJobLog() async {
    final id = activeJobId; // التقاط قبل أي await (بند 1.3)
    activityLog.clear();
    _logDirty = false;
    try {
      if (id.isEmpty) return;
      final dir = await _jobsDir();
      final f = File('${dir.path}/$id.log.json');
      if (!await f.exists()) return;
      final list = jsonDecode(await f.readAsString()) as List<dynamic>;
      // إن تغيّرت المهمة أثناء القراءة لا تُطبَّق الأسطر على الحالة (بند 1.3).
      if (id != activeJobId) return;
      for (final item in list) {
        activityLog
            .add(LogEntry.fromJson(Map<String, dynamic>.from(item as Map)));
      }
      if (activityLog.length > 300) {
        activityLog.removeRange(0, activityLog.length - 300);
      }
      // سطر فاصل عند إعادة التشغيل: آخر سطر محفوظ قديم = إغلاق غير طبيعي.
      if (activityLog.isNotEmpty && jobPhase != 'done') {
        final last = activityLog.last.time;
        if (DateTime.now().difference(last).inMinutes >= 2) {
          activityLog.add(LogEntry(DateTime.now(), 'system', 'info',
              '— أُعيد تشغيل التطبيق، استئناف المهمة —'));
        }
      }
    } catch (_) {}
  }

  /// كتابة مخففة للسجل: كل 5 ثوانٍ كحد أقصى، أو فوراً عند force.
  Future<void> _flushLog({bool force = false}) async {
    try {
      if (!_logDirty && !force) return;
      if (!force &&
          DateTime.now().difference(_lastLogWriteAt).inSeconds < 5) {
        return;
      }
      // التقاط المعرّف قبل أي await + منع إعادة إنشاء سجل مهمة محذوفة (بند 1.2).
      final id = activeJobId;
      if (id.isEmpty || !jobs.any((j) => j.id == id)) return;
      _logDirty = false;
      _lastLogWriteAt = DateTime.now();
      final dir = await _jobsDir();
      final f = File('${dir.path}/$id.log.json');
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(
          jsonEncode(activityLog.map((e) => e.toJson()).toList()),
          flush: true);
      await tmp.rename(f.path);
    } catch (e) {
      // CR-6: لا ابتلاع صامت — تحذير واحد بالسجل (المهلة 5 ثوانٍ تقطع
      // أي تسلسل متكرر لأن _lastLogWriteAt يُحدَّث قبل الكتابة).
      _log('تحذير: فشل حفظ السجل: ' + e.toString(),
          level: 'warn', phase: 'system');
    }
  }

  /// قاعدة السلامة: مهمة غير مكتملة بنفس البحث والمدينة تُكمَّل —
  /// لا تُنشأ بطاقة مكررة أبداً. عامة للاختبار (بند 4.4).
  @visibleForTesting
  JobMeta? findIncompleteJob(String query, String city) {
    for (final j in jobs) {
      if (j.phase != 'done' && j.query == query && j.city == city) return j;
    }
    return null;
  }

  JobMeta? jobById(String id) {
    for (final j in jobs) {
      if (j.id == id) return j;
    }
    return null;
  }

  /// البطاقات: الجارية أولاً، ثم الأحدث نشاطاً (updatedAt تنازلياً).
  List<JobMeta> get sortedJobs {
    final list = List<JobMeta>.from(jobs);
    list.sort((a, b) {
      final ra = (running && a.id == activeJobId) ? 0 : 1;
      final rb = (running && b.id == activeJobId) ? 0 : 1;
      if (ra != rb) return ra.compareTo(rb);
      return b.updatedAt.compareTo(a.updatedAt);
    });
    return list;
  }

  /// المهام غير المكتملة (تظهر ببطاقات الاستئناف).
  List<JobMeta> get incompleteJobs =>
      sortedJobs.where((j) => j.phase != 'done').toList();

  /// "النتائج المحفوظة": كل المهام المنتهية — حتى بلا نتائج (تظهر بـ"بدون
  /// نتائج" ويمكن حذفها، فلا تستهلك الحد بلا مرئية) (بند 2.1).
  List<JobMeta> get savedResultsJobs =>
      sortedJobs.where((j) => j.phase == 'done').toList();
}

/// هدف الترميز بالعزل (compute) — دالة عليا قابلة للإرسال.
String _encodeJobSnapshot(Map<String, dynamic> m) => jsonEncode(m);
