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
  set _quotaStopped(bool v) => state._quotaStopped = v;
  bool get _haltedByGoogle => state._haltedByGoogle;
  set _haltedByGoogle(bool v) => state._haltedByGoogle = v;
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
  int get jobKeywordIndex => state.jobKeywordIndex;
  set jobKeywordIndex(int v) => state.jobKeywordIndex = v;
  // —— ممرات الحفظ التلقائي (4د) ——
  int get autoExportIndex => state.autoExportIndex;
  set autoExportIndex(int v) => state.autoExportIndex = v;
  List<String> get autoExportedIds => state.autoExportedIds;
  set autoExportedIds(List<String> v) => state.autoExportedIds = v;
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

  // ------------------------ ممرات إضافية (M5c) ------------------------
  String get cityCenter => state.cityCenter;
  set cityCenter(String v) => state.cityCenter = v;
  List<int> get failedAreas => state.failedAreas;
  set failedAreas(List<int> v) => state.failedAreas = v;
  double get progress => state.progress;
  set progress(double v) => state.progress = v;
  String get phaseLabel => state.phaseLabel;
  set phaseLabel(String v) => state.phaseLabel = v;
  bool get _halted => state._halted;
  set _halted(bool v) => state._halted = v;
  int get _noFeedStrikes => state._noFeedStrikes;
  set _noFeedStrikes(int v) => state._noFeedStrikes = v;
  int get _blockStrikes => state._blockStrikes;
  set _blockStrikes(int v) => state._blockStrikes = v;
  int get _probesLeft => state._probesLeft;
  set _probesLeft(int v) => state._probesLeft = v;
  String get waitLabel => state.waitLabel;
  set waitLabel(String v) => state.waitLabel = v;
  DateTime? get waitEndsAt => state.waitEndsAt;
  set waitEndsAt(DateTime? v) => state.waitEndsAt = v;
  String get _lastPushTitle => state._lastPushTitle;
  set _lastPushTitle(String v) => state._lastPushTitle = v;
  String get _lastPushText => state._lastPushText;
  set _lastPushText(String v) => state._lastPushText = v;
  DateTime get _lastPushAt => state._lastPushAt;
  set _lastPushAt(DateTime v) => state._lastPushAt = v;
  Timer? get _pushTimer => state._pushTimer;
  set _pushTimer(Timer? v) => state._pushTimer = v;
  bool get _pushFailLogged => state._pushFailLogged;
  set _pushFailLogged(bool v) => state._pushFailLogged = v;
  String get notificationState => state.notificationState;
  set notificationState(String v) => state.notificationState = v;
  DateTime? get notificationCheckedAt => state.notificationCheckedAt;
  set notificationCheckedAt(DateTime? v) =>
      state.notificationCheckedAt = v;
  bool get _serviceHeld => state._serviceHeld;
  set _serviceHeld(bool v) => state._serviceHeld = v;
  Random get _rng => state._rng;
  String cleanPhone(String s) => state.cleanPhone(s);
  String _cleanWeb(String s) => state._cleanWeb(s);
  String _cleanAddr(String s) => state._cleanAddr(s);
  double _ratingNum(Lead l) => state._ratingNum(l);
  String _iso(String s) => state._iso(s);
  void _debug(String line) => state._debug(line);
  Future<bool> _sleep(Duration d, {String? label}) =>
      state._sleep(d, label: label);
  bool _applyCache(Lead l) => state._applyCache(l);
  String _identityFor(Lead lead) => state._identityFor(lead);
  // —— تشخيص الفحص العميق (M5c) ——
  int get deepWithMail => state.deepWithMail;
  set deepWithMail(int v) => state.deepWithMail = v;
  int get deepTotal => state.deepTotal;
  set deepTotal(int v) => state.deepTotal = v;
  int get peakRssMb => state.peakRssMb;
  set peakRssMb(int v) => state.peakRssMb = v;
  int get deepMaxHtmlKb => state.deepMaxHtmlKb;
  set deepMaxHtmlKb(int v) => state.deepMaxHtmlKb = v;
  double get deepMaxSecs => state.deepMaxSecs;
  set deepMaxSecs(double v) => state.deepMaxSecs = v;
  String _fmtDur(Duration d) => state._fmtDur(d);
  String _fmt(Duration d) => state._fmt(d);
  String _phaseName(String p) => state._phaseName(p);
  void notifyListeners() => state.notifyListeners();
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
