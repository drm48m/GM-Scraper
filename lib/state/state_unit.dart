part of 'scraper_state.dart';

// M5b — قاعدة الوحدات المستقلة: كل وحدة ترى الحالة عبر ممرات معلنة هنا
// فقط (قراءة/كتابة/استدعاء) — لا وصول مباشر آخر. الحالة ملك ScraperState.
/// قاعدة الوحدات: ممرات الحالة المعلنة (اتفاق واضح بين الوحدات والحالة).
abstract class ScrapeUnit {
  ScrapeUnit(this.state);

  /// مالك الحالة — الوحدة تعمل عليه ولا تملكه.
  final ScraperState state;

  // ------------------------------ ممرات القراءة ------------------------------
  List<JobMeta> get jobs => state.jobs;
  List<Lead> get leads => state.leads;
  List<LogEntry> get activityLog => state.activityLog;
  bool get running => state.running;
  bool get cancelled => state.cancelled;
  bool get _quotaStopped => state._quotaStopped;
  bool get _haltedByGoogle => state._haltedByGoogle;
  List<String> get _jobFileWarnings => state._jobFileWarnings;
  int get withPhone => state.withPhone;
  int get withEmail => state.withEmail;
  bool get canResume => state.canResume;
  ScrapeSettings get settings => state.settings;
  List<double> get _detailSecSamples => state._detailSecSamples;
  List<double> get _siteSecSamples => state._siteSecSamples;
  List<double> get _deepSecSamples => state._deepSecSamples;

  // ------------------------ ممرات القراءة/الكتابة ------------------------
  String get activeJobId => state.activeJobId;
  set activeJobId(String v) => state.activeJobId = v;
  String get jobQuery => state.jobQuery;
  set jobQuery(String v) => state.jobQuery = v;
  String get jobCity => state.jobCity;
  set jobCity(String v) => state.jobCity = v;
  int get jobGrid => state.jobGrid;
  set jobGrid(int v) => state.jobGrid = v;
  String get jobPhase => state.jobPhase;
  set jobPhase(String v) => state.jobPhase = v;
  int get jobIndex => state.jobIndex;
  set jobIndex(int v) => state.jobIndex = v;
  int get freshCount => state.freshCount;
  set freshCount(int v) => state.freshCount = v;
  int get cachedCount => state.cachedCount;
  set cachedCount(int v) => state.cachedCount = v;
  String? get lastError => state.lastError;
  set lastError(String? v) => state.lastError = v;
  String get lastPageType => state.lastPageType;
  set lastPageType(String v) => state.lastPageType = v;
  String get status => state.status;
  set status(String v) => state.status = v;
  Future<void> get _saveChain => state._saveChain;
  set _saveChain(Future<void> v) => state._saveChain = v;
  DateTime get _lastSaveAt => state._lastSaveAt;
  set _lastSaveAt(DateTime v) => state._lastSaveAt = v;
  bool get _logDirty => state._logDirty;
  set _logDirty(bool v) => state._logDirty = v;
  DateTime get _lastLogWriteAt => state._lastLogWriteAt;
  set _lastLogWriteAt(DateTime v) => state._lastLogWriteAt = v;
  List<int> get _detailTimes => state._detailTimes;
  set _detailTimes(List<int> v) => state._detailTimes = v;
  int get _googlePages => state._googlePages;
  set _googlePages(int v) => state._googlePages = v;

  // ------------------------ ممرات الاستدعاء (tear-offs) ------------------------
  void Function(String msg,
          {String phase, String level, List<String> chips})
      get _log => state._log;
  // ملاحظة: _flushLog دالة داخل JobManager — لا ممر لها هنا (يمنع التعارض).
  Future<Directory> Function() get _jobsDir => state._jobsDir;
  Future<Directory> Function() get _docsDir => state._docsDir;
  void Function() get _notify => state._notify;
  Future<void> Function(Directory dir, String id, String snapshot)
      get writeJobFile => ScraperState.writeJobFile;
}
