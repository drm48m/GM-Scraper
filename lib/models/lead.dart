import '../core/email_heuristics.dart';

class Lead {
  String title;
  String phone;
  String emails;
  String website;
  String category;
  String address;
  String rating;
  String reviewCount;
  String instagram;
  String facebook;
  String linkedin;
  String tiktok;
  String youtube;
  String x;
  String fetchStatus;

  /// Stable key used for de-duplication and the place cache.
  String placeId;

  /// Full Google Maps URL of the place (used to open its details page).
  String mapsUrl;
  int emailConfidence;
  String emailSource;

  /// R4 «الكلمات المتعددة»: كل الكلمات التي اكتشفت هذا المكان
  /// (مفصولة بـ«;») — تُملأ وقت البحث وتُصدَّر بعمود source_keyword.
  String sourceKeywords;

  /// R4b: أعمدة إضافية — كلها اختيارية بالتصدير (تُخفى بالإعدادات).
  String phone2;
  String whatsapp;
  String hours;
  String plusCode;
  String lat;
  String lng;

  /// تاريخ/مدينة الجمع (ISO date + اسم المدينة).
  String collectedAt;
  String sourceCity;

  /// True once the place details page was read successfully.
  bool detailsDone;

  /// Data completeness score (0-100).
  int score;

  /// ملاحظة تشخيصية لفحص الموقع (لعرض السجل فقط) — لا تُحفظ بالـCSV
  /// ولا بالكاش ولا بملف المهمة، وتُصفَّر عند كل فحص جديد.
  String scanNote = '';

  Lead({
    this.title = '',
    this.phone = '',
    this.emails = '',
    this.website = '',
    this.category = '',
    this.address = '',
    this.rating = '',
    this.reviewCount = '',
    this.instagram = '',
    this.facebook = '',
    this.linkedin = '',
    this.tiktok = '',
    this.youtube = '',
    this.x = '',
    this.fetchStatus = '',
    this.placeId = '',
    this.mapsUrl = '',
    this.emailConfidence = 0,
    this.emailSource = '',
    this.sourceKeywords = '',
    this.phone2 = '',
    this.whatsapp = '',
    this.hours = '',
    this.plusCode = '',
    this.lat = '',
    this.lng = '',
    this.collectedAt = '',
    this.sourceCity = '',
    this.detailsDone = false,
    this.score = 0,
  });

  bool get hasSocial =>
      instagram.isNotEmpty ||
      facebook.isNotEmpty ||
      linkedin.isNotEmpty ||
      tiktok.isNotEmpty ||
      youtube.isNotEmpty ||
      x.isNotEmpty;

  /// R4: هل اكتشفها هذا البحث بكلمة معينة؟ (بلا تفكير بالحالة).
  bool hasKeyword(String kw) => sourceKeywords
      .split(';')
      .map((e) => e.trim().toLowerCase())
      .contains(kw.trim().toLowerCase());

  /// R4: يضيف كلمة الاكتشاف — بلا تكرار، وبالترتيب.
  void addSourceKeyword(String kw) {
    final k = kw.trim();
    if (k.isEmpty || hasKeyword(k)) return;
    sourceKeywords = sourceKeywords.isEmpty ? k : sourceKeywords + ';' + k;
  }

  /// R4b: الإيميل الأساسي — أول إيميل غير نفاية بالترتيب الظاهر، بلا
  /// تفضيل اسم أو نطاق (طلب المستخدم — انظر email_heuristics.dart).
  String get emailPrimary => pickPrimaryEmail(
      emails.split(';').map((e) => e.trim()).where((e) => e.isNotEmpty).toList());

  /// Score = how complete the contact data is.
  /// email 40, phone 25, website 15, social 10, rating 10.
  int updateScore() {
    var s = 0;
    if (emails.isNotEmpty) s += 40;
    if (phone.isNotEmpty) s += 25;
    if (website.isNotEmpty) s += 15;
    if (hasSocial) s += 10;
    if (rating.isNotEmpty) s += 10;
    score = s;
    return s;
  }

  /// Copies the collected data (not the identity fields) from [o].
  ///
  /// A cached entry may be incomplete (older app version, a place whose site
  /// scan failed). Never let it wipe something that is already known.
  void copyFrom(Lead o) {
    if (o.emailConfidence > 0) emailConfidence = o.emailConfidence;
    if (o.emailSource.isNotEmpty) emailSource = o.emailSource;
    if (o.phone.isNotEmpty) phone = o.phone;
    if (o.emails.isNotEmpty) emails = o.emails;
    if (o.website.isNotEmpty) website = o.website;
    if (o.category.isNotEmpty) category = o.category;
    if (o.address.isNotEmpty) address = o.address;
    if (o.rating.isNotEmpty) rating = o.rating;
    if (o.reviewCount.isNotEmpty) reviewCount = o.reviewCount;
    if (o.instagram.isNotEmpty) instagram = o.instagram;
    if (o.facebook.isNotEmpty) facebook = o.facebook;
    if (o.linkedin.isNotEmpty) linkedin = o.linkedin;
    if (o.tiktok.isNotEmpty) tiktok = o.tiktok;
    if (o.youtube.isNotEmpty) youtube = o.youtube;
    if (o.x.isNotEmpty) x = o.x;
    if (o.fetchStatus.isNotEmpty) fetchStatus = o.fetchStatus;
    if (o.phone2.isNotEmpty) phone2 = o.phone2;
    if (o.whatsapp.isNotEmpty) whatsapp = o.whatsapp;
    if (o.hours.isNotEmpty) hours = o.hours;
    if (o.plusCode.isNotEmpty) plusCode = o.plusCode;
    if (o.lat.isNotEmpty) lat = o.lat;
    if (o.lng.isNotEmpty) lng = o.lng;
    detailsDone = detailsDone || o.detailsDone;
    updateScore();
  }

  static const List<String> csvHeaders = [
    'title',
    'phone',
    'emails',
    'website',
    'category',
    'address',
    'review_rating',
    'review_count',
    'instagram',
    'facebook',
    'linkedin',
    'tiktok',
    'youtube',
    'x',
    'data_score',
    'website_fetch_status',
    'place_id',
    'maps_url',
    'email_confidence',
    'email_source',
    'source_keyword',
    'email_primary',
    'phone2',
    'whatsapp',
    'hours',
    'plus_code',
    'lat',
    'lng',
    'collected_date',
    'source_city',
  ];

  List<String> toCsvRow() => [
        title,
        phone,
        emails,
        website,
        category,
        address,
        rating,
        reviewCount,
        instagram,
        facebook,
        linkedin,
        tiktok,
        youtube,
        x,
        score.toString(),
        fetchStatus,
        placeId,
        mapsUrl,
        emailConfidence.toString(),
        emailSource,
        sourceKeywords,
        emailPrimary,
        phone2,
        whatsapp,
        hours,
        plusCode,
        lat,
        lng,
        collectedAt,
        sourceCity,
      ];

  Map<String, dynamic> toJson() => {
        'title': title,
        'phone': phone,
        'emails': emails,
        'website': website,
        'category': category,
        'address': address,
        'rating': rating,
        'reviewCount': reviewCount,
        'instagram': instagram,
        'facebook': facebook,
        'linkedin': linkedin,
        'tiktok': tiktok,
        'youtube': youtube,
        'x': x,
        'fetchStatus': fetchStatus,
        'placeId': placeId,
        'mapsUrl': mapsUrl,
      'emailConfidence': emailConfidence,
      'emailSource': emailSource,
        'sourceKeywords': sourceKeywords,
        'emailPrimary': emailPrimary,
        'phone2': phone2,
        'whatsapp': whatsapp,
        'hours': hours,
        'plusCode': plusCode,
        'lat': lat,
        'lng': lng,
        'collectedAt': collectedAt,
        'sourceCity': sourceCity,
        'detailsDone': detailsDone,
        'score': score,
      };

  factory Lead.fromJson(Map<String, dynamic> j) {
    String s(String k) => (j[k] ?? '').toString();
    var placeId = s('placeId');
    var mapsUrl = s('mapsUrl');
    // Older saved jobs stored the full URL in placeId.
    if (mapsUrl.isEmpty && placeId.startsWith('http')) mapsUrl = placeId;
    final rawScore = j['score'] ?? j['intentScore'] ?? 0;
    return Lead(
      title: s('title'),
      phone: s('phone'),
      emails: s('emails'),
      website: s('website'),
      category: s('category'),
      address: s('address'),
      rating: s('rating'),
      reviewCount: s('reviewCount'),
      instagram: s('instagram'),
      facebook: s('facebook'),
      linkedin: s('linkedin'),
      tiktok: s('tiktok'),
      youtube: s('youtube'),
      x: s('x'),
      fetchStatus: s('fetchStatus'),
      placeId: placeId,
      mapsUrl: mapsUrl,
      emailConfidence: (j['emailConfidence'] is int)
          ? j['emailConfidence'] as int
          : 0,
      emailSource: s('emailSource'),
      sourceKeywords: s('sourceKeywords'),
      phone2: s('phone2'),
      whatsapp: s('whatsapp'),
      hours: s('hours'),
      plusCode: s('plusCode'),
      lat: s('lat'),
      lng: s('lng'),
      collectedAt: s('collectedAt'),
      sourceCity: s('sourceCity'),
      detailsDone: j['detailsDone'] == true,
      score: rawScore is int ? rawScore : int.tryParse(rawScore.toString()) ?? 0,
    );
  }
}
