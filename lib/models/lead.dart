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
  String fbPixel;
  String googleAdsTag;
  String analytics;
  String cms;
  String mobileFriendly;
  String fetchStatus;
  String placeId;
  int intentScore;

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
    this.fbPixel = '',
    this.googleAdsTag = '',
    this.analytics = '',
    this.cms = '',
    this.mobileFriendly = '',
    this.fetchStatus = '',
    this.placeId = '',
    this.intentScore = 0,
  });

  Map<String, dynamic> toJson() {
    return {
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
      'fbPixel': fbPixel,
      'googleAdsTag': googleAdsTag,
      'analytics': analytics,
      'cms': cms,
      'mobileFriendly': mobileFriendly,
      'fetchStatus': fetchStatus,
      'placeId': placeId,
      'intentScore': intentScore,
    };
  }

  factory Lead.fromJson(Map<String, dynamic> j) {
    return Lead(
      title: (j['title'] ?? '').toString(),
      phone: (j['phone'] ?? '').toString(),
      emails: (j['emails'] ?? '').toString(),
      website: (j['website'] ?? '').toString(),
      category: (j['category'] ?? '').toString(),
      address: (j['address'] ?? '').toString(),
      rating: (j['rating'] ?? '').toString(),
      reviewCount: (j['reviewCount'] ?? '').toString(),
      instagram: (j['instagram'] ?? '').toString(),
      facebook: (j['facebook'] ?? '').toString(),
      linkedin: (j['linkedin'] ?? '').toString(),
      tiktok: (j['tiktok'] ?? '').toString(),
      youtube: (j['youtube'] ?? '').toString(),
      x: (j['x'] ?? '').toString(),
      fbPixel: (j['fbPixel'] ?? '').toString(),
      googleAdsTag: (j['googleAdsTag'] ?? '').toString(),
      analytics: (j['analytics'] ?? '').toString(),
      cms: (j['cms'] ?? '').toString(),
      mobileFriendly: (j['mobileFriendly'] ?? '').toString(),
      fetchStatus: (j['fetchStatus'] ?? '').toString(),
      placeId: (j['placeId'] ?? '').toString(),
      intentScore: (j['intentScore'] is int) ? j['intentScore'] as int : 0,
    );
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
    'fb_pixel',
    'google_ads_tag',
    'analytics',
    'cms',
    'mobile_friendly',
    'intent_score',
    'website_fetch_status',
    'place_id',
  ];

  List<String> toCsvRow() {
    return [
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
      fbPixel,
      googleAdsTag,
      analytics,
      cms,
      mobileFriendly,
      intentScore.toString(),
      fetchStatus,
      placeId,
    ];
  }
}
